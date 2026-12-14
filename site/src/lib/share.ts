// Share format SDSHARE3 (engine/internal/share). All integers are big-endian.
// The only cipher is the browser's own AES-GCM (crypto.subtle); the engine
// uses Go's crypto/aes. Older copies (SDSHARE1/2) are not read any more.
//
//   header  "SDSHARE3" | prefix                     8 + 4 = 12 bytes
//   meta    u32 n | seal(meta JSON)                 4 + n bytes, 16 <= n <= 64 KiB
//   body    seal(chunk 1) | ... | seal(chunk N)     each 16 bytes longer than its plaintext
//
// Every record is AES-256-GCM under the share key K (32 bytes, K = A xor B:
// A is in the link's #fragment, B comes from the expiry service), 128-bit
// tag, and
//
//   nonce = prefix (4 bytes) | index (u64)        a counter: no nonce repeats
//   aad   = header (12) | index (u64) | flag (u8)
//
// index is 0 for the meta record and 1, 2, 3, ... for body chunks. flag is 0
// for meta, 1 for a chunk that is followed by more, 2 for the last chunk. So
// chunks can't be moved, repeated or taken from another copy, and a copy
// that ends early (even exactly on a chunk boundary) fails: the last chunk
// it has was not sealed as final.
//
// Meta is JSON {"v":1,"name":s,"size":n,"stream":b,"mime":s,"chunk":n}.
// chunk is the plaintext size of every chunk but the last (1 MiB). stream is
// true for data of unknown length when the copy was made (a folder sent as
// a zip); size then means nothing. Otherwise size is exact and is checked.
//
// The body has no length fields. Every chunk but the last has exactly `chunk`
// plaintext bytes (chunk + 16 sealed); the last has 0..chunk (an empty file
// is one empty final chunk; an exact multiple of chunk ends with a full final
// chunk, never an empty one). A reader takes chunk + 16 bytes at a time and
// treats the block as final exactly when the copy ends with it. A copy with
// anything after the final chunk fails the same way.
//
// This file has no DOM dependency: the page, the service worker that streams
// big files to disk (sw/sw.ts, bundled into public/sw.js) and Node tests all
// use CopyReader.

export const API_KEY = "AIzaSyCB4LeuLcoBadR5LUuTzHv4fYCaTFsxa3c";
export const MAGIC = "SDSHARE3";
export const LEGACY_MAGICS = ["SDSHARE1", "SDSHARE2"];
export const HEADER_LEN = 12;
export const TAG_LEN = 16;
export const MAX_META = 64 * 1024;
// From this size on (and for unsized folders) the page streams to disk
// through the service worker instead of holding the file in memory.
export const STREAM_FROM = 64 * 1024 * 1024;

// Tests build the page and the service worker against a local file server
// by setting this at build time. Production builds leave it unset.
const DRIVE_BASE = process.env.NEXT_PUBLIC_LOCKLING_TEST_DRIVE_BASE || "https://www.googleapis.com/drive/v3/files/";

export class ShortError extends Error {} // the connection ended early
export class BadError extends Error {} // failed its checks, or wrong key
export class LegacyError extends Error {} // made by an older version of Lockling

export const LEGACY_MESSAGE = "This link was made with an older version of Lockling. Ask the sender for a new link.";

export interface Meta {
  v: number;
  name: string;
  size: number;
  stream: boolean;
  mime: string;
  chunk: number;
}

export function b64url(s: string): Uint8Array {
  s = s.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
}

export function toB64url(b: Uint8Array): string {
  let s = "";
  for (const x of b) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function xor(a: Uint8Array, b: Uint8Array): Uint8Array {
  return a.map((x, i) => x ^ b[i]);
}

export function human(n: number): string {
  const u = ["bytes", "KB", "MB", "GB", "TB"];
  let i = 0;
  while (n >= 1000 && i < u.length - 1) {
    n /= 1000;
    i++;
  }
  return (i ? n.toFixed(1) : n) + " " + u[i];
}

export type HalfResult =
  | { kind: "ok"; half: Uint8Array }
  | { kind: "expired" } // 410: the time is up (or it was turned off)
  | { kind: "gone" } // 404: unknown id, or turned off
  | { kind: "network" } // couldn't reach the expiry service
  | { kind: "error"; status: number };

// Asks the expiry service for the other half of the key. Same origin, and
// never cached: the answer changes at the link's expiry time.
export async function fetchHalf(shareId: string): Promise<HalfResult> {
  let resp: Response;
  try {
    resp = await fetch("/api/k/" + encodeURIComponent(shareId), { cache: "no-store", referrerPolicy: "no-referrer" });
  } catch {
    return { kind: "network" };
  }
  if (resp.status === 410) return { kind: "expired" };
  if (resp.status === 404) return { kind: "gone" };
  if (!resp.ok) return { kind: "error", status: resp.status };
  try {
    const half = b64url(((await resp.json()) as { half: string }).half);
    if (half.length === 32) return { kind: "ok", half };
  } catch {}
  return { kind: "error", status: resp.status };
}

export type CopyResult =
  | { kind: "ok"; body: ReadableStream<Uint8Array>; total: number }
  | { kind: "notReady" }
  | { kind: "error"; message: string };

// Starts the download of the encrypted copy. The Referer the API key is
// restricted to is the origin only (strict-origin), for the page and for the
// service worker alike.
export async function fetchCopy(fileId: string, signal?: AbortSignal): Promise<CopyResult> {
  const url = DRIVE_BASE + encodeURIComponent(fileId) + "?alt=media&key=" + API_KEY;
  let resp: Response;
  try {
    resp = await fetch(url, { referrerPolicy: "strict-origin", cache: "no-store", signal });
  } catch {
    return { kind: "error", message: "Couldn't reach Google Drive. Check your connection and reload." };
  }
  if (resp.status === 404 || resp.status === 403) return { kind: "notReady" };
  if (!resp.ok || !resp.body)
    return { kind: "error", message: "Google Drive returned an error (" + resp.status + "). Try again later." };
  return { kind: "ok", body: resp.body, total: Number(resp.headers.get("content-length")) || 0 };
}

const te = new TextEncoder();
const td = new TextDecoder();

function aad(header: Uint8Array, index: number, flag: number): Uint8Array {
  const a = new Uint8Array(HEADER_LEN + 9);
  a.set(header);
  const dv = new DataView(a.buffer);
  dv.setBigUint64(HEADER_LEN, BigInt(index));
  a[HEADER_LEN + 8] = flag;
  return a;
}

function nonce(header: Uint8Array, index: number): Uint8Array {
  const n = new Uint8Array(12);
  n.set(header.subarray(8, 12));
  new DataView(n.buffer).setBigUint64(4, BigInt(index));
  return n;
}

export interface OpenOptions {
  /** Sealed chunks decrypting at once (default 4). */
  depth?: number;
  /** Called with the number of bytes just read from the network. */
  onRead?: (n: number) => void;
}

interface Block {
  data: Uint8Array;
  final: boolean;
  index: number;
}

/**
 * Reads one SDSHARE3 copy from a byte stream: header and meta first (open),
 * then the plain chunks in order (next), each one checked. next() returns
 * null once the final chunk has been delivered and the totals match; any
 * failure throws ShortError (the connection ended early) or BadError (the
 * copy failed its checks, or the key is wrong), and the caller must treat
 * everything delivered so far as unusable.
 *
 * Decryption is pipelined: up to `depth` chunks are being decrypted while the
 * next ones are read, and reading stops when the consumer stops asking, so
 * a slow disk pushes back on the network.
 */
export class CopyReader {
  meta!: Meta;
  private rd: ReadableStreamDefaultReader<Uint8Array>;
  private pieces: Uint8Array[] = [];
  private have = 0;
  private eof = false;
  private header: Uint8Array = new Uint8Array(0);
  private ck!: CryptoKey;
  private depth: number;
  private onRead?: (n: number) => void;
  private q: Promise<Block>[] = [];
  private started = false;
  private pumpDone = false;
  private dead = false;
  private finished = false;
  private total = 0;
  private dataWaiter: (() => void) | null = null;
  private spaceWaiter: (() => void) | null = null;

  private constructor(body: ReadableStream<Uint8Array>, opts: OpenOptions) {
    this.rd = body.getReader();
    this.depth = Math.max(1, opts.depth ?? 4);
    this.onRead = opts.onRead;
  }

  static async open(body: ReadableStream<Uint8Array>, key: Uint8Array, opts: OpenOptions = {}): Promise<CopyReader> {
    const r = new CopyReader(body, opts);
    try {
      await r.readHead(key);
    } catch (e) {
      r.cancel();
      throw e;
    }
    return r;
  }

  private async fill(n: number): Promise<void> {
    while (this.have < n && !this.eof) {
      let res: ReadableStreamReadResult<Uint8Array>;
      try {
        res = await this.rd.read();
      } catch (e) {
        throw new ShortError("network: " + String((e as Error)?.message));
      }
      if (res.done) {
        this.eof = true;
        break;
      }
      if (res.value.length) {
        this.pieces.push(res.value);
        this.have += res.value.length;
        this.onRead?.(res.value.length);
      }
    }
  }

  private async need(n: number): Promise<Uint8Array> {
    await this.fill(n);
    if (this.have < n) throw new ShortError("short");
    return this.take(n);
  }

  private take(n: number): Uint8Array {
    const out = new Uint8Array(n);
    let o = 0;
    while (o < n) {
      const p = this.pieces[0];
      const k = Math.min(p.length, n - o);
      out.set(k === p.length ? p : p.subarray(0, k), o);
      o += k;
      if (k === p.length) this.pieces.shift();
      else this.pieces[0] = p.subarray(k);
    }
    this.have -= n;
    return out;
  }

  private async readHead(key: Uint8Array): Promise<void> {
    if (key.length !== 32) throw new BadError("key");
    this.header = await this.need(HEADER_LEN);
    const magic = td.decode(this.header.subarray(0, 8));
    if (LEGACY_MAGICS.includes(magic)) throw new LegacyError(magic);
    if (magic !== MAGIC) throw new BadError("magic");
    const n = new DataView((await this.need(4)).buffer).getUint32(0);
    if (n < TAG_LEN || n > MAX_META) throw new BadError("meta length");
    const rec = await this.need(n);
    this.ck = await crypto.subtle.importKey("raw", key as BufferSource, "AES-GCM", false, ["decrypt"]);
    let plain: ArrayBuffer;
    try {
      plain = await this.aesOpen(0, 0, rec);
    } catch {
      throw new BadError("meta");
    }
    let m: Meta;
    try {
      m = JSON.parse(td.decode(plain)) as Meta;
    } catch {
      throw new BadError("meta json");
    }
    if (
      m.v !== 1 ||
      typeof m.name !== "string" ||
      typeof m.mime !== "string" ||
      typeof m.stream !== "boolean" ||
      !Number.isInteger(m.chunk) ||
      m.chunk < 4096 ||
      m.chunk > 16 * 1024 * 1024 ||
      !Number.isSafeInteger(m.size) ||
      m.size < 0
    )
      throw new BadError("meta fields");
    this.meta = m;
  }

  private aesOpen(index: number, flag: number, ct: Uint8Array): Promise<ArrayBuffer> {
    return crypto.subtle.decrypt(
      {
        name: "AES-GCM",
        iv: nonce(this.header, index) as BufferSource,
        additionalData: aad(this.header, index, flag) as BufferSource,
        tagLength: 128,
      },
      this.ck,
      ct as BufferSource,
    );
  }

  private async decryptBlock(index: number, ct: Uint8Array, final: boolean): Promise<Block> {
    try {
      return { data: new Uint8Array(await this.aesOpen(index, final ? 2 : 1, ct)), final, index };
    } catch {
      // A copy cut exactly after a full chunk ends with a chunk that was
      // sealed as "more follows". Say so, rather than "damaged".
      if (final && ct.length === this.meta.chunk + TAG_LEN) {
        let wasMore = false;
        try {
          await this.aesOpen(index, 1, ct);
          wasMore = true;
        } catch {}
        if (wasMore) throw new ShortError("cut at a chunk boundary");
      }
      throw new BadError("chunk " + index);
    }
  }

  private wakeData() {
    const w = this.dataWaiter;
    this.dataWaiter = null;
    w?.();
  }
  private wakeSpace() {
    const w = this.spaceWaiter;
    this.spaceWaiter = null;
    w?.();
  }

  // Reads sealed chunks off the network and starts decrypting them, never
  // more than `depth` ahead of the consumer.
  private async pump(): Promise<void> {
    const full = this.meta.chunk + TAG_LEN;
    try {
      for (let index = 1; ; index++) {
        while (this.q.length >= this.depth && !this.dead) await new Promise<void>((r) => (this.spaceWaiter = r));
        if (this.dead) return;
        await this.fill(full + 1); // the extra byte tells whether this block is the last
        if (this.dead) return;
        const final = this.have <= full;
        if (final && this.have < TAG_LEN) throw new ShortError("short");
        const ct = this.take(final ? this.have : full);
        const p = this.decryptBlock(index, ct, final);
        p.catch(() => {}); // it is awaited later, in order; don't report it twice
        this.q.push(p);
        this.wakeData();
        if (final) break;
      }
    } catch (e) {
      const p = Promise.reject(e);
      p.catch(() => {});
      this.q.push(p);
    } finally {
      this.pumpDone = true;
      this.wakeData();
    }
  }

  /** The next plain chunk (possibly empty, for an empty file), or null at the end. */
  async next(): Promise<Uint8Array | null> {
    if (this.finished) return null;
    if (!this.started) {
      this.started = true;
      void this.pump();
    }
    try {
      for (;;) {
        const p = this.q.shift();
        if (p) {
          this.wakeSpace();
          const b = await p;
          if (b.final && b.data.length === 0 && b.index > 1) throw new BadError("empty final chunk");
          this.total += b.data.length;
          if (!this.meta.stream && this.total > this.meta.size) throw new BadError("size");
          if (b.final) {
            if (!this.meta.stream && this.total !== this.meta.size) throw new BadError("size");
            this.finished = true;
            this.cancel();
          }
          return b.data;
        }
        if (this.pumpDone) {
          this.finished = true;
          return null;
        }
        await new Promise<void>((r) => (this.dataWaiter = r));
      }
    } catch (e) {
      this.cancel();
      throw e;
    }
  }

  /** Plain bytes delivered so far. */
  get delivered(): number {
    return this.total;
  }

  cancel(): void {
    this.dead = true;
    this.wakeSpace();
    this.wakeData();
    try {
      void this.rd.cancel().catch(() => {});
    } catch {}
  }
}

/** A file name safe to hand to the browser's download manager. */
export function safeName(name: string): string {
  // eslint-disable-next-line no-control-regex
  let n = name.replace(/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/g, "").replace(/[\\/:*?"<>|]/g, "_").trim();
  n = n.replace(/^\.+/, "_");
  if (te.encode(n).length > 200) n = Array.from(n).slice(0, 120).join("");
  return n || "download";
}

/** Content-Disposition for a download, with an ASCII fallback and the real name. */
export function dispositionFor(name: string): string {
  const n = safeName(name);
  const ascii = n.replace(/[^\x20-\x7e]/g, "_").replace(/["\\%]/g, "_");
  const star = encodeURIComponent(n).replace(/['()*]/g, (c) => "%" + c.charCodeAt(0).toString(16).toUpperCase());
  return `attachment; filename="${ascii}"; filename*=UTF-8''${star}`;
}

export function explain(e: unknown): string {
  if (e instanceof LegacyError) return LEGACY_MESSAGE;
  return e instanceof ShortError
    ? "The download was cut short. Reload to try again."
    : "This file failed its integrity check, or the key in the link is wrong.";
}

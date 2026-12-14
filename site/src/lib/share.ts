// Share format (engine/internal/share). All of it is big-endian.
//   "SDSHARE1" | 24-byte nonce | [u32 len | secretbox(meta JSON)]
//              | [u32 len | secretbox(<= 64 KiB)] x meta.chunks
//   Meta is {name, size, chunks}. Chunk i uses the nonce with its last 8
//   bytes XORed with i.
//   "SDSHARE2" is the same but for data of unknown length (a folder sent
//   as a zip): meta has only a name, data chunks run to the end, and the
//   last box is a trailer {size, chunks} sealed with index 2^62, which is
//   checked against what was read. A stream without it was cut short.
import nacl from "tweetnacl";

export const API_KEY = "AIzaSyCB4LeuLcoBadR5LUuTzHv4fYCaTFsxa3c";
export const MAGIC1 = "SDSHARE1";
export const MAGIC2 = "SDSHARE2";
export const TRAILER = 1n << 62n;
export const MAX_BOX = 65536 + 16 + 4096;
// From this size on, write straight to a file instead of holding the
// whole download in memory, when the browser can.
export const STREAM_FROM = 64 * 1024 * 1024;

export class ShortError extends Error {} // the connection ended early
export class BadError extends Error {} // failed its checks, or wrong key

export interface Meta {
  name: string;
  size: number;
  chunks: number;
}

export interface Source {
  total: number;
  take(n: number): Promise<Uint8Array>;
  /** True when nothing is left, which a finished stream must be. */
  atEnd(): Promise<boolean>;
  cancel(): void;
}

export type OpenResult =
  | { kind: "ok"; src: Source }
  | { kind: "notReady" }
  | { kind: "error"; message: string };

export interface Head {
  stream: boolean;
  meta: Meta;
  box(i: number, orTrailer: boolean): Promise<{ data: Uint8Array; trailer: boolean }>;
}

export function b64url(s: string): Uint8Array {
  s = s.replace(/-/g, "+").replace(/_/g, "/");
  while (s.length % 4) s += "=";
  return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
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

export function xor(a: Uint8Array, b: Uint8Array): Uint8Array {
  return a.map((x, i) => x ^ b[i]);
}

export function nonceFor(base: Uint8Array, i: number | bigint): Uint8Array {
  const n = base.slice();
  let x = BigInt(i);
  for (let j = 7; j >= 0; j--) {
    n[16 + j] ^= Number(x & 0xffn);
    x >>= 8n;
  }
  return n;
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

// One download of the copy, read piece by piece.
export async function openCopy(fileId: string, onProgress?: (pct: number) => void): Promise<OpenResult> {
  const url =
    "https://www.googleapis.com/drive/v3/files/" + encodeURIComponent(fileId) + "?alt=media&key=" + API_KEY;
  let resp: Response;
  try {
    resp = await fetch(url, { referrerPolicy: "strict-origin" });
  } catch {
    return { kind: "error", message: "Couldn't reach Google Drive. Check your connection and reload." };
  }
  if (resp.status === 404 || resp.status === 403) return { kind: "notReady" };
  if (!resp.ok || !resp.body)
    return { kind: "error", message: "Google Drive returned an error (" + resp.status + "). Try again later." };
  const total = Number(resp.headers.get("content-length")) || 0;
  const reader = resp.body.getReader();
  let buf: Uint8Array = new Uint8Array(0);
  let got = 0;
  let ended = false;
  const fill = async (n: number) => {
    while (buf.length < n) {
      const { done, value } = await reader.read();
      if (done) {
        ended = true;
        throw new ShortError("short");
      }
      got += value.length;
      if (total && onProgress) onProgress(Math.min(100, (got / total) * 100));
      if (buf.length === 0) {
        buf = value;
        continue;
      }
      const nb = new Uint8Array(buf.length + value.length);
      nb.set(buf);
      nb.set(value, buf.length);
      buf = nb;
    }
  };
  return {
    kind: "ok",
    src: {
      total,
      async take(n) {
        await fill(n);
        const out = buf.slice(0, n);
        buf = buf.subarray(n);
        return out;
      },
      async atEnd() {
        if (buf.length) return false;
        if (ended) return true;
        const { done } = await reader.read();
        return done;
      },
      cancel() {
        try {
          reader.cancel();
        } catch {}
      },
    },
  };
}

// Reads the header and the metadata box.
export async function readHead(src: Source, key: Uint8Array): Promise<Head> {
  const head = await src.take(MAGIC1.length + 24);
  const magic = new TextDecoder().decode(head.slice(0, MAGIC1.length));
  if (magic !== MAGIC1 && magic !== MAGIC2) throw new BadError("magic");
  const base = head.slice(MAGIC1.length);
  const box = async (i: number, orTrailer: boolean) => {
    const lb = await src.take(4);
    const len = new DataView(lb.buffer, lb.byteOffset, 4).getUint32(0);
    if (len > MAX_BOX) throw new BadError("len");
    const raw = await src.take(len);
    const opened = nacl.secretbox.open(raw, nonceFor(base, i), key);
    if (opened) return { data: opened, trailer: false };
    if (orTrailer) {
      const t = nacl.secretbox.open(raw, nonceFor(base, TRAILER), key);
      if (t) return { data: t, trailer: true };
    }
    throw new BadError("box");
  };
  const meta = JSON.parse(new TextDecoder().decode((await box(0, false)).data)) as Meta;
  return { stream: magic === MAGIC2, meta, box };
}

// Reads every data chunk and passes it to sink(bytes), checking the totals.
export async function readBody(
  src: Source,
  h: Head,
  sink: (bytes: Uint8Array) => void | Promise<void>,
): Promise<void> {
  let size = 0;
  if (!h.stream) {
    for (let i = 1; i <= h.meta.chunks; i++) {
      const p = (await h.box(i, false)).data;
      size += p.length;
      await sink(p);
    }
    if (size !== h.meta.size) throw new BadError("size");
    return;
  }
  for (let i = 1; ; i++) {
    const { data, trailer } = await h.box(i, true);
    if (trailer) {
      const t = JSON.parse(new TextDecoder().decode(data)) as { size: number; chunks: number };
      if (t.size !== size || t.chunks !== i - 1 || !(await src.atEnd())) throw new BadError("trailer");
      return;
    }
    size += data.length;
    await sink(data);
  }
}

export function explain(e: unknown): string {
  return e instanceof ShortError
    ? "The download was cut short. Reload to try again."
    : "This file failed its integrity check, or the key in the link is wrong.";
}

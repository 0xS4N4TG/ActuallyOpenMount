"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import {
  CopyReader,
  LEGACY_MESSAGE,
  LegacyError,
  STREAM_FROM,
  b64url,
  explain,
  fetchCopy,
  fetchHalf,
  human,
  xor,
} from "@/lib/share";
import { registerSaver, startSaver, type Saver, type SaverEvent } from "@/lib/saver";

// File System Access API, not in lib.dom yet. Used only where the service
// worker can't be (and the browser has it: Chromium).
interface SaveHandle {
  createWritable(): Promise<{
    write(data: Uint8Array): Promise<void>;
    close(): Promise<void>;
    abort(): Promise<void>;
  }>;
}
type SavePicker = (opts: { suggestedName: string }) => Promise<SaveHandle>;

// Without a streaming way to save, a download is held in memory. Past this it
// would likely crash the tab, so say so instead.
const MEMORY_LIMIT = 2 * 1024 * 1024 * 1024;

interface View {
  title: string;
  meta: string;
  err: boolean;
  bar: boolean;
  goHidden: boolean;
  goDisabled: boolean;
  retry: boolean;
  escrow: boolean; // a link whose key is half held by the expiry service
  onGo: (() => void) | null;
}

const OPENING: View = {
  title: "Opening shared file…",
  meta: "This file is encrypted. It's decrypted here, in your browser.",
  err: false,
  bar: false,
  goHidden: false,
  goDisabled: true,
  retry: false,
  escrow: false,
  onGo: null,
};

export default function ShareClient() {
  const [v, setV] = useState<View>(OPENING);
  const barRef = useRef<HTMLElement>(null);
  const runRef = useRef(0);
  const saverRef = useRef<Saver | null>(null);

  const main = useCallback(async () => {
    const run = ++runRef.current;
    // Every write to the page goes through here, so a stale run (a retry, or
    // React remounting in development) can't overwrite a newer one.
    const set = (p: Partial<View>) => {
      if (run === runRef.current) setV((s) => ({ ...s, ...p }));
    };
    const live = () => run === runRef.current;
    const bar = (pct: number) => {
      if (live() && barRef.current) barRef.current.style.width = pct + "%";
    };

    const fail = (msg: string) =>
      set({ title: "Can't open this link", meta: msg, err: true, bar: false, goHidden: true, retry: false, onGo: null });
    // A 404 can mean the copy is still being uploaded, or that the link has
    // expired or was turned off. The page can't tell which.
    const notReady = () =>
      set({
        title: "This link isn't ready",
        meta:
          "This link is still being prepared — try again in a minute. " +
          "If it still doesn't open after a few minutes, it has expired or was turned off by the person who shared it.",
        err: false,
        bar: false,
        goHidden: true,
        retry: true,
        onGo: null,
      });

    saverRef.current?.abort();
    saverRef.current = null;
    bar(0);
    setV(OPENING);

    // The link lives in the #fragment, which is read here, on the client only.
    //   driveID.shareID.A   (A is half of the key; the expiry service holds the other half)
    // A two-part fragment (driveID.key) is from before the expiry service.
    const frag = location.hash.slice(1);
    const parts = frag.split(".");
    if (!frag || parts.length < 2)
      return fail("This link is incomplete. Ask for the full link, including the part after “#”.");
    if (parts.length === 2) return fail(LEGACY_MESSAGE);
    if (parts.length > 3) return fail("This link is damaged.");
    const [fileId, shareId] = parts;
    let key: Uint8Array | null;
    try {
      key = b64url(parts[2]);
    } catch {
      key = null;
    }
    if (!key || key.length !== 32 || !/^[A-Za-z0-9_-]+$/.test(fileId) || !/^[0-9a-f]{32}$/.test(shareId))
      return fail("This link is damaged.");

    set({ escrow: true, title: "Checking this link…", meta: "Checking that this link is still valid." });

    // The expiry service decides whether the link still works: it hands out
    // its half of the key only until the expiry time. The copy's download
    // starts at the same time; it is dropped if the service says no.
    const copyP = fetchCopy(fileId);
    const dropCopy = () =>
      void copyP.then((c) => {
        if (c.kind === "ok") void c.body.cancel().catch(() => {});
      });
    const h = await fetchHalf(shareId);
    if (h.kind !== "ok") {
      dropCopy();
      if (h.kind === "expired")
        return set({
          title: "This link has expired.",
          meta: "Ask the person who shared it to send a new one.",
          err: true,
          bar: false,
          goHidden: true,
          retry: false,
          onGo: null,
        });
      if (h.kind === "gone")
        return set({
          title: "This link doesn't exist or was turned off.",
          meta: "Check that you have the full link, or ask the person who shared it to send a new one.",
          err: true,
          bar: false,
          goHidden: true,
          retry: false,
          onGo: null,
        });
      return set({
        title: "Can't check this link",
        meta:
          h.kind === "network"
            ? "Couldn't reach the service that checks whether this link is still valid. Check your connection and try again."
            : "The service that checks this link returned an error (" + h.status + "). Try again in a moment.",
        err: true,
        bar: false,
        goHidden: true,
        retry: true,
        onGo: null,
      });
    }
    const fullKey = xor(key, h.half);
    set({ title: OPENING.title, meta: OPENING.meta });

    const copy = await copyP;
    if (copy.kind === "notReady") return notReady();
    if (copy.kind === "error") return fail(copy.message);
    let reader: CopyReader;
    let got = 0;
    try {
      reader = await CopyReader.open(copy.body, fullKey, {
        onRead: (n) => {
          got += n;
          if (copy.total) bar(Math.min(100, (got / copy.total) * 100));
        },
      });
    } catch (e) {
      return fail(explain(e));
    }
    const meta = reader.meta;
    set({ title: meta.name, bar: true });
    const unknown = meta.stream; // a folder as a zip: the length isn't known up front
    const kind = unknown ? "Folder, as a zip" : human(meta.size);

    if (unknown || meta.size >= STREAM_FROM) {
      reader.cancel(); // only the header was needed; the real read starts on click
      set({ bar: false, meta: kind + " · getting ready…" });
      const reg = await registerSaver();
      if (!live()) return;
      const picker = (window as unknown as { showSaveFilePicker?: SavePicker }).showSaveFilePicker;
      if (reg) {
        // Main path, in every browser: a service worker decrypts and streams
        // the file into the browser's own download manager.
        set({
          meta: kind + " · ready to save",
          goDisabled: false,
          onGo: () => void saveWithWorker(reg, fileId, fullKey, meta.name, kind),
        });
      } else if (typeof picker === "function") {
        set({
          meta: kind + " · ready to save",
          goDisabled: false,
          onGo: () => void saveToDisk(fileId, fullKey, meta.name, kind),
        });
      } else if (!unknown && meta.size >= MEMORY_LIMIT) {
        fail(
          "This browser can't save a file this large here. Private windows in some browsers turn off what's needed. " +
            "Open the link in a normal window, or in another browser.",
        );
      } else {
        // Nothing streams: fetch it again and decrypt it in memory.
        set({ meta: kind + " · decrypting…", bar: true });
        bar(0);
        got = 0;
        const again = await fetchCopy(fileId);
        if (again.kind === "notReady") return notReady();
        if (again.kind === "error") return fail(again.message);
        try {
          const r2 = await CopyReader.open(again.body, fullKey, {
            onRead: (n) => {
              got += n;
              if (again.total) bar(Math.min(100, (got / again.total) * 100));
            },
          });
          await inMemory(r2, meta.name, kind, unknown);
        } catch (e) {
          fail(explain(e));
        }
      }
      return;
    }

    // Small files: decrypt it all in memory, then offer it.
    set({ meta: kind + " · decrypting…" });
    try {
      await inMemory(reader, meta.name, kind, unknown);
    } catch (e) {
      fail(explain(e));
    }

    async function inMemory(r: CopyReader, name: string, kind: string, unknown: boolean) {
      const out: Uint8Array[] = [];
      for (let c; (c = await r.next()) !== null; ) {
        if (c.length) out.push(c);
        if (!unknown) bar(Math.min(100, (r.delivered / Math.max(1, r.meta.size)) * 100));
      }
      const blob = new Blob(out as BlobPart[], { type: "application/octet-stream" });
      set({
        bar: false,
        meta: (unknown ? human(r.delivered) : kind) + " · decrypted and checked",
        goDisabled: false,
        onGo: () => {
          const a = document.createElement("a");
          a.href = URL.createObjectURL(blob);
          a.download = name;
          a.click();
          setTimeout(() => URL.revokeObjectURL(a.href), 60000);
        },
      });
    }

    // The service worker fetches, decrypts and streams the file to the
    // browser's download manager. This page only starts it and shows progress.
    async function saveWithWorker(
      reg: ServiceWorkerRegistration,
      fileId: string,
      key: Uint8Array,
      name: string,
      kind: string,
    ) {
      set({ goDisabled: true, bar: true, meta: kind + " · starting…" });
      bar(0);
      const total = unknown ? 0 : meta.size;
      const onEvent = (e: SaverEvent) => {
        if (!live()) return;
        if (e.type === "error") console.warn("download stopped:", e.kind, e.message ?? "");
        if (e.type === "started") set({ meta: kind + " · saving…" });
        else if (e.type === "progress") {
          set({ meta: kind + " · saving… " + human(e.bytes) });
          if (total) bar(Math.min(100, (e.bytes / total) * 100));
        } else if (e.type === "done")
          set({
            bar: false,
            meta: human(e.bytes) + " · decrypted, checked and sent to your downloads",
            goDisabled: false,
          });
        else if (e.type === "cancelled") set({ bar: false, meta: kind + " · cancelled", goDisabled: false });
        else if (e.kind === "notReady") notReady();
        else if (e.kind === "legacy") fail(LEGACY_MESSAGE);
        else if (e.kind === "network") fail(e.message ?? "The download failed. Check your connection and try again.");
        else
          fail(
            (e.kind === "short"
              ? "The download was cut short. Reload to try again."
              : "This file failed its integrity check, or the key in the link is wrong.") +
              " The download was stopped, so your browser will show it as failed.",
          );
      };
      try {
        saverRef.current = await startSaver(reg, { fileId, key, name }, onEvent);
      } catch {
        set({
          goDisabled: false,
          err: true,
          bar: false,
          meta: "Couldn't start the download. Reload the page and try again.",
        });
      }
    }

    // Fallback where there is no service worker but there is a file picker
    // (Chromium): ask where first (this needs the click), then download,
    // decrypt and write chunk by chunk. A failed download leaves no partial file.
    async function saveToDisk(fileId: string, key: Uint8Array, name: string, kind: string) {
      const pick = (window as unknown as { showSaveFilePicker: SavePicker }).showSaveFilePicker;
      let handle: SaveHandle;
      try {
        handle = await pick({ suggestedName: name });
      } catch {
        return; // closed the dialog
      }
      set({ goDisabled: true, bar: true, meta: kind + " · saving…" });
      bar(0);
      let w: Awaited<ReturnType<SaveHandle["createWritable"]>> | undefined;
      let r: CopyReader | undefined;
      try {
        w = await handle.createWritable();
        let read = 0;
        const o = await fetchCopy(fileId);
        if (o.kind === "notReady") {
          await w.abort();
          return notReady();
        }
        if (o.kind === "error") {
          await w.abort();
          return fail(o.message);
        }
        r = await CopyReader.open(o.body, key, {
          onRead: (n) => {
            read += n;
            if (o.total) bar(Math.min(100, (read / o.total) * 100));
          },
        });
        for (let c; (c = await r.next()) !== null; ) {
          await w.write(c);
          set({ meta: kind + " · saving… " + human(r.delivered) });
        }
        await w.close();
        set({ bar: false, meta: human(r.delivered) + " · saved, decrypted and checked", goDisabled: false });
      } catch (e) {
        r?.cancel();
        try {
          if (w) await w.abort();
        } catch {}
        fail(explain(e) + " Nothing was saved.");
      }
    }
  }, []);

  useEffect(() => {
    void main();
    return () => {
      runRef.current++;
      saverRef.current?.abort();
    };
  }, [main]);

  return (
    <main className="sharecard" id="main" aria-live="polite">
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img src="/icon.png" alt="" width={56} height={56} />
      <h1 id="title">{v.title}</h1>
      <p className={"meta" + (v.err ? " err" : "")}>{v.meta}</p>
      {v.bar && (
        <div className="sbar">
          <i ref={barRef} />
        </div>
      )}
      <div className="row">
        {!v.goHidden && (
          <button className="btn primary" disabled={v.goDisabled} onClick={() => v.onGo?.()}>
            Download
          </button>
        )}
        {v.retry && (
          <button className="btn second" onClick={() => void main()}>
            Retry
          </button>
        )}
      </div>
      <p className="hint">
        The key is in the link after “#”, which your browser never sends to any server.{" "}
        {v.escrow && "Half of it is checked by a small expiry service, which never sees your file. "}
        Google only stores the encrypted copy.
      </p>
    </main>
  );
}

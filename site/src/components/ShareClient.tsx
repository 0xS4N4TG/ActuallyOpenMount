"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import {
  STREAM_FROM,
  b64url,
  explain,
  fetchHalf,
  human,
  openCopy,
  readBody,
  readHead,
  xor,
} from "@/lib/share";

// File System Access API, not in lib.dom yet.
interface SaveHandle {
  createWritable(): Promise<{
    write(data: Uint8Array): Promise<void>;
    close(): Promise<void>;
    abort(): Promise<void>;
  }>;
}
type SavePicker = (opts: { suggestedName: string }) => Promise<SaveHandle>;

interface View {
  title: string;
  meta: string;
  err: boolean;
  bar: boolean;
  goHidden: boolean;
  goDisabled: boolean;
  retry: boolean;
  escrow: boolean; // a v2 link: half of the key is held by the expiry service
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

    bar(0);
    setV(OPENING);

    // The link lives in the #fragment, which is read here, on the client only.
    //   v2: driveID.shareID.A   (A is half of the key; the expiry service holds the other half)
    //   v1: driveID.key         (links made before the expiry service, or while it was unreachable)
    const frag = location.hash.slice(1);
    const parts = frag.split(".");
    const incomplete = "This link is incomplete. Ask for the full link, including the part after “#”.";
    if (!frag || parts.length < 2) return fail(incomplete);
    if (parts.length > 3) return fail("This link is damaged.");
    const fileId = parts[0];
    const shareId = parts.length === 3 ? parts[1] : null;
    let key: Uint8Array | null;
    try {
      key = b64url(parts[parts.length - 1]);
    } catch {
      key = null;
    }
    if (
      !key ||
      key.length !== 32 ||
      !/^[A-Za-z0-9_-]+$/.test(fileId) ||
      (shareId !== null && !/^[0-9a-f]{32}$/.test(shareId))
    )
      return fail("This link is damaged.");

    set({ escrow: shareId !== null });

    // v2: the expiry service decides whether the link still works. It hands
    // out its half of the key only until the expiry time.
    if (shareId !== null) {
      set({ title: "Checking this link…", meta: "Checking that this link is still valid." });
      const h = await fetchHalf(shareId);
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
      if (h.kind === "network" || h.kind === "error")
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
      key = xor(key, h.half);
      set({ title: OPENING.title, meta: OPENING.meta });
    }

    const opened = await openCopy(fileId, bar);
    if (opened.kind === "notReady") return notReady();
    if (opened.kind === "error") return fail(opened.message);
    const src = opened.src;
    set({ bar: true });
    try {
      const h = await readHead(src, key);
      const meta = h.meta;
      set({ title: meta.name });
      const unknown = h.stream; // a folder as a zip: the length isn't known up front
      const kind = unknown ? "Folder, as a zip" : human(meta.size);
      const picker = (window as unknown as { showSaveFilePicker?: SavePicker }).showSaveFilePicker;

      // Big (or unsized) downloads go straight to a file the person picks,
      // where the browser allows it, so they never sit in memory.
      if (typeof picker === "function" && (unknown || meta.size >= STREAM_FROM)) {
        src.cancel(); // only the header was needed; the real read starts on click
        set({
          bar: false,
          meta: kind + " · ready to save",
          goDisabled: false,
          onGo: () => void saveToDisk(fileId, key!, meta.name, kind),
        });
        return;
      }

      // Otherwise decrypt it all in memory, then offer it.
      set({ meta: kind + " · decrypting…" });
      const parts: Uint8Array[] = [];
      await readBody(src, h, (p) => {
        parts.push(p);
      });
      const blob = new Blob(parts as BlobPart[]);
      set({
        bar: false,
        meta: (unknown ? human(parts.reduce((n, p) => n + p.length, 0)) : kind) + " · decrypted and checked",
        goDisabled: false,
        onGo: () => {
          const a = document.createElement("a");
          a.href = URL.createObjectURL(blob);
          a.download = meta.name;
          a.click();
          setTimeout(() => URL.revokeObjectURL(a.href), 60000);
        },
      });
    } catch (e) {
      fail(explain(e));
    }

    // Streams the decrypted file to disk: ask where first (this needs the
    // click), then download, decrypt and write chunk by chunk. Nothing is kept
    // in memory beyond one chunk, and a failed download leaves no partial file.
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
      try {
        w = await handle.createWritable();
        const o = await openCopy(fileId, bar);
        if (o.kind === "notReady") {
          await w.abort();
          return notReady();
        }
        if (o.kind === "error") {
          await w.abort();
          return fail(o.message);
        }
        const h = await readHead(o.src, key);
        let written = 0;
        const writer = w;
        await readBody(o.src, h, async (p) => {
          await writer.write(p);
          written += p.length;
          set({ meta: kind + " · saving… " + human(written) });
        });
        await w.close();
        set({ bar: false, meta: human(written) + " · saved, decrypted and checked", goDisabled: false });
      } catch (e) {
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

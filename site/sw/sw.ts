/// <reference lib="webworker" />
// Streaming saver for big shared files, in every browser.
//
// The share page registers this worker (scope /s/) and, when the person
// presses Download, hands it the Drive file ID, the key and the name over a
// MessageChannel. It then points a hidden iframe at /s/dl/<random>. This
// worker answers that navigation: it fetches the encrypted copy from Drive,
// decrypts it chunk by chunk (crypto.subtle) and streams the plain bytes
// back as an attachment, so the browser's own download manager writes the
// file to disk and nothing is held in memory beyond a few chunks.
//
// - The key lives only here, in memory, from the message until the download
//   is claimed; it is wiped from the job then and the decrypting reader
//   (which holds a non-extractable CryptoKey) is dropped when it ends.
// - A job can be claimed once. A retry or a resume gets a 410.
// - If anything goes wrong mid-stream (network drop, a failed check) the
//   response stream is errored, so the browser marks the download failed
//   instead of keeping a file that looks complete. The page is told over
//   the channel so it can say what happened.
// - The page posts a "ping" message to this worker every few seconds while a
//   download runs: message events keep the browser from stopping it for idling.
//
// Built into public/sw.js by scripts/build-sw.mjs. Do not edit that file.
import { BadError, CopyReader, LegacyError, ShortError, dispositionFor, fetchCopy } from "../src/lib/share";

declare const self: ServiceWorkerGlobalScope;

const DL = /^\/s\/dl\/([A-Za-z0-9_-]{16,64})$/;
const FILE_ID = /^[A-Za-z0-9_-]{6,200}$/;
const UNCLAIMED_MS = 2 * 60 * 1000;

interface Job {
  fileId: string;
  key: Uint8Array;
  name: string;
  port: MessagePort;
  made: number;
}
const jobs = new Map<string, Job>();

function dropJob(id: string) {
  const j = jobs.get(id);
  if (!j) return;
  j.key.fill(0);
  j.port.close();
  jobs.delete(id);
}

function purge() {
  const now = Date.now();
  for (const [id, j] of jobs) if (now - j.made > UNCLAIMED_MS) dropJob(id);
}

self.addEventListener("install", () => {
  void self.skipWaiting();
});

self.addEventListener("message", (event) => {
  purge();
  const d = event.data as { type?: string; id?: unknown; fileId?: unknown; key?: unknown; name?: unknown } | null;
  const port = event.ports[0];
  if (!d || d.type !== "prepare" || !port) return;
  if (
    typeof d.id !== "string" ||
    !/^[A-Za-z0-9_-]{16,64}$/.test(d.id) ||
    typeof d.fileId !== "string" ||
    !FILE_ID.test(d.fileId) ||
    !(d.key instanceof Uint8Array) ||
    d.key.length !== 32 ||
    typeof d.name !== "string"
  ) {
    port.postMessage({ type: "error", kind: "bad" });
    return;
  }
  dropJob(d.id);
  jobs.set(d.id, { fileId: d.fileId, key: d.key.slice(), name: d.name, port, made: Date.now() });
  port.postMessage({ type: "ready" });
});

self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin) return;
  const m = DL.exec(url.pathname);
  if (!m) return;
  event.respondWith(serve(event, m[1]));
});

const plain = (status: number, text: string) =>
  new Response(text, {
    status,
    headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store", "x-content-type-options": "nosniff" },
  });

function kindOf(e: unknown): "legacy" | "short" | "bad" {
  return e instanceof LegacyError ? "legacy" : e instanceof ShortError ? "short" : "bad";
}

async function serve(event: FetchEvent, id: string): Promise<Response> {
  purge();
  const job = jobs.get(id);
  jobs.delete(id); // single use: a retry or a resume can't read it again
  if (!job || event.request.method !== "GET") {
    if (job) job.port.close();
    return plain(410, "This download has expired. Go back to the share page and press Download again.");
  }
  const { port } = job;
  const ac = new AbortController();
  let finish!: () => void;
  event.waitUntil(new Promise<void>((r) => (finish = r)));
  let reader: CopyReader | null = null;
  let over = false;
  const end = () => {
    if (over) return;
    over = true;
    job.key.fill(0);
    port.onmessage = null;
    port.close();
    finish();
  };
  port.onmessage = (e) => {
    // The page's "abort" stops the download.
    if ((e.data as { type?: string } | null)?.type === "abort") {
      ac.abort();
      reader?.cancel();
      end();
    }
  };
  const fail = (kind: string, message?: string) => {
    if (!over) port.postMessage({ type: "error", kind, message });
    end();
  };

  const res = await fetchCopy(job.fileId, ac.signal);
  if (res.kind !== "ok") {
    fail(res.kind === "notReady" ? "notReady" : "network", res.kind === "error" ? res.message : undefined);
    return plain(502, "Couldn't fetch the shared file.");
  }
  try {
    reader = await CopyReader.open(res.body, job.key);
  } catch (e) {
    fail(kindOf(e), String((e as Error)?.message));
    return plain(502, "Couldn't open the shared file.");
  }
  job.key.fill(0); // the reader holds its own non-extractable copy
  const meta = reader.meta;
  const headers: Record<string, string> = {
    "content-type": "application/octet-stream",
    "content-disposition": dispositionFor(meta.name || job.name),
    "cache-control": "no-store",
    "x-content-type-options": "nosniff",
  };
  if (!meta.stream) headers["content-length"] = String(meta.size);
  port.postMessage({ type: "started", name: meta.name, size: meta.stream ? null : meta.size });

  const rd = reader;
  const body = new ReadableStream<Uint8Array>(
    {
      async pull(c) {
        try {
          for (;;) {
            const b = await rd.next();
            if (b === null) {
              if (!over) port.postMessage({ type: "done", bytes: rd.delivered });
              end();
              c.close();
              return;
            }
            if (b.length === 0) continue;
            c.enqueue(b);
            if (!over) port.postMessage({ type: "progress", bytes: rd.delivered });
            return;
          }
        } catch (e) {
          // Error the stream: the browser fails the download and discards the partial file.
          fail(kindOf(e), String((e as Error)?.message));
          c.error(e instanceof BadError || e instanceof ShortError ? e : new Error("download failed"));
        }
      },
      cancel() {
        rd.cancel();
        ac.abort();
        if (!over) port.postMessage({ type: "cancelled" });
        end();
      },
    },
    new CountQueuingStrategy({ highWaterMark: 2 }),
  );
  return new Response(body, { status: 200, headers });
}

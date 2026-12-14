// Page side of the streaming saver (sw/sw.ts). Browser only.
import { toB64url } from "./share";

export type SaverEvent =
  | { type: "started"; name: string; size: number | null }
  | { type: "progress"; bytes: number }
  | { type: "done"; bytes: number }
  | { type: "cancelled" }
  | { type: "error"; kind: "notReady" | "network" | "short" | "bad" | "legacy"; message?: string };

export interface Saver {
  /** Stops the download (and tells the worker to drop it). */
  abort(): void;
}

const READY_MS = 5000;
const START_MS = 25000;

/**
 * Registers the worker and waits until it is active. Resolves null when the
 * browser can't (no service workers, a private window that disables them,
 * an insecure origin): the caller then falls back to another way to save.
 */
export async function registerSaver(): Promise<ServiceWorkerRegistration | null> {
  try {
    if (!("serviceWorker" in navigator) || !window.isSecureContext) return null;
    const reg = await navigator.serviceWorker.register("/sw.js", { scope: "/s/" });
    const sw = reg.installing ?? reg.waiting ?? reg.active;
    if (!sw) return null;
    if (sw.state !== "activated") {
      await new Promise<void>((resolve, reject) => {
        const t = setTimeout(() => reject(new Error("timeout")), 8000);
        sw.addEventListener("statechange", () => {
          if (sw.state === "activated") {
            clearTimeout(t);
            resolve();
          } else if (sw.state === "redundant") {
            clearTimeout(t);
            reject(new Error("redundant"));
          }
        });
      });
    }
    return reg.active ? reg : null;
  } catch {
    return null;
  }
}

/**
 * Hands the worker the file, key and name, then starts the download by
 * pointing a hidden iframe at /s/dl/<random>, which the worker answers with
 * the decrypted stream as an attachment. Events come back over the channel.
 * Rejects if the worker doesn't acknowledge.
 */
export async function startSaver(
  reg: ServiceWorkerRegistration,
  job: { fileId: string; key: Uint8Array; name: string },
  onEvent: (e: SaverEvent) => void,
): Promise<Saver> {
  const idBytes = crypto.getRandomValues(new Uint8Array(16));
  const id = toB64url(idBytes);
  const ch = new MessageChannel();
  let frame: HTMLIFrameElement | null = null;
  let ping: ReturnType<typeof setInterval> | undefined;
  let watchdog: ReturnType<typeof setTimeout> | undefined;
  let over = false;
  const end = () => {
    if (over) return;
    over = true;
    clearInterval(ping);
    clearTimeout(watchdog);
    ch.port1.close();
    // Leave the iframe a moment: removing it can cancel a download in some browsers.
    const f = frame;
    if (f) setTimeout(() => f.remove(), 5000);
  };
  const acked = new Promise<void>((resolve, reject) => {
    const t = setTimeout(() => reject(new Error("no answer")), READY_MS);
    ch.port1.onmessage = (e: MessageEvent<SaverEvent | { type: "ready" }>) => {
      const m = e.data;
      if (m.type === "ready") {
        clearTimeout(t);
        resolve();
        return;
      }
      if (m.type === "started") clearTimeout(watchdog);
      if (m.type === "done" || m.type === "error" || m.type === "cancelled") end();
      onEvent(m);
    };
  });
  const sw = reg.active;
  if (!sw) throw new Error("no worker");
  sw.postMessage({ type: "prepare", id, fileId: job.fileId, key: job.key, name: job.name }, [ch.port2]);
  try {
    await acked;
  } catch (e) {
    end();
    throw e;
  }
  // A message event now and then keeps the worker from being stopped for idling.
  // It has to be a message to the worker itself: messages on the channel don't
  // pass through the browser and don't count.
  ping = setInterval(() => (reg.active ?? sw).postMessage({ type: "ping" }), 10000);
  watchdog = setTimeout(() => {
    if (over) return;
    end();
    onEvent({ type: "error", kind: "network", message: "Your browser didn't start the download. Try again, or open the link in another browser." });
  }, START_MS);
  frame = document.createElement("iframe");
  frame.hidden = true;
  frame.setAttribute("aria-hidden", "true");
  frame.src = "/s/dl/" + id;
  document.body.appendChild(frame);
  return {
    abort() {
      if (over) return;
      ch.port1.postMessage({ type: "abort" });
      end();
    },
  };
}

// Decrypt throughput and memory of the site's SDSHARE3 decoder (src/lib/share.ts)
// on a big copy served over local HTTP, read through fetch's body stream like
// the page and the service worker do.
//
//   SDSHARE3_BIG_MB=1536 SDSHARE3_FIXTURES=/dir go test ./internal/share -run WriteFixtures   (in engine/)
//   node scripts/sdshare3-bench.mjs /dir/big.sds /dir/manifest.json
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync, statSync } from "node:fs";
import { CopyReader } from "../src/lib/share.ts";

const [file, manifestPath] = process.argv.slice(2);
if (!file || !manifestPath) throw new Error("usage: node scripts/sdshare3-bench.mjs <big.sds> <manifest.json>");
const entry = JSON.parse(readFileSync(manifestPath, "utf8")).find((e) => e.file === "big.sds");
const key = Uint8Array.from(entry.key.match(/../g), (x) => parseInt(x, 16));
const bytes = statSync(file).size;

// The file server is its own process, so its memory isn't counted as ours.
const srv = spawn(process.execPath, ["-e", `
  const http = require("http"), fs = require("fs");
  http.createServer((q, r) => {
    r.writeHead(200, { "content-length": fs.statSync(${JSON.stringify(file)}).size });
    fs.createReadStream(${JSON.stringify(file)}, { highWaterMark: 1 << 20 }).pipe(r);
  }).listen(0, "127.0.0.1", function () { console.log(this.address().port); });
`]);
const port = await new Promise((res) => srv.stdout.once("data", (d) => res(Number(d))));
const mb = (n) => (n / 1048576).toFixed(0);

for (const [label, depth, hash] of [["depth 1", 1], ["depth 2", 2], ["depth 4 (default)", 4], ["depth 8", 8], ["depth 4 + sha256 of output", 4, true]]) {
  const resp = await fetch(`http://127.0.0.1:${port}/`);
  const t0 = performance.now();
  const r = await CopyReader.open(resp.body, key, { depth });
  const h = hash ? createHash("sha256") : null;
  let n = 0, peak = 0;
  const tick = setInterval(() => (peak = Math.max(peak, process.memoryUsage().rss)), 50);
  for (let c; (c = await r.next()) !== null; ) {
    n += c.length;
    h?.update(c);
  }
  clearInterval(tick);
  const secs = (performance.now() - t0) / 1000;
  console.log(
    `${label.padEnd(28)} ${mb(n)} MB plain in ${secs.toFixed(2)} s = ${(n / 1048576 / secs).toFixed(0)} MB/s` +
      `  (peak RSS of this process ${mb(peak)} MB, heap used now ${mb(process.memoryUsage().heapUsed)} MB)` +
      (h ? "  sha256 " + h.digest("hex").slice(0, 12) : ""),
  );
}
console.log(`copy: ${mb(bytes)} MB;  entry sha256 ${entry.sha256.slice(0, 12)};  max RSS over the run ${mb(process.resourceUsage().maxRSS * 1024)} MB`);
srv.kill();

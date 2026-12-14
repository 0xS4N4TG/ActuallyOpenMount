// Cross-checks the site's SDSHARE3 decoder (src/lib/share.ts, run straight by
// Node's type stripping) against copies written by the Go engine.
//
//   SDSHARE3_FIXTURES=/dir go test ./internal/share -run WriteFixtures   (in engine/)
//   node scripts/sdshare3-check.mjs /dir
//
// Checks every copy in /dir/manifest.json (sha256 of the plain bytes), the
// golden vector from engine/internal/share/share_test.go, and that damaged
// copies are refused: flips, cuts (also on chunk boundaries), reordered,
// dropped and repeated chunks, trailing bytes, a wrong key, old formats.
import { createHash } from "node:crypto";
import { createReadStream } from "node:fs";
import { readFile } from "node:fs/promises";
import { Readable } from "node:stream";
import assert from "node:assert/strict";
import { BadError, CopyReader, LegacyError, ShortError } from "../src/lib/share.ts";

const dir = process.argv[2];
if (!dir) throw new Error("usage: node scripts/sdshare3-check.mjs <fixtures dir>");
const hex = (h) => Uint8Array.from(h.match(/../g), (x) => parseInt(x, 16));
const streamOf = (buf, piece = 0) =>
  new ReadableStream({
    start(c) {
      if (!piece) return c.enqueue(buf), c.close();
      for (let o = 0; o < buf.length; o += piece) c.enqueue(buf.subarray(o, o + piece));
      c.close();
    },
  });

async function decode(body, key, opts) {
  const r = await CopyReader.open(body, key, opts);
  const h = createHash("sha256");
  let n = 0;
  for (let c; (c = await r.next()) !== null; ) (h.update(c), (n += c.length));
  return { meta: r.meta, sha: h.digest("hex"), n };
}
const rejects = async (buf, key, cls, what) => {
  try {
    await decode(streamOf(buf, 77_777), key);
  } catch (e) {
    assert.ok(e instanceof (cls ?? Error), `${what}: wrong error ${e?.constructor?.name}: ${e?.message}`);
    return;
  }
  assert.fail(what + ": accepted");
};

let ok = 0;
// 1. Copies from the Go engine.
for (const e of JSON.parse(await readFile(dir + "/manifest.json", "utf8"))) {
  const t0 = performance.now();
  const body = Readable.toWeb(createReadStream(dir + "/" + e.file));
  const r = await decode(body, hex(e.key));
  assert.equal(r.sha, e.sha256, e.file);
  assert.equal(r.n, e.size, e.file);
  assert.equal(r.meta.name, e.name);
  assert.equal(r.meta.stream, e.stream);
  if (!e.stream) assert.equal(r.meta.size, e.size);
  console.log(`ok  ${e.file.padEnd(22)} ${String(e.size).padStart(11)} B  stream=${e.stream}  ${(performance.now() - t0).toFixed(0)} ms`);
  ok++;
}

// 2. Golden vector (same as TestGoldenVector in Go).
const golden = hex(
  "5344534841524533deadbeef0000006329344db6a9ef6a5afa062783b2c851da3dbb89d92c95c4271d8d36f64c2241959adc444689fdd0e0984b403e9b2bd7954b853b8984a59d963b42f0b8a4caf99bbc342c982d5668ea969acb14cd99917b423ae73548bd7b597eaf07306590261e01bab1dcae723613e4b02376d048c063588ad273cf3e9b51",
);
const gkey = Uint8Array.from({ length: 32 }, (_, i) => i);
const g = await decode(streamOf(golden, 1), gkey); // one byte at a time
assert.equal(g.sha, createHash("sha256").update("hello").digest("hex"));
assert.equal(g.meta.name, "hi.txt");
ok++;
console.log("ok  golden vector (fed one byte at a time)");

// 3. Damage. Use the 1 MiB + 1 file (two chunks), and a 3-chunk stream.
const manifest = JSON.parse(await readFile(dir + "/manifest.json", "utf8"));
for (const name of ["file-1048577.sds", "folder.sds", "file-1048576.sds", "file-0.sds"]) {
  const e = manifest.find((x) => x.file === name);
  const key = hex(e.key);
  const enc = new Uint8Array(await readFile(dir + "/" + name));
  const mlen = new DataView(enc.buffer, enc.byteOffset).getUint32(12);
  const bodyAt = 16 + mlen;
  const full = 1048576 + 16;
  const cat = (...p) => Uint8Array.from(p.flatMap((x) => [...x]));
  // wrong key
  const other = key.slice();
  other[0] ^= 1;
  await rejects(enc, other, BadError, name + " wrong key");
  // flips: header, meta, chunk bytes, final tag
  for (const at of [0, 8, 11, 13, 16, bodyAt - 1, bodyAt, bodyAt + 5, enc.length - 1, enc.length - 16]) {
    const bad = enc.slice();
    bad[at] ^= 1;
    await rejects(bad, key, BadError, `${name} flip@${at}`);
  }
  // cuts: anywhere, and on chunk boundaries (a ShortError there)
  for (const cut of [0, 5, 12, 14, bodyAt - 1, bodyAt, enc.length - 1, enc.length - 16]) {
    if (cut < enc.length) await rejects(enc.subarray(0, cut), key, null, `${name} cut@${cut}`);
  }
  for (let b = bodyAt + full; b < enc.length; b += full) {
    for (const cut of [b - 1, b, b + 1]) await rejects(enc.subarray(0, cut), key, null, `${name} cut@${cut}`);
    await rejects(enc.subarray(0, b), key, ShortError, `${name} boundary cut@${b} is a short copy`);
  }
  // trailing bytes
  await rejects(cat(enc, [0]), key, null, name + " +1 byte");
  await rejects(cat(enc, enc.subarray(enc.length - 16)), key, null, name + " +tag");
  // chunk surgery (copies with >= 2 chunks)
  if (enc.length - bodyAt > 2 * full - 1) {
    const c1 = enc.subarray(bodyAt, bodyAt + full);
    const rest = enc.subarray(bodyAt + full);
    const head = enc.subarray(0, bodyAt);
    await rejects(cat(head, rest, c1), key, null, name + " first moved last");
    await rejects(cat(head, c1, c1, rest), key, null, name + " chunk repeated");
    await rejects(cat(head, rest), key, null, name + " first dropped");
  }
  console.log("ok  damage refused:", name);
  ok++;
}

// 4. Old formats and junk.
const old = (m) => cat0(new TextEncoder().encode(m), new Uint8Array(100));
const cat0 = (a, b) => Uint8Array.from([...a, ...b]);
for (const m of ["SDSHARE1", "SDSHARE2"]) await rejects(old(m), gkey, LegacyError, m);
await rejects(old("SDSHARE9"), gkey, BadError, "unknown magic");
await rejects(new Uint8Array(3), gkey, ShortError, "3 bytes");
ok++;
console.log("ok  old formats and junk refused");

// 5. Same result at any pipeline depth and any network piece size.
{
  const e = manifest.find((x) => x.file === "big.sds");
  const buf = new Uint8Array(await readFile(dir + "/" + e.file));
  for (const [depth, piece] of [[1, 16384], [2, 1 << 20], [8, 300_000]]) {
    const r = await decode(streamOf(buf, piece), hex(e.key), { depth });
    assert.equal(r.sha, e.sha256, `depth ${depth} piece ${piece}`);
  }
  console.log("ok  depth 1/2/8 with 16 KiB / 1 MiB / 300 KB network pieces");
  ok++;
}
console.log(`\nall ${ok} groups passed`);

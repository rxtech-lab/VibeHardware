import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import test from "node:test";
import { strToU8, unzipSync, zipSync } from "fflate";
import { droppedFiles, MAX_BYTES, prepareDesign, validateDesign } from "../lib/design";

const demo = new URL("../../Demo/", import.meta.url);
const folder = "Button Display.vibehardware";
const root = new URL(`Button Display/${folder}/`, demo);
const voice = new File([readFileSync(new URL("Voice Pad/Voice Pad.zip", demo))], "Voice Pad.zip");

type MockEntry = { isFile: true; file(done: FileCallback): void } |
  { name: string; createReader(): { readEntries(done: (children: MockEntry[]) => void): void } };

function directory(url = root, name = folder): MockEntry {
  // Mock Chromium's directory API, which may return only part of each folder.
  const children = readdirSync(url, { withFileTypes: true }).map<MockEntry>(entry => {
    if (entry.isDirectory()) return directory(new URL(entry.name + "/", url), entry.name);
    return { isFile: true, file: done => done(new File([readFileSync(new URL(entry.name, url))], entry.name)) };
  });
  return { name, createReader: () => ({ readEntries: done => done(children.splice(0, 1)) }) };
}

test("dropped V3 document preserves embedded models and excludes private session data", async () => {
  const files = await droppedFiles({ items: [{ kind: "file", webkitGetAsEntry: () => directory() }] } as unknown as DataTransfer);
  assert.ok(files.some(file => file.webkitRelativePath.endsWith("design.json")));
  const { name, bytes } = await prepareDesign(files);
  assert.equal(name, folder);
  assert.equal(validateDesign(bytes), folder);
  const corrupt = unzipSync(bytes);
  const circuit = JSON.parse(new TextDecoder().decode(corrupt[folder + "/circuit.json"]));
  delete circuit.models.button.scale;
  corrupt[folder + "/circuit.json"] = strToU8(JSON.stringify(circuit));
  assert.throws(() => validateDesign(zipSync(corrupt, { level: 0 })));
  assert.deepEqual(Object.keys(unzipSync(bytes)).sort(), [
    "assembly.json", "circuit.json", "firmware/main.vh", "models/vh-button.usdz", "project.json",
  ].map(path => folder + "/" + path));
  await assert.rejects(prepareDesign(files.filter(f => !f.name.endsWith(".usdz"))));
  await assert.rejects(prepareDesign([...files, files[0]]));
});

test("Finder export with unrelated project.json and compressed V2 document", async () => {
  const { name, bytes } = await prepareDesign([voice]);
  assert.equal(validateDesign(bytes), "Voice Pad.vibehardware");
  const payload = unzipSync(bytes);
  assert.equal(Object.keys(payload).length, 4);
  payload[name + "/project.json"] = strToU8(JSON.stringify({ name: "Sample", formatVersion: 1 }));
  const stored = zipSync(payload, { level: 0 });
  assert.equal(validateDesign(stored), name);
  assert.equal((await prepareDesign([new File([stored.slice()], name)])).name, name);
  const contents = Object.fromEntries(Object.entries(payload).map(([key, value]) => [key.slice(name.length + 1), value]));
  const picked = await prepareDesign([new File([zipSync(contents).slice()], "鍵盤.vibehardware.zip")]);
  assert.equal(validateDesign(picked.bytes), "鍵盤.vibehardware");
});

test("reject ambiguous, unsafe, oversized and malformed designs", async () => {
  const { name, bytes } = await prepareDesign([voice]);
  const payload = unzipSync(bytes);
  const stored = (extra: Record<string, Uint8Array>) => zipSync({ ...payload, ...extra }, { level: 0 });
  for (const path of ["../private", "Other.vibehardware/project.json", "/outside", "bad\\file"]) {
    const modified = stored({ [path]: strToU8("bad") });
    await assert.rejects(prepareDesign([new File([modified.slice()], "unsafe.zip")]));
    assert.throws(() => validateDesign(modified));
  }
  for (const key of ["design.json", "assembly.json", "circuit.json", "project.json", "models/vh-spare.usdz"]) {
    assert.throws(() => validateDesign(stored({ [name + "/" + key]: strToU8("{}") })));
  }
  assert.throws(() => validateDesign(stored({ [name + "/firmware/main.vh"]: new Uint8Array(65537) })));
  assert.throws(() => validateDesign(zipSync(payload))); // Worker never inflates user data
  await assert.rejects(prepareDesign([{ name: "large.zip", size: MAX_BYTES + 1 } as File]), /Invalid/);
  const damaged = Buffer.from(bytes);
  damaged[damaged.indexOf("Voice Pad", 80)] ^= 1;
  assert.throws(() => validateDesign(damaged));
  bytes[30] ^= 1; // only the local header filename was changed
  assert.throws(() => validateDesign(bytes));
});

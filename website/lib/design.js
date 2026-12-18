import { inflateSync, ZipPassThrough, zipSync } from "fflate";

const MiB = 1024 * 1024;
export const MAX_BYTES = 40 * MiB;
const utf8 = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });
const packageName = /^.+\.vibehardware$/i;
const validID = /^[a-z_][a-z0-9_]{0,47}$/i;
const required = ["project.json", "circuit.json", "assembly.json", "firmware/main.vh"];

function check(condition) {
  if (!condition) throw new Error("Invalid VibeHardware design package");
}

function safePath(path) {
  check(path.length <= 1024 && !/[\\:\x00-\x1f\x7f]/.test(path));
  check(path.replace(/\/$/, "").split("/").every(p => p && p !== "." && p !== ".."));
}

// Finder can use DEFLATE and data descriptors. The Worker accepts only our
// stored ZIP, without gaps, descriptors or metadata. Keep large models as views
// over the original buffer and verify both names before trusting any entry.
function entries(bytes, kind) {
  check(bytes instanceof Uint8Array && bytes.length >= 22 && bytes.length <= MAX_BYTES);
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const u16 = at => view.getUint16(at, true);
  const u32 = at => view.getUint32(at, true);
  const end = bytes.length - 22;
  const count = u16(end + 10), directory = u32(end + 16);
  check(u32(end) === 0x06054b50 && u32(end + 4) === 0 && u16(end + 20) === 0);
  check(count && count <= 1024 && count === u16(end + 8) && directory + u32(end + 12) === end);
  const files = new Map();
  let pos = directory, next = 0, total = 0;
  for (let i = 0; i < count; i++) {
    const local = u32(pos + 42), flags = u16(pos + 8), method = u16(pos + 10);
    const size = u32(pos + 24), packed = u32(pos + 20), length = u16(pos + 28);
    const start = local + 30 + length + u16(local + 28);
    const extra = u16(pos + 30) + u16(pos + 32);
    check(u32(pos) === 0x02014b50 && u32(local) === 0x04034b50 && length <= 1024);
    check(!(flags & 1) && u16(local + 6) === flags && u16(local + 8) === method);
    check(method === 0 ? size === packed : kind === "finder" && method === 8);
    check(start + packed <= directory && u16(local + 26) === length && u16(pos + 34) === 0);
    check((u32(pos + 38) >>> 28) !== 10); // Unix symlink
    if (!(flags & 8)) {
      check(u32(local + 18) === packed && u32(local + 22) === size && u32(local + 14) === u32(pos + 16));
    }
    if (kind === "upload") {
      check(local === next && !(flags & ~0x800) && !extra && !u16(local + 28) && !u32(pos + 38));
    }
    const path = utf8.decode(bytes.subarray(pos + 46, pos + 46 + length));
    safePath(path);
    check(path === utf8.decode(bytes.subarray(local + 30, local + 30 + length)) && !files.has(path));
    total += size;
    check(total <= MAX_BYTES);
    next = start + packed;
    const data = bytes.subarray(start, next), crc = u32(pos + 16);
    files.set(path, { size, read() {
      const content = method ? inflateSync(data, { out: new Uint8Array(size) }) : data;
      const checksum = new ZipPassThrough(path);
      checksum.ondata = () => {};
      checksum.push(content, true);
      check((checksum.crc >>> 0) === crc && content.length === size);
      return content;
    } });
    if (kind === "model" && i === 0) {
      check(!local && /\.usd[ac]?$/i.test(path) && /^(#usda |PXR-USDC)/.test(utf8.decode(data.subarray(0, 8))));
    }
    pos += 46 + length + extra;
  }
  check(pos === end && (kind !== "upload" || next === directory));
  return files;
}

function inspect(files) {
  const json = key => JSON.parse(utf8.decode(files[key]));
  const { formatVersion, name } = json("project.json");
  check([1, 2, 3].includes(formatVersion) && typeof name === "string" && name.trim() && name.length <= 256);
  const { components, wires, models = {}, product } = json("circuit.json");
  const assembly = json("assembly.json");
  check(Array.isArray(components) && components.length && Array.isArray(wires) && wires.length <= 64);
  check(formatVersion !== 2 || (product && Array.isArray(product.features)));
  const parts = new Map(components.map(c => [c.id, c.part]));
  check(components.every(c => typeof c.part.identifier === "string" && Array.isArray(c.position)));
  for (const wire of wires) {
    for (const pin of [wire.start, wire.end]) check(Object.hasOwn(parts.get(pin.componentID).pins, pin.name));
  }
  const ids = new Set();
  for (const item of [...components, ...wires]) {
    const { id, assembly: step } = item;
    check(typeof id === "string" && validID.test(id) && !ids.has(id));
    ids.add(id);
    check(Number.isInteger(step.step) && typeof step.instruction === "string" && typeof step.layer === "string");
    check(Array.isArray(step.offset) && step.offset.length === 3 && step.offset.every(Number.isFinite));
    const expected = assembly[id];
    check(["step", "instruction", "layer"].every(k => step[k] === expected[k]));
    check(Array.isArray(expected.offset) && expected.offset.length === 3 && step.offset.every((n, i) => expected.offset[i] === n));
  }
  utf8.decode(files["firmware/main.vh"]);
  check(models && typeof models === "object" && !Array.isArray(models) && Object.keys(models).length <= 64);
  const paths = [...required], seen = new Set();
  const vector = (v, limit) => Array.isArray(v) && v.length === 3 &&
    v.every(n => Number.isFinite(n) && Math.abs(n) <= limit);
  let total = 0;
  for (const id of Object.keys(models)) {
    const { name, scale, rotationDegrees, offset } = models[id];
    check(validID.test(id) && !seen.has(id.toLowerCase()));
    check(typeof name === "string" && /^.+\.usdz$/i.test(name) && new TextEncoder().encode(name).length <= 128);
    check(!/[\\/\x00-\x1f\x7f]/.test(name) && Number.isFinite(scale) && scale >= 0.01 && scale <= 100);
    check(vector(rotationDegrees, 360) && vector(offset, 500));
    seen.add(id.toLowerCase());
    const path = `models/vh-${id}.usdz`;
    const data = files[path];
    check(data && (total += data.length) <= 32 * MiB);
    entries(data, "model");
    paths.push(path);
  }
  return paths;
}

// ProjectDocument.swift stores private drafts and transcripts in design.json.
// Only retain files referenced by the circuit, even when given a whole export.
function select(source, strict) {
  const roots = [...source.keys()].filter(p => /(?:^|\/)[^/]+\.vibehardware\/project\.json$/i.test(p)
    && !p.startsWith("__MACOSX/"));
  check(roots.length === 1);
  const root = roots[0].slice(0, -"project.json".length);
  const name = root.split("/").at(-2);
  check(packageName.test(name) && name.length <= 180 && (!strict || root === name + "/"));
  const selected = {};
  let total = 0;
  for (const [path, item] of source) {
    safePath(path);
    if (!path.startsWith(root)) continue;
    const key = path.slice(root.length);
    const model = /^models\/vh-[a-z_][a-z0-9_]{0,47}\.usdz$/i.test(key);
    if (!required.includes(key) && !model) continue;
    check(item.size <= (model ? 32 * MiB : key === "firmware/main.vh" ? 65536 : MiB));
    total += item.size;
    check(total <= MAX_BYTES);
    selected[key] = item;
  }
  check(required.every(key => selected[key]));
  return { name, selected };
}

/**
 * Validate a stored upload and decode it for display. Returns the package name,
 * the project title, parts, wires, firmware and each custom USDZ model's bytes.
 */
export function openDesign(bytes) {
  const archive = entries(bytes, "upload");
  const { name, selected } = select(archive, true);
  for (const key of Object.keys(selected)) selected[key] = selected[key].read();
  check(inspect(selected).length === archive.size);
  const json = key => JSON.parse(utf8.decode(selected[key]));
  const { components, wires, models = {} } = json("circuit.json");
  return {
    name, title: json("project.json").name, components, wires,
    firmware: utf8.decode(selected["firmware/main.vh"]),
    models: Object.fromEntries(Object.entries(models).map(([id, model]) =>
      [id, { ...model, bytes: selected[`models/vh-${id}.usdz`] }])),
  };
}

export function validateDesign(bytes) {
  return openDesign(bytes).name;
}

export async function prepareDesign(files) {
  check(files.length && files.length <= 1024);
  let source = new Map();
  if (files.length === 1 && /\.(zip|vibehardware)$/i.test(files[0].name)) {
    check(files[0].size <= MAX_BYTES);
    source = entries(new Uint8Array(await files[0].arrayBuffer()), "finder");
    // Some file pickers archive just the contents of the selected package.
    const root = files[0].name.replace(/\.zip$/i, "");
    if (packageName.test(root) && source.has("project.json")) {
      source = new Map([...source].map(([path, entry]) => [root + "/" + path, entry]));
    }
  } else {
    for (const file of files) {
      const path = file.webkitRelativePath || file.name;
      check(!source.has(path));
      source.set(path, { size: file.size, read: async () => new Uint8Array(await file.arrayBuffer()) });
    }
  }
  const { name, selected } = select(source, false);
  for (const key of Object.keys(selected)) selected[key] = await selected[key].read();
  const archive = Object.fromEntries(inspect(selected).map(key => [name + "/" + key, selected[key]]));
  const bytes = zipSync(archive, { level: 0 });
  check(bytes.length <= MAX_BYTES);
  return { name, bytes };
}

export async function droppedFiles(dataTransfer) {
  const items = Array.from(dataTransfer.items ?? []).filter(item => item.kind === "file");
  const roots = items.map(item => item.webkitGetAsEntry?.());
  if (!roots.length || roots.some(root => !root)) return Array.from(dataTransfer.files);
  check(roots.length === 1);
  const files = [];
  let count = 0;
  async function visit(entry, prefix) {
    check(++count <= 1024 && prefix.length <= 1024);
    if (entry.isFile) {
      const file = await new Promise((resolve, reject) => entry.file(resolve, reject));
      Object.defineProperty(file, "webkitRelativePath", { value: prefix + file.name });
      files.push(file);
      return;
    }
    const reader = entry.createReader();
    while (true) {
      const batch = await new Promise((resolve, reject) => reader.readEntries(resolve, reject));
      if (!batch.length) return;
      for (const child of batch) await visit(child, prefix + entry.name + "/");
    }
  }
  await visit(roots[0], "");
  return files;
}

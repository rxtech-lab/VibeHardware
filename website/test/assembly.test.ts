import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { strToU8, unzipSync, zipSync } from "fflate";
import { Box3, Raycaster, Vector3 } from "three";
import { assemblyItems, buildAssembly } from "../components/assemblyScene";
import { openDesign, prepareDesign } from "../lib/design";
import type { Circuit } from "../lib/types";

const demo = new URL("../../Demo/", import.meta.url);
const voice = new File([readFileSync(new URL("Voice Pad/Voice Pad.zip", demo))], "Voice Pad.zip");

test("a product replaces the underlying circuit in assembly, picking and explosion", async () => {
  const design = openDesign((await prepareDesign([voice])).bytes);
  const items = assemblyItems(design);
  assert.equal(items.components.length, 17);
  assert.deepEqual(items.wires, []);
  const scene = await buildAssembly(design);
  assert.equal(scene.object("pico"), undefined);
  const cap = scene.object("cap_confirm")!;
  assert.deepEqual(cap.position.toArray(), [-20, 28.75, 11]);
  const ray = new Raycaster(new Vector3(-20, 100, 11), new Vector3(0, -1, 0));
  assert.equal(scene.owner(ray.intersectObject(scene.root)[0].object), "cap_confirm");
  assert.equal(ray.intersectObject(scene.object("panel")!).length, 0);
  scene.separate(1);
  assert.equal(cap.position.y, 100.75);
  assert.equal(scene.object("tray")!.position.y, 8.7);
  assert.equal(scene.object("panel")!.position.y, 49.2);
});

test("V3 product loads custom keycaps and accessories by product part ID", async () => {
  const { name, bytes } = await prepareDesign([voice]);
  const files = unzipSync(bytes);
  const path = name + "/circuit.json";
  const circuit: Circuit = JSON.parse(new TextDecoder().decode(files[path]));
  files[name + "/project.json"] = strToU8(JSON.stringify({ formatVersion: 3, name: "Underlying circuit" }));
  circuit.product!.accessories = [{ id: "extra_trim", name: "Trim", position: [0, 21, -10], size: [60, 2, 12] }];
  circuit.models = {};
  const model = readFileSync(new URL("Button Display/Button Display.vibehardware/models/vh-button.usdz", demo));
  for (const id of ["cap_confirm", "extra_trim"]) {
    files[name + "/models/vh-" + id + ".usdz"] = model;
    circuit.models[id] = { name: "Button.usdz", rotationDegrees: [0, 0, 0], scale: 1, offset: [1, 0, 0] };
  }
  files[path] = strToU8(JSON.stringify(circuit));
  const design = openDesign(zipSync(files, { level: 0 }));
  assert.equal(design.title, "Voice Pad");
  const scene = await buildAssembly(design);
  for (const id of ["cap_confirm", "extra_trim"]) {
    const group = scene.object(id)!;
    assert.equal(scene.owner(group.getObjectByName("Model_Arcade_Orange_usdz")), id);
    const center = new Box3().setFromObject(group).getCenter(new Vector3());
    assert.ok(Math.abs(center.x - group.position.x - 1) < 0.001);
  }
  assert.deepEqual(scene.object("extra_trim")!.position.toArray(), [0, 21, -10]);
  circuit.product!.features.push(circuit.product!.features[0]);
  files[path] = strToU8(JSON.stringify(circuit));
  assert.throws(() => openDesign(zipSync(files, { level: 0 })));
});

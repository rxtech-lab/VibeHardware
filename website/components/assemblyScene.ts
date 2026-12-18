import type { Component, Model, Pin, Vector, Wire } from "../lib/types";
import type { OpenDesign } from "../lib/design";
import { productParts, type ProductPart } from "./productParts";
import { addLegend, productGeometry } from "./productGeometry";
import * as THREE from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";
import { disposeModel, parseModel } from "./scene";

// Parts without a custom model are drawn as boxes of their catalog size, in mm,
// coloured by family so the layout reads at a glance.
const families: [RegExp, number][] = [
  [/pico|rp2040|esp32|arduino|controller|mcu/i, 0x2c7a4b],
  [/breadboard|perfboard|pcb/i, 0xf4f2ea],
  [/button|switch|key/i, 0xff6a2b],
  [/led|light|lamp/i, 0xe0352b],
  [/resistor|capacitor|diode/i, 0xc9a46a],
  [/display|oled|screen|eink|lcd/i, 0x26282e],
  [/speaker|buzzer|mic/i, 0x4b4f5a],
  [/base|lid|case|enclosure|shell|tray/i, 0xd9d8d0],
];
const fallback = [0x5b7bd5, 0x8b6fd1, 0x3aa6a0, 0xd58f3a];

const vector = (v: Vector) => new THREE.Vector3(...v);

function partColor(component: Component, index: number) {
  const text = component.part.identifier + " " + component.id;
  return families.find(([pattern]) => pattern.test(text))?.[1] ?? fallback[index % fallback.length];
}

// An enclosure that surrounds other parts is see-through, so the inside stays visible.
function encloses(component: Component, components: Component[]) {
  const [w, h, d] = component.part.size;
  const [x, y, z] = component.position;
  return components.some(({ id, position: [px, py, pz] }) => id !== component.id &&
    Math.abs(px - x) < w / 2 && Math.abs(py - y) < h / 2 && Math.abs(pz - z) < d / 2);
}

function box(component: Component, index: number, see: boolean) {
  const [w, h, d] = component.part.size.map((n) => Math.max(n, 0.4));
  const radius = Math.max(0, Math.min(1.2, Math.min(w, h, d) / 2 - 0.05));
  const material = new THREE.MeshStandardMaterial({
    color: partColor(component, index), roughness: 0.55, metalness: 0.05,
    ...(see && { transparent: true, opacity: 0.2, depthWrite: false }),
  });
  return new THREE.Mesh(new RoundedBoxGeometry(w, h, d, 2, radius), material);
}

// Match ModelPlacement.swift: fit the model's bounds into the part, then apply
// its own scale, rotation (Z·Y·X) and offset.
async function placeModel(model: Model & { bytes: Uint8Array }, size: Vector) {
  const source = await parseModel(model.bytes.slice().buffer);
  const bounds = new THREE.Box3().setFromObject(source);
  const extents = bounds.getSize(new THREE.Vector3());
  const scale = Math.min(...size.map((n, i) => n / extents.getComponent(i)).filter(Number.isFinite)) * model.scale;
  if (!(scale > 0 && Number.isFinite(scale))) {
    disposeModel(source);
    throw new Error("Empty model");
  }
  source.scale.setScalar(scale);
  source.position.copy(bounds.getCenter(new THREE.Vector3()).multiplyScalar(-scale));
  const pivot = new THREE.Group();
  pivot.rotation.set(...model.rotationDegrees.map(THREE.MathUtils.degToRad) as Vector, "ZYX");
  pivot.position.copy(vector(model.offset));
  pivot.add(source);
  return pivot;
}

export function assemblyItems(design: OpenDesign) {
  return design.product
    ? { components: productParts(design.product), wires: [] }
    : { components: design.components, wires: design.wires };
}

/**
 * Build a three.js group for a decoded design. `separate(0…1)` moves each part
 * and wire along its assembly offset, like the exploded view in the Mac app.
 */
export async function buildAssembly(design: OpenDesign, items = assemblyItems(design)) {
  const root = new THREE.Group();
  const parts = new Map<string, { component: Component | ProductPart; group: THREE.Group }>();
  const wires = new Map<string, { wire: Wire; mesh: THREE.Mesh<THREE.TubeGeometry> }>();
  let separation = 0;

  for (const [index, component] of items.components.entries()) {
    const group = new THREE.Group();
    group.name = component.name;
    const product = "kind" in component;
    if (!product) group.rotation.y = component.rotation ?? 0;
    let body;
    if (design.models[component.id]) {
      const size = product ? component.size : component.part.size;
      body = await placeModel(design.models[component.id], size).catch(() => null);
    }
    body ??= product ? productGeometry(design.product!, component)
      : box(component, index, encloses(component, design.components));
    group.add(body);
    if (product) addLegend(group, component);
    group.traverse((object) => { if (object instanceof THREE.Mesh) object.userData.label = component.name; });
    group.userData.id = component.id;
    root.add(group);
    parts.set(component.id, { component, group });
  }

  function pin({ componentID, name }: Pin) {
    const { component, group } = parts.get(componentID)!;
    if (!("part" in component)) throw new Error("Invalid circuit pin");
    return vector(component.part.pins[name]).applyQuaternion(group.quaternion).add(group.position);
  }

  function route(wire: Wire) {
    const rise = vector(wire.assembly.offset).multiplyScalar(separation);
    const a = pin(wire.start), d = pin(wire.end);
    const b = a.clone().add(vector(wire.handles[0])).add(rise);
    const c = d.clone().add(vector(wire.handles[1])).add(rise);
    return new THREE.TubeGeometry(new THREE.CubicBezierCurve3(a, b, c, d), 48, 0.55, 6, false);
  }

  function separate(amount: number) {
    separation = Math.max(0, Math.min(1, amount));
    for (const { component, group } of parts.values()) {
      group.position.copy(vector(component.position)).addScaledVector(vector(component.assembly.offset), separation);
    }
    root.updateMatrixWorld(true);
    for (const { wire, mesh } of wires.values()) {
      mesh.geometry.dispose();
      mesh.geometry = route(wire);
    }
  }

  separate(0);
  for (const wire of items.wires) {
    const material = new THREE.MeshStandardMaterial({ color: wire.color & 0xffffff, roughness: 0.4 });
    const mesh = new THREE.Mesh(route(wire), material);
    mesh.name = wire.name;
    mesh.userData = { label: wire.name, id: wire.id };
    root.add(mesh);
    wires.set(wire.id, { wire, mesh });
  }

  return {
    root,
    separate,
    /** The part group or wire mesh for an assembly item ID. */
    object: (id: string) => parts.get(id)?.group ?? wires.get(id)?.mesh,
    /** The assembly item ID that owns a picked mesh. */
    owner(mesh?: THREE.Object3D): string | null {
      for (let node = mesh ?? null; node; node = node.parent) if (node.userData?.id) return node.userData.id;
      return null;
    },
  };
}

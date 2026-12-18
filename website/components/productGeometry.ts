import * as THREE from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";
import type { Product } from "../lib/types";
import { fasteners, plate, type ProductPart } from "./productParts";

// Draw profiles in the X/Z plane, then extrude down from the upper face.
function rounded(w: number, d: number, r: number, x = 0, z = 0, slot = false) {
  const a = x - w / 2, b = x + w / 2, c = z - d / 2, e = z + d / 2;
  const s = new THREE.Shape();
  if (!r) {
    s.moveTo(a, c);
    s.lineTo(b, c);
    s.lineTo(b, e);
    s.lineTo(a, e);
    return s;
  }
  s.moveTo(slot ? 5 : a + r, c);
  s.lineTo(b - r, c);
  s.absarc(b - r, c + r, r, -Math.PI / 2, 0);
  s.lineTo(b, e - r);
  s.absarc(b - r, e - r, r, 0, Math.PI / 2);
  s.lineTo(a + r, e);
  s.absarc(a + r, e - r, r, Math.PI / 2, Math.PI);
  s.lineTo(a, c + r);
  s.absarc(a + r, c + r, r, Math.PI, Math.PI * 1.5);
  return s;
}

function circle(x: number, z: number, radius: number) {
  return new THREE.Path().absarc(x, z, radius, 0, 2 * Math.PI);
}

function extrude(shape: THREE.Shape, depth: number) {
  return new THREE.ExtrudeGeometry(shape, { depth, bevelEnabled: false })
    .rotateX(Math.PI / 2).translate(0, depth / 2, 0);
}

function panel(p: Product) {
  const shape = rounded(p.width, p.depth, p.radius);
  const gap = 2 * p.clearance;
  for (const [x, z] of fasteners(p)) shape.holes.push(circle(x, z, 1.25 + p.clearance));
  for (const { kind, x, z } of p.features) {
    switch (kind) {
      case "key": shape.holes.push(rounded(14 + gap, 14 + gap, 0, x, z)); break;
      case "led": shape.holes.push(circle(x, z, 2.5 + Math.min(p.clearance, 0.25))); break;
      case "display": shape.holes.push(rounded(28 + gap, 10 + gap, 0.6, x, z)); break;
      case "microphone":
        for (let i = -1; i <= 1; i++) shape.holes.push(rounded(1.4, i ? 6 : 8, 0.65, x + i * 2.6, z));
        break;
      case "speaker":
        for (let i = -3; i <= 3; i++) shape.holes.push(rounded([16.4, 15.6, 13, 7.2][Math.abs(i)], 1.4, 0.65, x, z + i * 2.4));
    }
  }
  return extrude(shape, plate);
}

function trayWalls(p: Product, slot: boolean) {
  const { width, depth, radius, wall } = p;
  const shape = rounded(width, depth, radius, 0, 0, slot);
  const x = width / 2 - wall, z = depth / 2 - wall, bevel = 14.5 - 2 * wall;
  // The upper wall opens into the cavity through a 10 mm rear cable slot.
  const inside = slot ? shape : new THREE.Path();
  if (slot) {
    shape.lineTo(-5, -depth / 2);
    shape.lineTo(-5, -z);
  } else {
    inside.moveTo(x - bevel, -z);
    shape.holes.push(inside);
  }
  inside.lineTo(-x + bevel, -z);
  inside.lineTo(-x, -z + bevel);
  inside.lineTo(-x, z - bevel);
  inside.lineTo(-x + bevel, z);
  inside.lineTo(x - bevel, z);
  inside.lineTo(x, z - bevel);
  inside.lineTo(x, -z + bevel);
  if (slot) {
    inside.lineTo(x - bevel, -z);
    shape.lineTo(5, -z);
    shape.lineTo(5, -depth / 2);
  }
  for (const [px, pz] of fasteners(p)) shape.holes.push(circle(px, pz, 1));
  return shape;
}

const dark = 0x141923, alloy = 0x929dae;

// Surfaces and local offsets follow ProductGeometry.swift and PanelMesh.swift.
export function productGeometry(p: Product, part: ProductPart) {
  const group = new THREE.Group();
  const [w, h, d] = part.size;
  const color = part.color ?? 0x8298ab;
  function add(geometry: THREE.BufferGeometry, rgb: number, y = 0, x = 0) {
    const material = new THREE.MeshStandardMaterial({ color: rgb, roughness: 0.48, metalness: rgb === alloy ? 0.7 : 0 });
    const mesh = new THREE.Mesh(geometry, material);
    mesh.position.set(x, y, 0);
    group.add(mesh);
  }
  const cylinder = (r: number, height: number, rgb: number, y: number, x = 0) =>
    add(new THREE.CylinderGeometry(r, r, height, 40), rgb, y, x);
  switch (part.kind) {
    case "tray":
      add(extrude(rounded(w, d, p.radius), p.wall), color, (p.wall - h) / 2);
      add(extrude(trayWalls(p, false), h - p.wall - 6), color, (p.wall - 6) / 2);
      add(extrude(trayWalls(p, true), 6), color, h / 2 - 3);
      break;
    case "panel": add(panel(p), color); break;
    case "switch":
      add(new RoundedBoxGeometry(14, 5, 14, 2, 1), dark, -3.5);
      add(extrude(rounded(16, 16, 1), 1), 0x393f4d, -0.5);
      add(new RoundedBoxGeometry(12, 2.5, 12, 2, 1.2), dark, 1.25);
      add(new THREE.BoxGeometry(4, 6.5, 1.2), 0xdb7840, 5.75);
      add(new THREE.BoxGeometry(1.2, 6.5, 4), 0xdb7840, 5.75);
      for (const x of [-3, 3]) add(new THREE.BoxGeometry(0.8, 3, 0.6), 0xe4a855, -7.5, x);
      break;
    case "cap": {
      const cap = extrude(rounded(w, d, 2.5), 4.5);
      const points = cap.attributes.position;
      for (let i = 0; i < points.count; i++) {
        if (points.getY(i) > 0) points.setXYZ(i, points.getX(i) * 0.79, points.getY(i), points.getZ(i) * 0.79);
      }
      cap.computeVertexNormals();
      add(cap, color, 1.5);
      cylinder(3.7, 3, color, -2.25);
      break;
    }
    case "led":
      cylinder(2.5, 3.1, color, 0.45);
      add(new THREE.SphereGeometry(2.5, 40, 16, 0, 2 * Math.PI, 0, Math.PI / 2), color, 2);
      cylinder(3, 1, color, -1.6);
      for (const x of [-1.27, 1.27]) cylinder(0.3, 2.4, alloy, -3.3, x);
      break;
    case "microphone":
      cylinder(5, 4.4, alloy, -0.3);
      cylinder(4.9, 0.6, dark, 2.2);
      break;
    case "speaker":
      cylinder(6.5, 2, alloy, -2);
      cylinder(10, 4, 0x404957, 1);
      cylinder(8.8, 0.1, dark, 2.96);
      break;
    case "display":
      add(new RoundedBoxGeometry(32, 4, 14, 2, 1), 0x12413d, -0.8);
      add(extrude(rounded(28, 10, 0.6), plate), 0x061426, 2);
      break;
    case "screw":
      cylinder(1.25, 10, alloy, -1);
      cylinder(2.5, 1.7, alloy, 4.85);
      cylinder(2.2, 0.28, alloy, 5.84);
      add(new THREE.CylinderGeometry(1.1, 1.1, 0.03, 6), dark, 5.985);
      break;
    case "accessory": add(new THREE.BoxGeometry(w, h, d), color);
  }
  return group;
}

export function addLegend(group: THREE.Group, part: ProductPart) {
  if (!part.legend?.trim() || typeof document === "undefined") return;
  const bounds = new THREE.Box3().setFromObject(group);
  const size = bounds.getSize(new THREE.Vector3());
  const canvas = document.createElement("canvas");
  canvas.width = 512;
  canvas.height = Math.round(canvas.width * (part.kind === "cap" ? 0.39 : 0.17));
  const context = canvas.getContext("2d")!;
  context.font = "bold " + Math.floor(canvas.height * 0.85) + "px sans-serif";
  context.textAlign = "center";
  context.textBaseline = "middle";
  context.fillStyle = "#fff";
  context.fillText(part.legend.trim(), canvas.width / 2, canvas.height / 2, canvas.width);
  const color = part.color!;
  const brightness = (color >> 16) * 299 + ((color >> 8) & 255) * 587 + (color & 255) * 114;
  const ink = part.kind === "display" ? color : brightness > 160000 ? 0x172233 : 0xffffff;
  const mesh = new THREE.Mesh(new THREE.PlaneGeometry(size.x * 0.72, size.z * 0.28),
    new THREE.MeshBasicMaterial({ map: new THREE.CanvasTexture(canvas), color: ink, transparent: true, depthWrite: false }));
  mesh.rotation.x = -Math.PI / 2;
  bounds.getCenter(mesh.position);
  mesh.position.y = bounds.max.y + 0.05;
  group.add(mesh);
}

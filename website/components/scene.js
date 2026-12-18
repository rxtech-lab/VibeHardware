import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";
import { USDLoader } from "three/addons/loaders/USDLoader.js";
import { unzipSync } from "three/addons/libs/fflate.module.js";

// Shared by the USDZ importer and the submitted-design viewer.
export function parseModel(buffer) {
  // USDZ uses stored ZIP entries. Check the directory before extracting anything.
  let entries = 0;
  let bytes = 0;
  const archive = unzipSync(new Uint8Array(buffer), {
    filter({ name, size, originalSize, compression }) {
      entries++;
      bytes += size;
      if (compression || size !== originalSize || bytes > buffer.byteLength) {
        throw new Error("Invalid USDZ entry");
      }
      return entries === 1 && /\.usda?$/i.test(name);
    },
  });
  // Three's USDA parser expects a line break between prim metadata and the body.
  // VibeHardware uses the compact closing syntax. Other tools can name this
  // layer freely, and .usd files can also contain binary data.
  const root = entries === 1 && Object.values(archive)[0];
  const decoder = new TextDecoder();
  const source = root && decoder.decode(root.subarray(0, 5)) === "#usda"
    ? decoder.decode(root).replace(/^\s*\)\s*\{\s*$/gm, ")\n{")
    : buffer;
  const manager = new THREE.LoadingManager();
  manager.setURLModifier((url) => {
    if (!url.startsWith("blob:")) throw new Error("External texture");
    return url;
  });
  return new Promise((resolve, reject) => new USDLoader(manager).parse(source, "", resolve, reject));
}

export function disposeModel(model) {
  const resources = new Set();
  model?.traverse(({ geometry, material }) => {
    if (geometry) resources.add(geometry);
    for (const surface of [material].flat()) {
      if (!surface) continue;
      resources.add(surface);
      for (const value of Object.values(surface)) if (value?.isTexture) resources.add(value);
    }
  });
  resources.forEach((resource) => resource.dispose());
}

export function createViewer(canvas, onPick) {
  const renderer = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
  renderer.toneMapping = THREE.NeutralToneMapping;
  const scene = new THREE.Scene();
  const studio = new RoomEnvironment();
  const generator = new THREE.PMREMGenerator(renderer);
  const environment = generator.fromScene(studio);
  scene.environment = environment.texture;
  generator.dispose();
  studio.dispose();
  const camera = new THREE.PerspectiveCamera(36);
  const controls = new OrbitControls(camera, canvas);
  const ray = new THREE.Raycaster();
  const highlight = new THREE.BoxHelper(undefined, 0xff591f);
  highlight.material.depthTest = false;
  highlight.material.transparent = true;
  highlight.material.opacity = 0.75;
  highlight.visible = false;
  scene.add(highlight);
  let model;
  let parts = [];
  const bounds = new THREE.Box3();
  const center = new THREE.Vector3();
  const render = () => renderer.render(scene, camera);
  controls.addEventListener("change", render);

  function fit() {
    if (!model) return;
    // Project the eight corners into the initial camera orientation. Reserve
    // space for the toolbar and hint even on narrow screens and tall models.
    const radius = bounds.getBoundingSphere(new THREE.Sphere()).radius;
    const direction = new THREE.Vector3(0.5, 1.05, 1.15).normalize();
    const right = new THREE.Vector3().crossVectors(camera.up, direction).normalize();
    const up = new THREE.Vector3().crossVectors(direction, right);
    const tan = Math.tan(THREE.MathUtils.degToRad(camera.fov / 2));
    const width = tan * camera.aspect * 0.91;
    const height = tan * (1 - 128 / canvas.clientHeight);
    let distance = radius;
    for (const { x } of [bounds.min, bounds.max]) {
      for (const { y } of [bounds.min, bounds.max]) {
        for (const { z } of [bounds.min, bounds.max]) {
          const p = new THREE.Vector3(x, y, z).sub(center);
          const extent = Math.max(Math.abs(p.dot(right)) / width, Math.abs(p.dot(up)) / height);
          distance = Math.max(distance, p.dot(direction) + extent);
        }
      }
    }
    camera.near = radius / 100;
    camera.far = distance * 30;
    camera.position.copy(direction).multiplyScalar(distance).add(center);
    camera.updateProjectionMatrix();
    controls.minDistance = radius * 0.15;
    controls.maxDistance = distance * 6;
    controls.target.copy(center);
    controls.update();
    render();
  }

  function resize() {
    const { clientWidth: w, clientHeight: h } = canvas;
    if (!w || !h) return;
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    fit();
  }
  const observer = new ResizeObserver(resize);
  observer.observe(canvas);

  let start;
  const down = (e) => { start = e.isPrimary && e.button === 0 ? e : null; };
  function pick(e) {
    if (!model || !start || start.pointerId !== e.pointerId ||
        Math.hypot(e.clientX - start.clientX, e.clientY - start.clientY) > 5) return;
    const rect = canvas.getBoundingClientRect();
    const x = (e.clientX - rect.left) / rect.width;
    const y = (e.clientY - rect.top) / rect.height;
    ray.setFromCamera(new THREE.Vector2(x * 2 - 1, 1 - y * 2), camera);
    // Pick components through the clear case. A tap on an empty region of
    // the lid still selects it, as does its entry in the part selector.
    const hits = ray.intersectObject(model);
    const hit = hits.find(({ object, face }) => {
      const m = Array.isArray(object.material) ? object.material[face?.materialIndex] : object.material;
      return m && (!m.transparent || m.opacity >= 0.5);
    }) ?? hits[0];
    onPick(parts.findIndex(({ mesh }) => mesh === hit?.object));
  }
  canvas.addEventListener("pointerdown", down);
  canvas.addEventListener("pointerup", pick);

  return {
    show(next) {
      const nextBounds = new THREE.Box3().setFromObject(next);
      const sphere = nextBounds.getBoundingSphere(new THREE.Sphere());
      if (!(sphere.radius > 0 && Number.isFinite(sphere.radius))) throw new Error("Empty model");
      const meshes = [];
      next.traverseVisible((mesh) => {
        if (!mesh.isMesh || !mesh.geometry.attributes.position?.count) return;
        const materials = [mesh.material].flat().map((m) => m.clone());
        mesh.material = Array.isArray(mesh.material) ? materials : materials[0];
        const colors = materials.map((m) => m.color);
        const name = mesh.userData.label ?? [mesh.parent?.name, mesh.name].filter(Boolean).join(" / ").replaceAll("_", " ");
        meshes.push({ mesh, name, colors, initial: colors.map((color) => color.clone()) });
      });
      if (!meshes.length) throw new Error("No visible meshes");
      if (model) scene.remove(model);
      disposeModel(model);
      model = next;
      parts = meshes;
      center.copy(sphere.center);
      bounds.copy(nextBounds);
      scene.add(model);
      highlight.object = undefined;
      highlight.visible = false;
      resize();
      return parts.map(({ name }, index) => name || `#${index + 1}`);
    },
    select(index) {
      const part = parts[index];
      highlight.visible = Boolean(part);
      if (part) highlight.setFromObject(part.mesh);
      render();
      return part ? "#" + part.colors[0].getHexString() : "";
    },
    recolor(index, hex) {
      const { colors, initial } = parts[index];
      colors.forEach((color, i) => color.set(hex || initial[i]));
      render();
      return "#" + colors[0].getHexString();
    },
    /** The mesh behind a picked part index, for callers that group meshes themselves. */
    mesh: (index) => parts[index]?.mesh,
    /** Outline any object in the scene, or clear the outline. */
    outline(object) {
      highlight.visible = Boolean(object);
      if (object) highlight.setFromObject(object);
      render();
    },
    render,
    fit,
    dispose() {
      observer.disconnect();
      canvas.removeEventListener("pointerdown", down);
      canvas.removeEventListener("pointerup", pick);
      controls.dispose();
      highlight.dispose();
      disposeModel(model);
      environment.dispose();
      renderer.dispose();
    },
  };
}

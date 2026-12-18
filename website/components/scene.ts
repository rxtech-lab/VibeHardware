import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";
import { USDLoader } from "three/addons/loaders/USDLoader.js";
import { unzipSync } from "fflate";

// Shared by the USDZ importer and the submitted-design viewer.
export function parseModel(buffer: ArrayBuffer) {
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
  return new Promise<THREE.Group>((resolve, reject) => new USDLoader(manager).parse(source, "", resolve, reject));
}

export function disposeModel(model?: THREE.Object3D) {
  const resources = new Set<{ dispose(): void }>();
  model?.traverse(object => {
    if (!(object instanceof THREE.Mesh)) return;
    const { geometry, material } = object;
    if (geometry) resources.add(geometry);
    for (const surface of [material].flat()) {
      if (!surface) continue;
      resources.add(surface);
      for (const value of Object.values(surface)) if (value instanceof THREE.Texture) resources.add(value);
    }
  });
  resources.forEach((resource) => resource.dispose());
}

export function createViewer(canvas: HTMLCanvasElement, onPick: (index: number) => void, product = false) {
  const renderer = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
  renderer.toneMapping = THREE.NeutralToneMapping;
  const scene = new THREE.Scene();
  const studio = new RoomEnvironment();
  const generator = new THREE.PMREMGenerator(renderer);
  const environment = generator.fromScene(studio);
  scene.environment = environment.texture;
  if (product) scene.environmentIntensity = 0.76;
  generator.dispose();
  studio.dispose();
  const camera = new THREE.PerspectiveCamera(36);
  const controls = new OrbitControls(camera, canvas);
  const ray = new THREE.Raycaster();
  const highlight = new THREE.BoxHelper(new THREE.Object3D(), 0xff591f);
  highlight.material.depthTest = false;
  highlight.material.transparent = true;
  highlight.material.opacity = 0.75;
  highlight.visible = false;
  scene.add(highlight);
  let model: THREE.Object3D | undefined;
  type Part = { mesh: THREE.Mesh; name: string; colors: THREE.Color[]; initial: THREE.Color[] };
  let parts: Part[] = [];
  const bounds = new THREE.Box3();
  const center = new THREE.Vector3();
  const render = () => renderer.render(scene, camera);
  controls.addEventListener("change", render);

  let separation = 0;
  let manualAngle = false;
  controls.addEventListener("start", () => { manualAngle = true; });

  function fit(amount?: number) {
    if (amount === undefined) manualAngle = false;
    else separation = amount;
    if (!model || !canvas.clientHeight) return;
    bounds.setFromObject(model).getCenter(center);
    // Fit each product part independently. The tall keys occupy only a small
    // area of the faceplate, especially when the assembly is exploded.
    const radius = bounds.getBoundingSphere(new THREE.Sphere()).radius;
    // Look down at the legends when closed, then lower the viewing angle
    // to reveal the layers unless the user has already orbited the camera.
    const direction = new THREE.Vector3(0.5, 1.05, 1.15);
    if (product) direction.set(0.26, 2.25, 1).lerp(new THREE.Vector3(0.5, 0.55, 1.15), separation);
    if (manualAngle) direction.copy(camera.position).sub(controls.target);
    direction.normalize();
    const right = new THREE.Vector3().crossVectors(camera.up, direction).normalize();
    const up = new THREE.Vector3().crossVectors(direction, right);
    const tan = Math.tan(THREE.MathUtils.degToRad(camera.fov / 2));
    const width = tan * camera.aspect * 0.91;
    const height = tan * (1 - 128 / canvas.clientHeight);
    let distance = radius;
    const boxes = product ? model.children.map(part => new THREE.Box3().setFromObject(part)) : [bounds];
    const p = new THREE.Vector3();
    for (const box of boxes) {
      if (box.isEmpty()) continue;
      for (const { x } of [box.min, box.max]) {
        for (const { y } of [box.min, box.max]) {
          for (const { z } of [box.min, box.max]) {
            p.set(x, y, z).sub(center);
            const extent = Math.max(Math.abs(p.dot(right)) / width, Math.abs(p.dot(up)) / height);
            distance = Math.max(distance, p.dot(direction) + extent);
          }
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

  let start: PointerEvent | null;
  const down = (e: PointerEvent) => { start = e.isPrimary && e.button === 0 ? e : null; };
  function pick(e: PointerEvent) {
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
      if (!(object instanceof THREE.Mesh)) return false;
      const m = Array.isArray(object.material) ? object.material[face?.materialIndex ?? 0] : object.material;
      return m && (!m.transparent || m.opacity >= 0.5);
    }) ?? hits[0];
    onPick(parts.findIndex(({ mesh }) => mesh === hit?.object));
  }
  canvas.addEventListener("pointerdown", down);
  canvas.addEventListener("pointerup", pick);

  return {
    show(next: THREE.Object3D) {
      const nextBounds = new THREE.Box3().setFromObject(next);
      const sphere = nextBounds.getBoundingSphere(new THREE.Sphere());
      if (!(sphere.radius > 0 && Number.isFinite(sphere.radius))) throw new Error("Empty model");
      const meshes: Part[] = [];
      next.traverseVisible((mesh) => {
        if (!(mesh instanceof THREE.Mesh) || !mesh.geometry.attributes.position?.count) return;
        const materials: THREE.Material[] = [mesh.material].flat().map((m: THREE.Material) => m.clone());
        mesh.material = Array.isArray(mesh.material) ? materials : materials[0];
        const colors = materials.map(m => "color" in m && m.color instanceof THREE.Color ? m.color : new THREE.Color());
        const name = mesh.userData.label ?? [mesh.parent?.name, mesh.name].filter(Boolean).join(" / ").replaceAll("_", " ");
        meshes.push({ mesh, name, colors, initial: colors.map((color) => color.clone()) });
      });
      if (!meshes.length) throw new Error("No visible meshes");
      if (model) scene.remove(model);
      disposeModel(model);
      model = next;
      parts = meshes;
      scene.add(model);
      highlight.object = next;
      highlight.visible = false;
      resize();
      return parts.map(({ name }, index) => name || `#${index + 1}`);
    },
    select(index: number) {
      const part = parts[index];
      highlight.visible = Boolean(part);
      if (part) highlight.setFromObject(part.mesh);
      render();
      return part ? "#" + part.colors[0].getHexString() : "";
    },
    recolor(index: number, hex?: string) {
      const { colors, initial } = parts[index];
      colors.forEach((color, i) => color.set(hex || initial[i]));
      render();
      return "#" + colors[0].getHexString();
    },
    /** The mesh behind a picked part index, for callers that group meshes themselves. */
    mesh: (index: number) => parts[index]?.mesh,
    /** Outline any object in the scene, or clear the outline. */
    outline(object?: THREE.Object3D | null) {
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

"use client";

import { useEffect, useRef, useState } from "react";
import * as THREE from "three";
import { OrbitControls } from "three/addons/controls/OrbitControls.js";
import { RoomEnvironment } from "three/addons/environments/RoomEnvironment.js";
import { USDLoader } from "three/addons/loaders/USDLoader.js";
import { unzipSync } from "three/addons/libs/fflate.module.js";
import styles from "./ModelViewer.module.css";

const copy = {
  en: {
    drop: "Drop a USDZ model here", browse: "Choose file", replace: "Replace model",
    local: "Your file stays on this device.", busy: "Opening model…",
    error: "Couldn’t open this model. Choose a USDZ file with 3D geometry.",
    unavailable: "This preview requires WebGL 2. Try another browser or device.",
    fit: "Fit view", part: "Select a part", color: "Color", reset: "Reset color",
    hint: "Drag to rotate · Pinch or scroll to zoom · Tap a part to edit", close: "Dismiss",
  },
  "zh-CN": {
    drop: "将 USDZ 模型拖到这里", browse: "选择文件", replace: "更换模型",
    local: "文件仅在本机打开。", busy: "正在打开模型…",
    error: "无法打开模型。请选择含有三维几何体的 USDZ 文件。",
    unavailable: "预览需要 WebGL 2 支持。请换用其他浏览器或设备。",
    fit: "适应窗口", part: "选择部件", color: "颜色", reset: "重置颜色",
    hint: "拖动旋转 · 双指捏合或滚动缩放 · 点按部件以编辑", close: "关闭",
  },
  "zh-TW": {
    drop: "將 USDZ 模型拖到這裡", browse: "選取檔案", replace: "更換模型",
    local: "檔案只會在此裝置上開啟。", busy: "正在開啟模型…",
    error: "無法開啟模型。請選取含有立體幾何的 USDZ 檔案。",
    unavailable: "預覽需要 WebGL 2 支援。請改用其他瀏覽器或裝置。",
    fit: "符合視窗", part: "選取零件", color: "顏色", reset: "重設顏色",
    hint: "拖移旋轉 · 雙指或捲動縮放 · 點選零件以編輯", close: "關閉",
  },
  ja: {
    drop: "USDZ モデルをここにドロップ", browse: "ファイルを選択", replace: "モデルを変更",
    local: "ファイルはこの端末でのみ開きます。", busy: "モデルを開いています…",
    error: "モデルを開けませんでした。3D 形状を含む USDZ ファイルを選択してください。",
    unavailable: "プレビューには WebGL 2 が必要です。別のブラウザや端末をお試しください。",
    fit: "全体表示", part: "パーツを選択", color: "色", reset: "色をリセット",
    hint: "ドラッグで回転 · ピンチやスクロールで拡大縮小 · タップで編集", close: "閉じる",
  },
};

function parseModel(buffer) {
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

function disposeModel(model) {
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

function createViewer(canvas, onPick) {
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
        const name = [mesh.parent?.name, mesh.name].filter(Boolean).join(" / ").replaceAll("_", " ");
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

export default function ModelViewer({ locale }) {
  const t = copy[locale] ?? copy.en;
  const fileInput = useRef(null);
  const canvas = useRef(null);
  const viewer = useRef(null);
  const [fileName, setFileName] = useState("");
  const [parts, setParts] = useState([]);
  const [index, setIndex] = useState(-1);
  const [color, setColor] = useState("");
  const [status, setStatus] = useState("");
  const [dragging, setDragging] = useState(false);
  const blocked = Boolean(status || dragging);

  useEffect(() => () => {
    viewer.current?.dispose();
    viewer.current = null;
  }, []);

  function select(i) {
    setIndex(i);
    setColor(viewer.current.select(i));
  }

  async function open(file) {
    if (!file || status === "busy") return;
    if (!/\.usdz$/i.test(file.name)) return setStatus("error");
    setStatus("busy");
    let model;
    try {
      model = await parseModel(await file.arrayBuffer());
      if (!canvas.current) return disposeModel(model);
      if (!canvas.current.getContext("webgl2", { alpha: true, antialias: true })) {
        disposeModel(model);
        return setStatus("unavailable");
      }
      viewer.current ??= createViewer(canvas.current, select);
      setParts(viewer.current.show(model));
      setFileName(file.name);
      setIndex(-1);
      setColor("");
      setStatus("");
    } catch {
      disposeModel(model);
      setStatus("error");
    }
  }

  return (
    <div className={styles.viewer}
      onDragOver={(e) => { e.preventDefault(); setDragging(true); }}
      onDragLeave={(e) => { if (!e.currentTarget.contains(e.relatedTarget)) setDragging(false); }}
      onDrop={(e) => { e.preventDefault(); setDragging(false); open(e.dataTransfer.files[0]); }}>
      <input ref={fileInput} type="file" hidden accept=".usdz,model/vnd.usdz+zip"
        onChange={(e) => { open(e.target.files[0]); e.target.value = ""; }} />
      <div className={styles.stage} inert={blocked}>
        <canvas ref={canvas} className={styles.canvas} aria-label={fileName || t.drop} />
        {!fileName ? (
          <div className={styles.drop}>
            <svg width="54" height="54" viewBox="0 0 48 48" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinejoin="round">
              <path d="M24 3 43 13.5V35L24 45 5 35V13.5Z" />
              <path d="m5 13.5 19 10 19-10M24 23.5V45" />
              <path d="m14.5 8 19 10.5V26l-5 2.8v-7.7L9.5 10.5Z" fill="#ff591f" stroke="#ff591f" />
            </svg>
            <strong>{t.drop}</strong>
            <span>{t.local}</span>
            <button type="button" onClick={() => fileInput.current.click()}>{t.browse}</button>
          </div>
        ) : (
          <>
            <div className={styles.toolbar}>
              <span title={fileName}>{fileName}</span>
              <button type="button" onClick={() => fileInput.current.click()}>{t.replace}</button>
              <button type="button" onClick={() => viewer.current.fit()}>{t.fit}</button>
            </div>
            <p className={styles.hint}>{t.hint}</p>
          </>
        )}
      </div>
      {fileName && (
        <div className={styles.controls} inert={blocked}>
          <select aria-label={t.part} value={index} onChange={(e) => select(Number(e.target.value))}>
            <option value={-1}>{t.part}</option>
            {parts.map((name, i) => <option key={i} value={i}>{name}</option>)}
          </select>
          <label>
            <input type="color" disabled={!color} value={color || "#e5e5e5"}
              onChange={(e) => setColor(viewer.current.recolor(index, e.target.value))} />
            {t.color}
          </label>
          <button type="button" disabled={!color} onClick={() => setColor(viewer.current.recolor(index))}>
            {t.reset}
          </button>
        </div>
      )}
      {blocked && (
        <div className={styles.overlay} role="status">
          {dragging ? t.drop : t[status]}
          {!dragging && status !== "busy" && (
            <button type="button" onClick={() => setStatus("")}>{t.close}</button>
          )}
        </div>
      )}
    </div>
  );
}

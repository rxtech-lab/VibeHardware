"use client";
import type { Locale } from "../app/locales";

import { useEffect, useRef, useState } from "react";
import { createViewer, disposeModel, parseModel } from "./scene";
import { trackEvent } from "./Analytics";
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

export default function ModelViewer({ locale }: { locale: Locale }) {
  const t = copy[locale] ?? copy.en;
  const fileInput = useRef<HTMLInputElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const viewer = useRef<ReturnType<typeof createViewer>>(null);
  const [fileName, setFileName] = useState("");
  const [parts, setParts] = useState<string[]>([]);
  const [index, setIndex] = useState(-1);
  const [color, setColor] = useState("");
  const [status, setStatus] = useState<"" | "busy" | "error" | "unavailable">("");
  const [dragging, setDragging] = useState(false);
  const blocked = Boolean(status || dragging);

  useEffect(() => () => {
    viewer.current?.dispose();
    viewer.current = null;
  }, []);

  function select(i: number) {
    setIndex(i);
    setColor(viewer.current!.select(i));
  }

  async function open(file?: File) {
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
      trackEvent("model_import");
    } catch {
      disposeModel(model);
      setStatus("error");
    }
  }

  return (
    <div className={styles.viewer}
      onDragOver={(e) => { e.preventDefault(); setDragging(true); }}
      onDragLeave={(e) => { if (!(e.relatedTarget instanceof Node && e.currentTarget.contains(e.relatedTarget))) setDragging(false); }}
      onDrop={(e) => { e.preventDefault(); setDragging(false); open(e.dataTransfer.files[0]); }}>
      <input ref={fileInput} type="file" hidden accept=".usdz,model/vnd.usdz+zip"
        onChange={(e) => { open(e.target.files?.[0]); e.target.value = ""; }} />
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
            <button type="button" onClick={() => fileInput.current?.click()}>{t.browse}</button>
          </div>
        ) : (
          <>
            <div className={styles.toolbar}>
              <span title={fileName}>{fileName}</span>
              <button type="button" onClick={() => fileInput.current?.click()}>{t.replace}</button>
              <button type="button" onClick={() => viewer.current?.fit()}>{t.fit}</button>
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
              onChange={(e) => setColor(viewer.current!.recolor(index, e.target.value))} />
            {t.color}
          </label>
          <button type="button" disabled={!color} onClick={() => setColor(viewer.current!.recolor(index))}>
            {t.reset}
          </button>
        </div>
      )}
      {blocked && (
        <div className={styles.overlay} role="status">
          {dragging ? t.drop : status && t[status]}
          {!dragging && status !== "busy" && (
            <button type="button" onClick={() => setStatus("")}>{t.close}</button>
          )}
        </div>
      )}
    </div>
  );
}

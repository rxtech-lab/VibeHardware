"use client";
import type { Layer, PadProps, Screen } from "./parts";

import { Check, ChevronDown, Pipette, RotateCcw } from "lucide-react";
import { parts } from "./parts";
import styles from "./Inspector.module.css";

const labels = {
  en: {
    layer: "Layer", face: "Face", board: "PCB", tray: "Base", part: "Part",
    technology: "Display type", content: "Content", wave: "Waveform", clock: "Clock",
    meter: "Level meter", matrix: "Dot matrix", color: "Color", custom: "Custom color",
    original: "Original color", reset: "Reset all",
  },
  "zh-CN": {
    layer: "图层", face: "面板", board: "电路板", tray: "底壳", part: "部件",
    technology: "显示屏类型", content: "显示内容", wave: "波形", clock: "时钟",
    meter: "电平表", matrix: "点阵", color: "颜色", custom: "自定义颜色",
    original: "原始颜色", reset: "全部重置",
  },
  "zh-TW": {
    layer: "圖層", face: "面板", board: "電路板", tray: "底殼", part: "零件",
    technology: "螢幕類型", content: "顯示內容", wave: "波形", clock: "時鐘",
    meter: "電平表", matrix: "點陣", color: "顏色", custom: "自訂顏色",
    original: "原始顏色", reset: "全部重設",
  },
  ja: {
    layer: "レイヤー", face: "パネル", board: "基板", tray: "底面", part: "パーツ",
    technology: "ディスプレイ", content: "表示内容", wave: "波形", clock: "時計",
    meter: "レベルメーター", matrix: "ドットマトリクス", color: "色", custom: "色を選択",
    original: "元の色", reset: "すべてリセット",
  },
};

const layers = { face: 2, board: 17, tray: 12 };
const displays: Record<Screen["technology"], Pick<Screen, "type" | "color"> & { name: string }> = {
  oled: { name: "OLED", type: "wave", color: "#85ffca" },
  lcd: { name: "LCD", type: "meter", color: "#173a30" },
  ink: { name: "E Ink", type: "clock", color: "#222426" },
  led: { name: "LED", type: "matrix", color: "#ff652d" },
};
const palette = ["#f6f5ee", "#303238", "#ff591f", "#ffc33b", "#37d797", "#437aff", "#ae76ed"];

function Segments<T extends string>({ label, choices, value, onChange }: {
  label: string; choices: [T, string][]; value: T; onChange: (key: T) => void;
}) {
  return (
    <div role="group" aria-label={label} className={styles.segments}>
      {choices.map(([key, name]) => (
        <button key={key} type="button" aria-pressed={value === key}
          onClick={() => { if (key !== value) onChange(key); }}>{name}</button>
      ))}
    </div>
  );
}

function Select({ label, value, onChange, children }: {
  label: string; value: string | number; onChange: (value: string) => void; children: React.ReactNode;
}) {
  return (
    <label className={styles.field}>
      {label}
      <span className={styles.select}>
        <select value={value} onChange={e => onChange(e.target.value)}>{children}</select>
        <ChevronDown aria-hidden size={16} />
      </span>
    </label>
  );
}

export default function Inspector({ locale, selected, onSelect, colors, onColor, screen, onScreen, onReset }: PadProps & {
  selected: number; onColor: (id: number, color?: string) => void; onScreen: (screen: Screen) => void; onReset: () => void;
}) {
  const t = labels[locale] ?? labels.en;
  const part = parts.find(p => p.id === selected)!;
  const isScreen = selected === 2;
  const original = isScreen ? displays[screen.technology].color : part.color;
  const color = isScreen ? screen.color : colors[selected] ?? original;

  function changeColor(hex: string) {
    if (isScreen) onScreen({ ...screen, color: hex });
    else onColor(selected, hex === original ? undefined : hex);
  }

  return (
    <div className={styles.inspector}>
      <div className={styles.field}>
        <div className={styles.row}>
          {t.layer}
          <button type="button" className={styles.reset} onClick={onReset}>
            <RotateCcw size={13} aria-hidden /> {t.reset}
          </button>
        </div>
        <Segments label={t.layer} choices={(Object.keys(layers) as Layer[]).map(key => [key, t[key]])}
          value={part.layer} onChange={key => onSelect(layers[key])} />
      </div>

      <Select label={t.part} value={selected} onChange={id => onSelect(Number(id))}>
        {(Object.keys(layers) as Layer[]).map(layer => (
          <optgroup key={layer} label={t[layer]}>
            {parts.filter(p => p.layer === layer).map(p => (
              <option key={p.id} value={p.id}>{p.name[locale] ?? p.name.en}</option>
            ))}
          </optgroup>
        ))}
      </Select>

      {isScreen && (
        <>
          <div className={styles.field}>
            {t.technology}
            <Segments label={t.technology} choices={(Object.keys(displays) as Screen["technology"][]).map(key => [key, displays[key].name])}
              value={screen.technology} onChange={technology => {
                const { type, color } = displays[technology];
                onScreen({ technology, type, color });
              }} />
          </div>
          <Select label={t.content} value={screen.type} onChange={type => onScreen({ ...screen, type: type as Screen["type"] })}>
            {(["wave", "clock", "meter", "matrix"] as const).map(key => <option key={key} value={key}>{t[key]}</option>)}
          </Select>
        </>
      )}

      <div className={styles.field} role="group" aria-label={t.color}>
        <div className={styles.row}>
          {t.color}
          <button type="button" className={styles.reset} disabled={original === color}
            onClick={() => changeColor(original)}>{t.original}</button>
        </div>
        <div className={styles.swatches}>
          {palette.map(hex => (
            <button key={hex} type="button" aria-label={hex} title={hex}
              aria-pressed={hex === color} onClick={() => changeColor(hex)}>
              <span style={{ background: hex }}>
                {hex === color && <Check aria-hidden size={14} strokeWidth={3} />}
              </span>
            </button>
          ))}
        </div>
        <label className={styles.picker}>
          <input type="color" aria-label={t.custom} value={color} onChange={e => changeColor(e.target.value)} />
          <span style={{ background: color }} />
          {color.toUpperCase()}
          <Pipette aria-hidden size={15} />
        </label>
      </div>
    </div>
  );
}

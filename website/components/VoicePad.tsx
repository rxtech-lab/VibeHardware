"use client";
import type { Layer, Colors, Screen, PadProps } from "./parts";

import { useEffect, useRef } from "react";
import { translations } from "../app/locales";
import Display from "./Display";
import { parts } from "./parts";
import styles from "./VoicePad.module.css";

// Front to back, so a click beside the faceplate can reach the lower case.
const layers: Layer[][] = [["face", "tray"], ["face"], ["board"], ["tray"]];
const backgrounds: Partial<Record<Screen["technology"], string>> = { lcd: "#bcd09c", ink: "#e9e8df" };
const maps = new Map<Layer, Promise<ImageData | null>>();

// Both the preview and the editor use the same lossless part maps. Red
// masks the material, green includes the markings and the larger hit area.
async function readMap(layer: Layer) {
  const image = new Image();
  image.src = `/pad/${layer}-parts.webp`;
  await image.decode();
  const canvas = document.createElement("canvas");
  canvas.width = image.naturalWidth;
  canvas.height = image.naturalHeight;
  const context = canvas.getContext("2d")!;
  context.drawImage(image, 0, 0);
  return context.getImageData(0, 0, canvas.width, canvas.height);
}

function partMap(layer: Layer) {
  if (!maps.has(layer)) maps.set(layer, readMap(layer).catch(() => {
    maps.delete(layer);
    return null;
  }));
  return maps.get(layer)!;
}

function rgb(hex: string) {
  return [1, 3, 5].map(start => parseInt(hex.slice(start, start + 2), 16));
}

function Artwork({ layer, colors, active, background }: { layer: Layer; colors: Colors; active: boolean; background?: string | false }) {
  const image = useRef<HTMLImageElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const changed = Boolean(background) || parts.some(part => part.layer === layer && colors[part.id]);

  useEffect(() => {
    if (!active || !changed) return;
    const source = image.current!;
    let cancelled = false;
    partMap(layer).then(async map => {
      if (!map || cancelled) return;
      try { await source.decode(); } catch { return; }
      if (cancelled) return;
      const palette: number[][] = [];
      for (const part of parts) {
        if (part.layer !== layer) continue;
        const tint = part.id === 2 ? background : colors[part.id];
        if (tint) palette[part.id] = [...rgb(tint), Math.max(...rgb(part.color))];
      }
      const { width, height } = map;
      const target = canvas.current;
      if (!target) return;
      target.width = width;
      target.height = height;
      const context = target.getContext("2d", { willReadFrequently: true })!;
      context.drawImage(source, 0, 0);
      const frame = context.getImageData(0, 0, width, height);
      const pixels = frame.data;
      // Retain the rendered shadows and highlights while replacing the base color.
      for (let i = 0; i < pixels.length; i += 4) {
        const color = palette[map.data[i]];
        if (!color) continue;
        const peak = Math.max(pixels[i], pixels[i + 1], pixels[i + 2]);
        const light = Math.min(1, peak / color[3]);
        const highlight = Math.max(0, peak - color[3]);
        for (let c = 0; c < 3; ++c) pixels[i + c] = color[c] * light + highlight;
      }
      context.putImageData(frame, 0, 0);
    });
    return () => { cancelled = true; };
  }, [active, changed, colors, layer, background]);

  return (
    <>
      <img ref={image} src={`/pad/${layer}.webp`} draggable={false} alt="" />
      {changed && <canvas ref={canvas} aria-hidden />}
    </>
  );
}

export default function VoicePad({ step, colors, screen, onSelect, active = true, locale = "en", scrollDriven }: PadProps & {
  step: number; active?: boolean; scrollDriven?: boolean;
}) {
  const planes = useRef<Partial<Record<Layer, HTMLSpanElement | null>>>({});
  const visible = layers[step];
  const background = backgrounds[screen.technology];

  async function pick({ detail, clientX, clientY }: React.MouseEvent) {
    const fallback = [2, 2, 17, 12][step];
    if (!detail) return onSelect(fallback);
    for (const layer of visible) {
      const rect = planes.current[layer]?.getBoundingClientRect();
      if (!rect) return;
      const map = await partMap(layer);
      if (!map) return onSelect(fallback);
      const x = Math.floor((clientX - rect.left) / rect.width * map.width);
      const y = Math.floor((clientY - rect.top) / rect.height * map.height);
      if (x < 0 || x >= map.width || y < 0 || y >= map.height) continue;
      const id = map.data[(y * map.width + x) * 4 + 1];
      if (id) return onSelect(id);
    }
  }

  return (
    <button type="button" className={styles.pad} data-step={step} data-scroll={scrollDriven}
      aria-label={translations[locale].choose} onClick={pick}>
      {(["tray", "board", "face"] as const).map(layer => (
        <span key={layer} className={styles.layer} data-layer={layer}
          ref={el => { planes.current[layer] = el; }} data-visible={visible.includes(layer)}>
          <Artwork layer={layer} colors={colors} background={layer === "face" && background}
            active={active && visible.includes(layer)} />
          {layer === "face" && (
            <span className={styles.glass}>
              <Display type={screen.type} color={screen.color}
                active={active && visible.includes("face")} glow={!background} />
            </span>
          )}
        </span>
      ))}
    </button>
  );
}

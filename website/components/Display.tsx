"use client";
import type { Layer, Project, Renderer } from "@motionswift/wasm";

import { useEffect, useRef, useState } from "react";

const width = 424;
const height = 152;
const fps = 30;
const project: Project = {
  version: 1, id: "voice-pad", name: "Voice Pad", width, height, fps,
  revision: 0, playhead: 0, assets: [],
  scenes: [{
    id: "display", name: "Display", composition: "Blank", duration: 1,
    background: "#080b0d", layers: [],
  }],
};

const waveform = [4, 7, 4, 9, 16, 10, 17, 29, 14, 7, 12, 21, 42, 54, 37,
  18, 9, 14, 26, 35, 23, 16, 8, 6, 14, 26, 13, 8, 11, 5, 4];
const digits = ["abcdef", "bc", "abged", "abgcd", "fgbc", "afgcd", "afgcde", "abc", "abcdefg", "abcdfg"];
const segments: Record<string, number[]> = {
  a: [4, 0, 22, 5], b: [26, 4, 5, 23], c: [26, 30, 5, 23], d: [4, 52, 22, 5],
  e: [-1, 30, 5, 23], f: [-1, 4, 5, 23], g: [4, 26, 22, 5],
};

// Draw at twice the design resolution and let the faceplate project this
// transparent surface onto the glass. Only the lit segments cast a glow.
function displayLayers(type: string, color: string, t: number) {
  const layers: (Layer & { color: string; width: number; height: number; radius: number })[] = [];
  function light(x: number, y: number, w: number, h: number, r = 1) {
    layers.push({
      id: String(layers.length), name: "Segment", kind: "shape", color,
      x: x * 2, y: y * 2, width: w * 2, height: h * 2, radius: r * 2,
      from: 0, duration: 1, expressions: {},
    });
  }
  if (type === "clock") {
    const now = new Date();
    const time = [now.getHours(), now.getMinutes()].map(n => String(n).padStart(2, "0")).join("");
    [20, 58, 124, 162].forEach((left, i) => {
      for (const key of digits[Number(time[i])]) {
        const [x, y, w, h] = segments[key];
        light(left + x, 9.5 + y, w, h, 2);
      }
    });
    light(102, 23, 8, 8, 4);
    light(102, 45, 8, 8, 4);
  } else if (type === "matrix") {
    for (let i = 0; i < 23; i++) {
      const y = 3 + 2.3 * Math.sin(i * 0.5 - t * 4) + 0.7 * Math.cos(i * 0.9 + t * 3);
      for (let j = 0; j < 7; j++) {
        const r = 1 + 2.4 * Math.max(0, 1 - Math.abs(j - y) / 1.6);
        light(18 + i * 8 - r, 14 + j * 8 - r, r * 2, r * 2, r);
      }
    }
  } else if (type === "meter") {
    for (let i = 0; i < 16; i++) {
      const level = 5 + 2.6 * Math.sin(t * 4 + i * 0.81) + 1.8 * Math.cos(t * 7 - i * 1.3);
      for (let j = 0; j < level; j++) light(11 + i * 12, 63 - j * 6, 9, 4);
    }
  } else {
    waveform.forEach((peak, i) => {
      const gain = 0.77 + 0.24 * Math.sin(t * 5 - i * 0.7) + 0.19 * Math.sin(t * 9 + i * 1.5);
      const h = Math.max(4, peak * gain);
      light(104.2 + 6.2 * (i - 15), 38 - h / 2, 3.6, h, 1.8);
    });
  }
  return layers;
}

// Show the same design while WASM loads or if the browser blocks it.
function paintFallback(canvas: HTMLCanvasElement, layers: ReturnType<typeof displayLayers>) {
  const ctx = canvas.getContext("2d")!;
  ctx.clearRect(0, 0, width, height);
  for (const layer of layers) {
    ctx.fillStyle = layer.color;
    ctx.beginPath();
    ctx.roundRect(layer.x, layer.y, layer.width, layer.height, layer.radius);
    ctx.fill();
  }
  delete canvas.dataset.frame;
  canvas.dataset.fallback = "true";
}

export default function Display({ type = "wave", color = "#85ffca", active = true, glow = true }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const revision = useRef(0);
  const [renderer, setRenderer] = useState<Renderer | null>(null);

  useEffect(() => {
    const controller = new AbortController();
    const { signal } = controller;
    import("@motionswift/wasm").then(async ({ loadProject }) => {
      if (signal.aborted) return;
      const instance = await loadProject(project, { signal, transparentBackground: true });
      if (!signal.aborted) setRenderer(instance);
    }).catch(() => { /* The fallback stays active. */ });
    return () => controller.abort();
  }, []);

  useEffect(() => {
    const target = canvas.current!;
    const reduced = matchMedia("(prefers-reduced-motion: reduce)");
    let timer: ReturnType<typeof setTimeout>;
    let disposed = false;
    async function draw() {
      clearTimeout(timer);
      const layers = displayLayers(type, color, reduced.matches ? 0 : performance.now() / 1000);
      if (renderer) {
        const frame = ++revision.current;
        try {
          renderer.applyRevision({ ...project, revision: frame, scenes: [{ ...project.scenes[0], layers }] });
          if (!await renderer.renderFrame(target, 0) || disposed) return;
          delete target.dataset.fallback;
          target.dataset.frame = String(frame);
        } catch {
          if (!disposed) {
            renderer.release();
            setRenderer(null);
          }
          return;
        }
      } else {
        paintFallback(target, layers);
      }
      if (disposed || !active || document.hidden) return;
      if (type === "clock") timer = setTimeout(draw, 60000 - Date.now() % 60000);
      else if (!reduced.matches) timer = setTimeout(draw, 1000 / fps);
    }
    draw();
    reduced.addEventListener("change", draw);
    document.addEventListener("visibilitychange", draw);
    return () => {
      disposed = true;
      clearTimeout(timer);
      reduced.removeEventListener("change", draw);
      document.removeEventListener("visibilitychange", draw);
    };
  }, [renderer, type, color, active]);

  return (
    <canvas ref={canvas} aria-hidden="true" data-display={type} width={width} height={height}
      style={{ display: "block", width: "100%", height: "100%", pointerEvents: "none",
        filter: glow ? `drop-shadow(0 0 4px ${color}80)` : "none" }} />
  );
}

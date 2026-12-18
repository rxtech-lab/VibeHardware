import type { Locale } from "../app/locales";
import type { Project, Renderer } from "@motionswift/wasm";
import { paintTimer } from "./paintTimer";
import { duration, fps, timerScene } from "./timerScene";

const project: Project = {
  version: 1, id: "timer", name: "Focus timer", width: 960, height: 540, fps,
  revision: 0, playhead: 0, assets: [],
  scenes: [{
    id: "demo", name: "Walkthrough", composition: "Blank", duration,
    background: "#10191d", layers: [],
  }],
};

// Follow the audio clock even on slow devices. Keep one render in flight and
// resample after it finishes so a paused seek always lands on the latest frame.
export function renderFilm(audio: HTMLAudioElement, canvas: HTMLCanvasElement, signal: AbortSignal, locale: Locale) {
  const images: Record<string, HTMLImageElement> = {};
  let renderer: Renderer | null = null;
  let revision = 0;
  let presented = -1;
  let pending = 0;
  let drawing = false;

  const currentFrame = () => Math.min(duration - 1, Math.floor(audio.currentTime * fps));
  function schedule() {
    if (!pending && !drawing && !signal.aborted && !document.hidden) {
      pending = requestAnimationFrame(draw);
    }
  }

  async function draw() {
    pending = 0;
    if (signal.aborted || document.hidden) return;
    const frame = currentFrame();
    if (frame !== presented) {
      drawing = true;
      const scene = timerScene(frame / fps, locale);
      if (renderer) {
        try {
          renderer.applyRevision({
            ...project, revision: ++revision,
            scenes: [{ ...project.scenes[0], ...scene }],
          });
          if (!await renderer.renderFrame(canvas, frame)) {
            drawing = false;
            schedule();
            return;
          }
        } catch {
          if (signal.aborted) return;
          renderer.release();
          renderer = null;
        }
      }
      if (signal.aborted) return;
      if (!renderer) {
        for (const { src } of scene.layers) {
          if (!src || images[src]) continue;
          const image = images[src] = new Image();
          image.addEventListener("load", refresh, { once: true, signal });
          image.src = src;
        }
        paintTimer(canvas, scene, images);
      }
      canvas.dataset.renderer = renderer ? "wasm" : "canvas";
      canvas.dataset.frame = String(frame);
      presented = frame;
      drawing = false;
    }
    if (!audio.paused || presented !== currentFrame()) schedule();
  }

  function refresh() {
    presented = -1;
    schedule();
  }

  for (const event of ["play", "pause", "seeking", "seeked", "ended"]) {
    audio.addEventListener(event, schedule, { signal });
  }
  document.addEventListener("visibilitychange", schedule, { signal });
  signal.addEventListener("abort", () => cancelAnimationFrame(pending), { once: true });

  schedule();
  import("@motionswift/wasm").then(async ({ loadProject }) => {
    if (signal.aborted) return;
    renderer = await loadProject(project, { signal });
    refresh();
  }).catch(() => { /* Keep drawing the same layers on Canvas2D. */ });
}

import type { Layer } from "@motionswift/wasm";
import type { timerScene } from "./timerScene";

// The timer uses only horizontal gradients, projected polygons and rounded boxes.
function shape(ctx: CanvasRenderingContext2D, layer: Layer) {
  const { x, y, width = 0, height = 0, radius = 0, points, color, gradient, stroke } = layer;
  ctx.beginPath();
  if (points?.length) {
    ctx.moveTo(x + points[0][0], y + points[0][1]);
    for (let i = 1; i < points.length; i++) ctx.lineTo(x + points[i][0], y + points[i][1]);
    ctx.closePath();
  } else {
    if (!(width > 0 && height > 0)) return;
    ctx.roundRect(x, y, width, height, radius);
  }
  if (gradient) {
    const fill = ctx.createLinearGradient(x, y, x + width, y);
    gradient.colors.forEach((stop, i, colors) => Array.isArray(stop)
      ? fill.addColorStop(...stop) : fill.addColorStop(i / (colors.length - 1), stop));
    ctx.fillStyle = fill;
  } else if (color) {
    ctx.fillStyle = color;
  }
  if (color || gradient) ctx.fill();
  if (stroke) {
    ctx.strokeStyle = stroke;
    ctx.lineWidth = layer.strokeWidth ?? 2;
    ctx.stroke();
  }
}

// Use the same scene and draw order as MotionSwift when WASM is blocked.
export function paintTimer(canvas: HTMLCanvasElement, scene: ReturnType<typeof timerScene>, images: Record<string, HTMLImageElement>) {
  const ctx = canvas.getContext("2d")!;
  ctx.fillStyle = scene.background;
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  for (const layer of scene.layers) {
    const { x, y, width = 0, height = 0, radius = 0, opacity = 1 } = layer;
    if (opacity <= .001) continue;
    ctx.save();
    ctx.globalAlpha = Math.min(1, opacity);
    if (layer.kind === "shape") {
      shape(ctx, layer);
    } else if (layer.kind === "text") {
      if (layer.font) ctx.font = layer.font;
      if (layer.color) ctx.fillStyle = layer.color;
      ctx.textAlign = layer.align || "left";
      const baseline = y + ctx.measureText("Hg").fontBoundingBoxAscent;
      if (layer.maxWidth && layer.maxWidth > 0) ctx.fillText(layer.text ?? "", x, baseline, layer.maxWidth);
      else ctx.fillText(layer.text ?? "", x, baseline);
    } else if (layer.kind === "image" && layer.src) {
      const image = images[layer.src];
      if (image?.complete && image.naturalWidth) {
        if (radius > 0) {
          ctx.beginPath();
          ctx.roundRect(x, y, width, height, radius);
          ctx.clip();
        }
        ctx.drawImage(image, x, y, width, height);
      }
    }
    ctx.restore();
  }
}

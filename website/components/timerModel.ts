import type { TimerLayer } from "./timerScene";

type Point = [number, number];
type Fill = string | string[];
interface ModelOptions {
  x: number; y: number; size: number; angle: number; tilt: number;
  gap?: number; wide?: number; press?: number; sec?: number;
  inside?: boolean; cables?: boolean;
}

// Orthographic version of Demo/Source/main.swift. X runs along the faceplate,
// Y is height above the board, and positive Z points towards the vents.
const corners = Array.from({ length: 4 }, (_, corner) =>
  Array.from({ length: 9 }, (_, step) => {
    const theta = (corner + step / 8) * Math.PI / 2;
    return [Math.cos(theta), Math.sin(theta)];
  })
);
const digits = ["abcdef", "bc", "abged", "abgcd", "fgbc", "afgcd", "afgcde", "abc", "abcdefg", "abcdfg"];
const segments: Record<string, Point> = {
  a: [0, -.61], b: [.38, -.305], c: [.38, .305], d: [0, .61],
  e: [-.38, .305], f: [-.38, -.305], g: [0, 0],
};
const mint = "#83f7cc";
const metal = ["#879395", "#e9efed", "#a1b0af", "#687575"];

export function timerModel(add: (layer: TimerLayer) => void, {
  x, y, size, angle, tilt, gap = 0, wide = 0, press = 0, sec = 1500,
  inside = false, cables = true,
}: ModelOptions) {
  const scale = size / 10;
  const cos = Math.cos(angle), sin = Math.sin(angle);
  const rise = scale * Math.cos(tilt), depth = scale * Math.sin(tilt);
  const project = (u: number, h: number, v: number): Point => [
    scale * (u * cos + v * sin),
    depth * (v * cos - u * sin) - h * rise,
  ];

  function paint(points: Point[], fill: Fill, opacity = 1) {
    if (!Array.isArray(fill)) {
      add({ kind: "shape", x, y, points, color: fill, opacity });
      return;
    }
    // MotionSwift positions gradients in the bounding box of a layer.
    const left = Math.min(...points.map(p => p[0]));
    const width = Math.max(...points.map(p => p[0])) - left;
    add({
      kind: "shape", x: x + left, y, width, height: 0,
      points: points.map(([u, v]) => [u - left, v]), color: fill[0], opacity,
      gradient: { angle: 0, colors: fill },
    });
  }

  // Horizontal plates are painted back to front. Extruding only the outline
  // between the two horizontal extremes keeps curved walls free of seams.
  function plate(u: number, h: number, v: number, w: number, d: number, r: number, top: Fill, thickness = 0, wall: Fill = top, opacity = 1) {
    const outline: Point[] = [];
    for (let i = 0; i < 4; i++) {
      const a = u + (i === 0 || i === 3 ? 1 : -1) * (w / 2 - r);
      const b = v + (i < 2 ? 1 : -1) * (d / 2 - r);
      if (!r) outline.push(project(a, h, b));
      else for (const [du, dv] of corners[i]) outline.push(project(a + du * r, h, b + dv * r));
    }
    if (thickness) {
      let right = 0, left = 0;
      for (let i = 1; i < outline.length; i++) {
        if (outline[i][0] > outline[right][0]) right = i;
        if (outline[i][0] < outline[left][0]) left = i;
      }
      const ring = outline.concat(outline);
      if (left < right) left += outline.length;
      const front = ring.slice(right, left + 1).map(([a, b]): Point => [a, b + thickness * rise]);
      paint(front.concat(ring.slice(left, right + outline.length + 1)), wall);
    }
    paint(outline, top, opacity);
  }

  function disc(u: number, h: number, v: number, diameter: number, color: Fill, thickness?: number, wall?: Fill) {
    plate(u, h, v, diameter, diameter, diameter / 2, color, thickness, wall);
  }

  // A projected ribbon gives the curved wires a constant gauge on screen.
  function trace(path: number[][], weight: number, color: string) {
    const left: Point[] = [], right: Point[] = [];
    path.forEach(([a, b], i) => {
      const p = path[i - 1] ?? path[i], q = path[i + 1] ?? path[i];
      const dx = q[0] - p[0], dy = q[1] - p[1];
      const k = scale * weight / (2 * Math.hypot(dx, dy));
      left.push([a - dy * k, b + dx * k]);
      right.push([a + dy * k, b - dx * k]);
    });
    paint(left.concat(right.reverse()), color);
  }

  const base = -3.35 * gap, pcb = -1.32 * gap, wiring = .65 * gap, lid = 2.64 * gap;
  for (let i = 7; i >= 0; i--) {
    const blur = .12 * i;
    plate(.08, base - 1.38, .12, 9.3 + blur, 5.1 + blur, .5 + blur / 2, "#000709", 0, undefined, .055);
  }
  for (const u of [-4, 4]) for (const v of [-1.9, 1.9]) {
    disc(u, base - .94, v, .67, "#172226", .23, "#0d1517");
  }
  plate(0, base - .45, 0, 9.5, 5.25, .37, "#202d31", .59, ["#0c1418", "#263338", "#10181c"]);
  plate(0, base - .32, 0, 9.24, 5, .29, "#3d4c4e", .14, "#090e12");

  if (inside || gap > 0) {
    for (const u of [-4, 4]) for (const v of [-1.9, 1.9]) {
      disc(u, base, v, .35, "#ffdb79", .33, ["#a26820", "#ffe894", "#9d641b"]);
      disc(u, base, v, .17, "#322919");
    }
    plate(-.8, pcb + .08, 0, 6.2, 2.65, .09, "#067e5d", .16, "#014a3c");
    for (let i = 0; i < 20; i++) {
      const u = i * .303 - 3.68;
      for (const side of [-1, 1]) {
        plate(u, pcb + .09, side * .82, .04, .51, 0, "#51bd86");
        disc(u, pcb + .1, side * 1.19, .21, "#ffca60");
        disc(u, pcb + .1, side * 1.19, .1, "#132325");
        if (i % 3 !== 1) plate(u, pcb + .15, side * .79, .135, .22, 0, "#e5decb");
      }
    }
    paint([[-1.7, 0], [-.82, -.88], [.06, 0], [-.82, .88]].map(([u, v]) => project(u, pcb + .23, v)), "#16262a");
    disc(-.82, pcb + .25, 0, .37, "#566865");
    plate(-3.86, pcb + .45, 0, 1.04, 1.04, .08, metal, .4, "#808f93");
    for (const u of [-2.55, .81, 1.62]) {
      plate(u, pcb + .27, 0, .55, .65, 0, "#ccd1c6", .18, "#909a94");
      plate(u, pcb + .3, 0, .41, .41, 0, "#172327");
    }
    if (cables) {
      plate(2.91, wiring + .55, 0, 1.1, 1.1, .07, metal, .3, "#4c5859");
      disc(2.91, wiring + .77, 0, .61, "#202d31", .22, "#121b1d");
      plate(-1.3, wiring + .64, 0, 4.92, 2.73, .07, "#166487", .14, "#163b51");
      plate(-1.3, wiring + .77, 0, 4.5, 2.33, .06, ["#172529", "#10191d"], .15, "#071013");
      const colors = ["#ff6336", "#11181c", "#ffca32", "#16b7d2", "#ff6336", "#151f24"];
      colors.forEach((color, i) => {
        const u = .305 * i - .3;
        const start = project(u, pcb + .13, 1.2);
        const a = project(u, pcb + .2, 2.55 - i * .13);
        const b = project(i < 4 ? -3 + i * .45 : 3.15, wiring + .85, 2.65 - i * .11);
        const end = project(i < 4 ? -2.5 + i * .34 : 2.7 + i * .07, wiring + .64, i < 4 ? 1.24 : .42);
        trace(Array.from({ length: 21 }, (_, j) => {
          const t = j / 20, s = 1 - t;
          return start.map((p, k) => p * s ** 3 + 3 * s * t * (s * a[k] + t * b[k]) + end[k] * t ** 3);
        }), .085, color);
      });
    }
  }
  if (inside) return;

  plate(0, lid - .3, 0, 9.24, 4.98, .32, "#141b1c", .1, "#070b10");
  plate(0, lid + 1.04, 0, 9.5, 5.25, .49, "#d9d9d1", 1.35,
    ["#9aa4a5", "#c2c8c5", "#b7bfbc", "#cbd0cd", "#8b999c"]);
  for (let i = 1; i <= 6; i++) {
    const inset = .62 * (1 - Math.cos(i * Math.PI / 12));
    const h = lid + 1.04 + .3 * Math.sin(i * Math.PI / 12);
    plate(0, h, 0, 9.5 - inset, 5.25 - inset, .49 - inset / 2,
      ["#e2e2d9", "#eaeae1", "#f1f0e7", "#f6f5eb", "#fbfaef", "#fffdf1"][i - 1]);
  }
  function vent(u: number, w: number, h: number, color: string) {
    const point = (du: number, dh: number) => project(u + du, lid + .44 + dh, 2.63);
    paint([point(0, 0), point(w, 0), point(w, -h), point(0, -h)], color);
  }
  for (let i = 0; i < 7; i++) vent(-3.3 + i * .32, .13, .55, "#303a3b");
  vent(3.45, .38, .14, "#009b73");

  // All markings lie on the same plane as the glass, including the countdown.
  plate(-1.28, lid + 1.411, 0, 5.48, 3.14, .1, "#414f53", .09, "#263235");
  const face = lid + 1.47;
  plate(-1.28, face, 0, 5.35, 3, .07, ["#0b2426", "#041518", "#0b2023"], .06, "#0f181c");
  const time = [Math.floor(sec / 60), sec % 60].map(n => String(n).padStart(2, "0")).join("");
  [-3, -1.95, -.61, .44].forEach((u, i) => {
    for (const key of digits[Number(time[i])]) {
      const [du, dv] = segments[key];
      plate(u + du, face, dv, du ? .16 : .69, du ? .54 : .16, .06, "#d3fff0");
    }
  });
  for (const v of [-.27, .27]) disc(-1.28, face, v, .19, "#d3fff0");
  const focus = [
    [[0, 5], [0, 0], [3, 0]], [[0, 2.5], [2, 2.5]],
    [[6, 0], [9, 0], [9, 5], [6, 5], [6, 0]],
    [[15, 0], [12, 0], [12, 5], [15, 5]],
    [[18, 0], [18, 5], [21, 5], [21, 0]],
    [[27, 0], [24, 0], [24, 2.5], [27, 2.5], [27, 5], [24, 5]],
  ];
  for (const path of focus) trace(path.map(([u, v]) => project(-3.47 + .05 * u, face, -1.18 + .043 * v)), .04, mint);
  for (let i = 0; i < 5; i++) plate(.27 + i * .14, face, -1.06, .085, .2, 0, mint);
  for (let i = 0; i < 40; i++) {
    plate(-3.45 + i * .11, face, 1.06, .07, .18, 0, i === 39 && sec < 1500 ? "#314045" : mint);
  }

  const key = lid + 1.85 - press * .17, diameter = 1 + wide * .5;
  plate(2.94, lid + 1.34, .08, 1.69 * diameter, 1.69 * diameter, .845 * diameter, "#3a1009", 0, undefined, .16);
  disc(2.94, lid + 1.42, 0, 1.59 * diameter, "#957b68", .08, "#685045");
  disc(2.94, lid + 1.51, 0, 1.49 * diameter, "#40241e", .1, "#37201b");
  disc(2.94, key - .04, 0, 1.34 * diameter, "#f55924", key - lid - 1.55, ["#93250b", "#ef4414", "#ab2406"]);
  disc(2.94, key, 0, 1.29 * diameter, ["#ff7330", "#ff5a1b"], .05, "#ff8043");
  disc(2.94, key, 0, .41 * diameter, "#ffeddd");
  disc(2.94, key, 0, .29 * diameter, "#ff6023");
}

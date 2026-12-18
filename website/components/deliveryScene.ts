import * as THREE from "three";
import { RoundedBoxGeometry } from "three/addons/geometries/RoundedBoxGeometry.js";
import { disposeModel } from "./scene";

const ink = 0x242528, orange = 0xff5518, white = 0xfaf9f4;
const halfPi = Math.PI / 2;
type Point = [number, number, number];
type Paint = number | THREE.Material;

function group(parent: THREE.Object3D, x = 0, y = 0, z = 0) {
  const root = new THREE.Group();
  parent.add(root);
  root.position.set(x, y, z);
  return root;
}

function mesh(parent: THREE.Object3D, shape: THREE.BufferGeometry, paint: Paint, at: Point) {
  const surface = typeof paint === "number" ? new THREE.MeshStandardMaterial({ color: paint }) : paint;
  const part = new THREE.Mesh(shape, surface);
  part.castShadow = part.receiveShadow = !surface.transparent;
  part.position.set(...at);
  parent.add(part);
  return part;
}

function block(parent: THREE.Object3D, paint: Paint, size: Point, at: Point, radius = 0) {
  return mesh(parent, radius ? new RoundedBoxGeometry(...size, 3, radius) : new THREE.BoxGeometry(...size), paint, at);
}

function texture(width: number, height: number, draw: (ctx: CanvasRenderingContext2D) => void) {
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  draw(canvas.getContext("2d")!);
  const map = new THREE.CanvasTexture(canvas);
  map.colorSpace = THREE.SRGBColorSpace;
  return map;
}

function decal(parent: THREE.Object3D, map: THREE.Texture, width: number, height: number, at: Point) {
  const surface = new THREE.MeshStandardMaterial({ map, transparent: true, depthWrite: false });
  return mesh(parent, new THREE.PlaneGeometry(width, height), surface, at);
}

function shadow(parent: THREE.Object3D, width: number, depth: number) {
  const map = texture(128, 128, ctx => {
    const gradient = ctx.createRadialGradient(64, 64, 0, 64, 64, 64);
    gradient.addColorStop(0, "#301b0ec0");
    gradient.addColorStop(.55, "#36220e65");
    gradient.addColorStop(1, "#36220e00");
    ctx.fillStyle = gradient;
    ctx.fillRect(0, 0, 128, 128);
  });
  const shade = decal(parent, map, width, depth, [0, .002, 0]);
  shade.rotation.x = -halfPi;
  return shade;
}

function wordmark() {
  return texture(1024, 180, ctx => {
    ctx.fillStyle = "#22221f";
    ctx.save();
    ctx.transform(1, 0, -.34, 1, 54, 37);
    for (let i = 0; i < 3; i++) {
      if (i === 2) ctx.fillStyle = "#ff5619";
      ctx.fillRect(i * 52, 0, 34, 105);
    }
    ctx.restore();
    ctx.font = "bold 130px Arial";
    ctx.letterSpacing = "-7px";
    ctx.fillText("VibeHardware", 215, 137, 790);
  });
}

function voicePad(parent: THREE.Group, brand: THREE.Texture) {
  const pad = group(parent);
  block(pad, 0xb8b9b7, [3.18, .43, 2.28], [0, .215, 0], .17);
  block(pad, white, [3.2, .25, 2.3], [0, .5, 0], .12);
  block(pad, 0x121416, [1.42, .06, .65], [-.66, .63, -.43], .03);
  for (let i = 0; i < 24; i++) {
    const wave = .08 + Math.abs(Math.cos(i * .55) * Math.sin(i * .26)) * .35;
    block(pad, 0x65eabb, [.026, .01, wave], [-1.24 + i * .05, .665, -.43]);
  }
  decal(pad, brand, 1.03, .18, [.77, .628, -.69]).rotation.x = -halfPi;
  const keys = texture(768, 256, ctx => {
    ctx.lineWidth = 17;
    ctx.lineCap = "round";
    ctx.lineJoin = "round";
    ctx.strokeStyle = "#202124";
    ctx.stroke(new Path2D("M65 124 L110 170 L190 85"));
    ctx.strokeStyle = "white";
    ctx.stroke(new Path2D("M335 79 L433 177 M433 79 L335 177 M583 102 a57 57 0 0 0 114 0 M640 160 V195 M610 195 H670"));
    ctx.fillStyle = "white";
    ctx.beginPath();
    ctx.roundRect(611, 44, 58, 91, 29);
    ctx.fill();
  });
  [white, ink, orange].forEach((color, i) => {
    const x = (i - 1) * .85;
    block(pad, ink, [.78, .08, .76], [x, .63, .49], .04);
    block(pad, color, [.74, .22, .72], [x, .75, .49], .1);
    mesh(pad, new THREE.CylinderGeometry(.062, .072, .05, 20), [0x69e8a1, 0xffaa23, orange][i], [.34 + i * .265, .64, -.26]);
  });
  decal(pad, keys, 2.55, .74, [0, .864, .49]).rotation.x = -halfPi;
  for (const x of [-1.39, 1.39]) for (const z of [-.94, .94]) {
    mesh(pad, new THREE.CylinderGeometry(.05, .05, .02, 12), 0x636567, [x, .62, z]);
  }
  return pad;
}

function mailer(scene: THREE.Scene, brand: THREE.Texture) {
  const box = group(scene);
  const paper = texture(512, 512, ctx => {
    const pixels = ctx.createImageData(512, 512);
    for (let i = 0; i < pixels.data.length; i += 4) {
      const grain = 229 + Math.random() * 26;
      pixels.data[i] = pixels.data[i + 1] = pixels.data[i + 2] = grain;
      pixels.data[i + 3] = 255;
    }
    ctx.putImageData(pixels, 0, 0);
  });
  const kraft = new THREE.MeshStandardMaterial({ map: paper, color: 0xe3b276 });
  block(box, kraft, [4, .12, 2.94], [0, .06, 0]);
  block(box, 0x785434, [3.86, .12, 2.76], [0, .18, 0]);
  for (const side of [-1, 1]) {
    block(box, 0xbb874f, [.1, 1.24, 2.92], [1.95 * side, .62, 0], .025);
    block(box, kraft, [4, 1.24, .1], [0, .62, 1.45 * side], .02);
    block(box, 0xb48551, [.25, .84, 2.76], [1.766 * side, .54, 0], .025);
  }
  const label = texture(512, 192, ctx => {
    ctx.fillStyle = "#fffef4";
    ctx.fillRect(0, 0, 512, 192);
    ctx.fillStyle = "#22221e";
    ctx.font = "bold 31px monospace";
    ctx.fillText("VH  /  0001", 24, 50);
    ctx.fillRect(361, 22, 125, 26);
    for (let x = 24; x < 480; x += 5 + x % 13) ctx.fillRect(x, 72, 2 + x % 7, 99);
  });
  decal(box, label, 1.36, .51, [-1.03, .41, 1.504]);
  decal(box, brand, 2.24, .4, [-2.007, .62, 0]).rotation.y = -halfPi;
  block(box, kraft, [4, .08, .1], [0, 1.25, -1.45]);
  const lid = group(box, 0, 1.29, -1.5);
  block(lid, new THREE.MeshStandardMaterial({ map: paper, color: 0xeac08b }), [4.04, .1, 3.04], [0, 0, 1.52], .024);
  block(lid, kraft, [4.04, .35, .07], [0, -.165, 3.05], .02);
  decal(lid, brand, 2.72, .48, [-.39, .054, 1.52]).rotation.x = -halfPi;
  const tape = block(lid, orange, [.54, .012, 3.1], [1.34, .056, 1.55]);
  const seal = block(box, orange, [.54, .8, .018], [1.34, .94, 1.6]);
  return { box, lid, tape, seal, pad: voicePad(box, brand) };
}

function deliveryVan(scene: THREE.Scene, brand: THREE.Texture) {
  const van = group(scene);
  const wheels = [];
  const glass = 0x30414b;
  shadow(van, 8.5, 4.15);
  block(van, ink, [6.58, .34, 2.58], [0, .74, 0], .13);
  block(van, 0x4a4740, [4.24, .13, 2.46], [-1.1, .97, 0]);
  block(van, white, [4.34, .25, 2.61], [-1.07, 3.51, 0], .12);
  block(van, white, [2.26, 1.08, 2.52], [2.1, 1.38, 0], .19);
  block(van, white, [.21, 2.67, 2.54], [1.03, 2.18, 0], .09);
  // A sloped, glazed cab with a separate roof and A-pillars.
  const profile = new THREE.Shape();
  profile.moveTo(1.1, 1.86);
  profile.lineTo(2.95, 1.86);
  profile.lineTo(2.34, 3.08);
  profile.lineTo(1.1, 3.08);
  profile.closePath();
  mesh(van, new THREE.ExtrudeGeometry(profile, { depth: 2.26, bevelThickness: .05, bevelSize: .05, bevelSegments: 3 }), glass, [0, 0, -1.13]);
  block(van, white, [1.57, .2, 2.49], [1.65, 3.16, 0], .09);
  block(van, ink, [.08, .38, 1.37], [3.23, 1.21, 0], .04);
  for (const side of [-1, 1]) {
    block(van, white, [4.31, 2.72, .17], [-1.08, 2.2, 1.22 * side], .08);
    block(van, orange, [4.32, .36, .04], [-1.08, 1.24, 1.307 * side]);
    decal(van, brand, 3.54, .62, [-1.06, 2.46, 1.311 * side]).rotation.y = side < 0 ? Math.PI : 0;
    block(van, 0xc42b13, [.088, .54, .14], [-3.24, 1.44, 1.2 * side], .04);
    block(van, white, [.12, 1.46, .1], [2.65, 2.5, 1.17 * side], .04).rotation.z = .465;
    block(van, ink, [.33, .09, .06], [1.45, 1.68, 1.27 * side], .03);
    block(van, ink, [.32, .37, .26], [2.58, 2.07, 1.29 * side], .09);
    block(van, 0xffcc6f, [.1, .28, .44], [3.21, 1.48, .92 * side], .05);
    for (const x of [-2.13, 2.15]) {
      const wheel = group(van, x, .59, side * 1.23);
      wheels.push(wheel);
      for (const [radius, depth, color] of [[.59, .39, ink], [.35, .41, 0xc4c6c7], [.18, .43, ink], [.085, .44, orange]]) {
        mesh(wheel, new THREE.CylinderGeometry(radius, radius, depth, 40), color, [0, 0, 0]).rotation.x = halfPi;
      }
      for (let i = 0; i < 6; i++) {
        const angle = i * Math.PI / 3;
        mesh(wheel, new THREE.CylinderGeometry(.04, .04, .018, 10), ink,
          [.258 * Math.cos(angle), .258 * Math.sin(angle), .21 * side]).rotation.x = halfPi;
      }
    }
  }
  const shutter = group(van, -3.19, 3.41, 0);
  block(shutter, white, [.08, 2.4, 2.27], [0, -1.2, 0]);
  for (let i = 1; i < 10; i++) block(shutter, 0xc6c5bf, [.09, .02, 2.25], [0, -.24 * i, 0]);
  block(shutter, ink, [.15, .11, .66], [0, -2.19, 0], .04);
  return { van, shutter, wheels };
}

function doorstep(scene: THREE.Scene) {
  const porch = group(scene);
  shadow(porch, 8, 4.3);
  block(porch, 0xd4cfc6, [6, .3, 3.1], [0, .15, 0], .09);
  block(porch, 0xede9df, [5.72, 5.8, .42], [0, 3.18, -1.27], .075);
  block(porch, white, [3.44, 5.5, .32], [.28, 3.04, -1.02], .04);
  block(porch, 0x263b41, [3.05, 5.31, .25], [.28, 2.96, -.78], .04);
  for (const x of [-.38, .94]) {
    for (const y of [1.55, 4.18]) {
      block(porch, 0x1c3037, [1.11, 1.93, .04], [x, y, -.637], .02);
      block(porch, 0x344d52, [.96, 1.78, .055], [x, y, -.615], .025);
    }
  }
  block(porch, 0xeab368, [.97, .16, .09], [.28, 2.84, -.62], .04);
  mesh(porch, new THREE.SphereGeometry(.13, 24, 16), 0xeab368, [1.52, 2.82, -.51]);
  block(porch, ink, [.44, .9, .34], [-2.09, 4.61, -.92], .06);
  block(porch, 0xffc367, [.34, .68, .31], [-2.09, 4.62, -.85], .05);
  block(porch, 0x926349, [3.42, .052, 1.78], [.28, .326, .43], .025);
  const plant = group(porch, -2.02, .31, .29);
  mesh(plant, new THREE.CylinderGeometry(.52, .38, .93, 32), 0xd06538, [0, .46, 0]);
  mesh(plant, new THREE.CylinderGeometry(.56, .56, .16, 32), 0xf18248, [0, .89, 0]);
  for (let i = 0; i < 9; i++) {
    const stem = group(plant, 0, .88);
    stem.rotation.set(0, i * 2.4, i * .135, "YXZ");
    const leaf = mesh(stem, new THREE.SphereGeometry(1, 16, 16), [0x456d46, 0x719653, 0x335d45][i % 3], [0, .77, 0]);
    leaf.scale.set(.18, .85, .25);
  }
  return porch;
}

export function createDeliveryScene(canvas: HTMLCanvasElement) {
  const renderer = new THREE.WebGLRenderer({ canvas, alpha: true, antialias: true });
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFShadowMap;
  const scene = new THREE.Scene();
  const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, .1, 80);
  const light = new THREE.DirectionalLight(0xfff6ea, 2.25);
  light.position.set(4, 8, 5);
  light.castShadow = true;
  light.shadow.mapSize.set(1024, 1024);
  light.shadow.normalBias = .017;
  light.shadow.radius = 3;
  light.shadow.intensity = .68;
  scene.add(light, new THREE.HemisphereLight(0xffffff, 0xe3d8cd, 1.85));

  const brand = wordmark();
  const { box, lid, tape, seal, pad } = mailer(scene, brand);
  const contact = shadow(scene, 6.7, 5.4);
  const { van, shutter, wheels } = deliveryVan(scene, brand);
  const porch = doorstep(scene);
  const road = group(scene);
  const marking = new THREE.MeshBasicMaterial({ color: 0xb0b1ac, transparent: true });
  for (let i = -3; i <= 3; i++) {
    block(road, marking, [1.04, .025, .12], [i * 2, 0, 2.16]);
  }

  let previous = -1;
  function resize() {
    const { clientWidth, clientHeight } = canvas;
    if (!clientWidth || !clientHeight) return;
    renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
    renderer.setSize(clientWidth, clientHeight, false);
    previous = -1;
  }

  // All poses come from scroll distance, including reverse scroll and jumps.
  function render(progress: number) {
    if (progress === previous) return;
    previous = progress;
    const phase = (from: number, to: number) => THREE.MathUtils.smoothstep(progress, from, to);
    const close = phase(.13, .29);
    const pullBack = phase(.35, .51);
    const load = phase(.51, .62);
    const drive = phase(.65, .83);
    const arrive = phase(.81, .97);

    pad.position.y = 2.05 - 1.79 * phase(0, .15);
    lid.rotation.x = -1.73 * (1 - close);
    tape.visible = progress > .28;
    seal.visible = progress > .34;
    tape.scale.z = phase(.28, .34);
    tape.position.z = 1.55 * tape.scale.z;
    seal.scale.y = phase(.34, .365);
    seal.position.y = 1.34 - .4 * seal.scale.y;
    box.visible = progress < .63 || progress > .89;
    box.scale.setScalar(1 - .51 * pullBack);
    box.position.set(-3.17 * pullBack + 3.12 * load, 1.06 * phase(.43, .515), 0);
    contact.visible = progress < .51;
    contact.position.x = box.position.x;
    contact.scale.setScalar(box.scale.x);
    contact.material.opacity = 1 - phase(.43, .51);

    van.visible = progress > .35 && progress < .97;
    van.position.x = 10 - 8.66 * pullBack - 1.34 * phase(.62, .71) + 10 * arrive;
    van.position.z = 3.6 * arrive;
    shutter.visible = progress > .61;
    shutter.scale.y = phase(.61, .66);
    const travel = 20 * drive;
    for (const wheel of wheels) wheel.rotation.z = -(van.position.x + travel) / .59;
    road.visible = progress > .66 && progress < .87;
    road.position.x = -(travel % 2);
    marking.opacity = phase(.66, .7) - phase(.83, .87);

    porch.visible = progress > .81;
    porch.position.set(9 * (1 - arrive), 0, -3.6 * (1 - arrive));
    if (progress > .89) {
      const drop = phase(.89, .98);
      box.position.set(porch.position.x + .28, .36 + 1.1 * (1 - drop), porch.position.z + .44);
      box.scale.setScalar(.57 * phase(.89, .935));
    }

    // Pull out as the van passes the porch, then settle on the parcel.
    const width = 8.1 - 2.05 * close + 4.41 * pullBack - 1.56 * drive + 3 * (phase(.815, .885) - arrive);
    const target = 2.22 - 1.55 * close + 1.02 * pullBack + 1.38 * phase(.81, .89);
    const yaw = -.48 - .16 * pullBack + 1.2 * drive - .86 * arrive;
    const pitch = .62 + .09 * close - .34 * pullBack - .055 * drive + .08 * arrive;
    camera.position.setFromSphericalCoords(24, halfPi - pitch, yaw);
    camera.position.y += target;
    camera.lookAt(0, target, 0);
    camera.right = width / 2;
    camera.left = -camera.right;
    camera.top = camera.right * canvas.height / canvas.width;
    camera.bottom = -camera.top;
    camera.updateProjectionMatrix();
    renderer.render(scene, camera);
  }

  function dispose() {
    light.shadow.dispose();
    disposeModel(scene);
    renderer.dispose();
  }

  return { render, resize, dispose };
}

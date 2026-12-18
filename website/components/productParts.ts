import type { AssemblyStep, Product, Vector } from "../lib/types";

export interface ProductPart {
  id: string;
  name: string;
  kind: "tray" | "panel" | "led" | "microphone" | "speaker" | "display" | "switch" | "screw" | "cap" | "accessory";
  size: Vector;
  position: Vector;
  assembly: AssemblyStep;
  color?: number;
  legend?: string;
}

export const plate = 1.6;

export function fasteners({ width, depth }: Product) {
  const x = width / 2 - 5, z = depth / 2 - 5;
  return [[-x, -z], [x, -z], [-x, z], [x, z]];
}

// Mirror ProductDesign.parts. These IDs also identify the USDZ overrides in circuit.json.
export function productParts(product: Product) {
  const parts: ProductPart[] = [];
  const { width, depth, height, features } = product;
  const tray = height - plate;
  const panelRise = 31;
  function add(kind: ProductPart["kind"], id: string, name: string, size: Vector, position: Vector,
    rise: number, layer: string, instruction: string, color?: number, legend?: string) {
    parts.push({ id, kind, name, size, position, color, legend,
      assembly: { step: parts.length + 1, layer, instruction, offset: [0, rise, 0] } });
  }
  add("tray", "tray", "Lower case", [width, tray, depth], [0, tray / 2, 0], 0, "Enclosure",
    "Print flat with the cavity up. Clear the four 2 mm pilot holes and route the cable through the 10 × 6 mm rear slot.", product.caseColor);
  add("panel", "panel", "Faceplate", [width, plate, depth], [0, height - plate / 2, 0], panelRise, "Enclosure",
    "Print flat. Test the openings and screw alignment, then remove the plate to install the modules.", product.panelColor);
  for (const { kind, id, x, z, label, color } of features) {
    const moduleID = "module_" + id;
    switch (kind) {
      case "led":
        add(kind, moduleID, "5 mm LED · " + id, [6, 9, 6], [x, height - 0.5, z], 17, "Lighting",
          "Insert the LED from below. Seat the flange against the faceplate and secure it around the rim.", color);
        break;
      case "microphone":
        add(kind, moduleID, "10 mm microphone · " + id, [10, 5, 10], [x, tray - 2.5, z], 16, "Audio",
          "Bond a 10 mm microphone module behind the grille with the acoustic port facing the slots. Keep adhesive off the opening.");
        break;
      case "speaker":
        add(kind, moduleID, "20 mm speaker · " + id, [20, 6, 20], [x, tray - 3, z], 16, "Audio",
          "Center the 20 mm speaker under the grille with the cone facing the slots. Bond only the outer rim and keep wires clear of the diaphragm.");
        break;
      case "display":
        add(kind, moduleID, "Display · " + id, [32, 4 + plate, 14], [x, tray - 2 + plate / 2, z], 16, "Display",
          "Align a 28 × 10 mm display in the window. Bond the 32 × 14 mm backing to the underside of the plate.", color, label);
    }
  }
  const keys = features.filter(f => f.kind === "key");
  for (const { id, x, z } of keys) {
    add("switch", "switch_" + id, "Key switch · " + id, [16, 18, 16], [x, height + 1, z], 49, "Controls",
      "Insert a 14 mm square switch from above. Check flange retention and leave space for the terminals below.");
  }
  fasteners(product).forEach(([x, z], i) => {
    add("screw", "screw_" + (i + 1), "M2.5 × 10 mm screw " + (i + 1), [5, 12, 5], [x, height - 4, z], 52, "Fasteners",
      i ? "Start the screw in the matching pilot. Tighten evenly in a diagonal pattern without stripping the plastic."
        : "Finish wiring separately and test before closing. Lower the plate onto the case, clear the cable, and start the first screw.");
  });
  for (const { id, label, color, x, z } of keys) {
    add("cap", "cap_" + id, "Keycap · " + (label || id), [18, 7.5, 18], [x, height + 9.75, z], 72, "Controls",
      "Print face down. Test the cross socket on a 4 × 1.2 mm stem and check travel before bonding if needed. Add the legend separately.", color, label);
  }
  for (const part of product.accessories ?? []) {
    // Thin trim mounted on top must travel with the panel or it sinks into it.
    const rise = part.position[1] >= height ? panelRise : 30;
    add("accessory", part.id, part.name, part.size, part.position, rise, "Accessories", "Fit the imported part at its design position.");
  }
  return parts;
}

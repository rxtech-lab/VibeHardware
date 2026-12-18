export type DesignStatus = "received" | "reviewing" | "accepted" | "building" | "shipped" | "declined";

export interface Design {
  id: string;
  name: string;
  status: DesignStatus;
  note: string | null;
  size: number;
  createdAt: string;
  updatedAt: string;
}

export interface Account {
  email: string;
  limit: number;
  designs: Design[];
}

export type Submission = Account & { design: Design };

export type Vector = [number, number, number];
export interface AssemblyStep {
  step: number;
  instruction: string;
  layer: string;
  offset: Vector;
}

interface Item {
  id: string;
  name: string;
  assembly: AssemblyStep;
}

export interface Component extends Item {
  position: Vector;
  rotation?: number;
  part: { identifier: string; size: Vector; pins: Record<string, Vector> };
}

export interface Pin { componentID: string; name: string }

export interface Wire extends Item {
  start: Pin;
  end: Pin;
  handles: [Vector, Vector];
  color: number;
}

export interface Model {
  name: string;
  scale: number;
  rotationDegrees: Vector;
  offset: Vector;
}

export interface Circuit {
  components: Component[];
  wires: Wire[];
  models?: Record<string, Model>;
  product?: Product;
}

export interface Product {
  title: string;
  width: number;
  depth: number;
  height: number;
  radius: number;
  wall: number;
  clearance: number;
  caseColor: number;
  panelColor: number;
  features: {
    id: string;
    kind: "key" | "display" | "led" | "microphone" | "speaker";
    x: number;
    z: number;
    color: number;
    label: string;
  }[];
  accessories?: { id: string; name: string; position: Vector; size: Vector }[];
}

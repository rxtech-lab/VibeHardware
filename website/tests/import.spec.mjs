import { expect, test } from "@playwright/test";
import { strToU8, zipSync } from "three/addons/libs/fflate.module.js";

// Keep the same mesh metadata syntax and 64-byte alignment as VibeHardwareExport.
function assembly(filename = "Assembly.usda") {
  const panel = (name, x) => `
def Xform "${name}" {
    double3 xformOp:translate = (${x},0,0)
    uniform token[] xformOpOrder = ["xformOp:translate"]
    def Mesh "body0" (
        prepend apiSchemas = ["MaterialBindingAPI"]
    ) {
        rel material:binding = </Assembly/Materials/Red>
        int[] faceVertexCounts = [3,3]
        int[] faceVertexIndices = [0,1,2,0,2,3]
        point3f[] points = [(-1,0,-1),(-1,0,1),(1,0,1),(1,0,-1)]
    }
}`;
  const layer = `#usda 1.0
(
    defaultPrim = "Assembly"
    upAxis = "Y"
)
def Xform "Assembly" {
    ${panel("Left", -1.1)}
    ${panel("Right", 1.1)}
    def Scope "Materials" {
        def Material "Red" {
            token outputs:surface.connect = </Assembly/Materials/Red/Surface.outputs:surface>
            def Shader "Surface" {
                uniform token info:id = "UsdPreviewSurface"
                color3f inputs:diffuseColor = (1,0,0)
                token outputs:surface
            }
        }
    }
}`;
  return Buffer.from(zipSync({ [filename]: strToU8(layer) }, {
    level: 0, extra: { 0x1986: new Uint8Array(64 - 30 - filename.length - 4) },
  }));
}

test("open and recolor a local USDZ, recover from a bad replacement", async ({ page }) => {
  await page.goto("/");
  await page.getByTestId("import-model").click();
  const dialog = page.getByRole("dialog");
  const input = dialog.locator('input[type="file"]');
  const mimeType = "model/vnd.usdz+zip";
  await input.setInputFiles({ name: "Panels.usdz", mimeType, buffer: assembly() });
  const canvas = dialog.locator("canvas");
  const parts = dialog.getByRole("combobox");
  const color = dialog.locator('input[type="color"]');
  await expect(canvas).toHaveAttribute("aria-label", "Panels.usdz");
  await expect(parts.locator("option")).toHaveCount(3);
  await expect(color).toBeDisabled();

  const { width, height } = await canvas.boundingBox();
  await canvas.click({ position: { x: width / 2 - Math.min(width, height) / 5, y: height / 2 } });
  await expect(parts).toHaveValue("0");
  await expect(color).toHaveValue("#ff0000");
  const before = await canvas.screenshot();
  await color.fill("#00ff00");
  await expect.poll(async () => (await canvas.screenshot()).equals(before)).toBe(false);
  await parts.selectOption("1");
  await expect(color).toHaveValue("#ff0000");
  await parts.selectOption("0");
  await expect(color).toHaveValue("#00ff00");
  await dialog.getByRole("button", { name: "Reset color" }).click();
  await expect(color).toHaveValue("#ff0000");

  await input.setInputFiles({ name: "Broken.usdz", mimeType, buffer: Buffer.from("bad") });
  await expect(dialog.getByRole("status")).toContainText("Couldn’t open this model");
  await dialog.getByRole("button", { name: "Dismiss" }).click();
  await expect(dialog.getByRole("status")).toHaveCount(0);
  await expect(canvas).toHaveAttribute("aria-label", "Panels.usdz");
  await expect(parts).toHaveValue("0");

  await input.setInputFiles({ name: "Replacement.usdz", mimeType, buffer: assembly("Model.usd") });
  await expect(canvas).toHaveAttribute("aria-label", "Replacement.usdz");
  await expect(parts.locator("option")).toHaveCount(3);
  await expect(parts).toHaveValue("-1");
  await expect(color).toBeDisabled();
});

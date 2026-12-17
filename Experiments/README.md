# Model I/O USDZ round trip

Run `swift Experiments/ModelIORoundTrip.swift <scratch-directory>/sample.usdz` from the repository root.

The experiment constructs `Assembly` with three child layers. Each layer contains a named mesh and a distinct base color. Coordinates use metres. On successful export, the script reopens the file and checks all three paths, dimensions within 0.01 mm and RGB values within 0.001.

| Mesh path | Millimetres | RGB |
|---|---|---|
| Assembly/Enclosure/Base | 102 × 3 × 64 | 0.1, 0.2, 0.3 |
| Assembly/Controller/Pico | 51 × 1.6 × 21 | 0.0, 0.5, 0.1 |
| Assembly/Electronics/LED | 5 × 12 × 5 | 0.8, 0.1, 0.1 |

## Result on 17 December 2026

On Apple silicon with macOS 27.2, Xcode 27.2 and Swift 6.4.2, Model I/O reported USDZ import support and **no USDZ export support**. Calling `MDLAsset.export(to:)` failed with `MDLErrorDomain` code 0, `Unknown extension on URL`. This prevented any round trip through the Model I/O writer.

The fallback is a native Swift USDA writer with [USD Preview Surface](https://openusd.org/release/spec_usdpreviewsurface.html) materials, packaged using a stored ZIP member aligned per the [OpenUSD USDZ specification](https://openusd.org/release/spec_usdz.html). Model I/O remains the independent reader for round-trip tests. The application needs no command-line conversion utilities.

## Fallback verification

All four USDZ tests passed on the same Mac before the suite was removed.

The three-part test uses the app’s actual geometry and materials. It calls `AssemblyWriter` directly because the three components alone cannot pass the full circuit validation required by `USDZ.write`. Model I/O recovered all three component paths. The measured sizes and linear RGB values below matched the expected values within 0.01 mm and 0.001, respectively.

| Reopened mesh | Millimetres | Linear RGB |
|---|---|---|
| `/Assembly/Enclosure/base/body0` | 102 × 3 × 64 | 0.034340, 0.054480, 0.088656 |
| `/Assembly/Controller/pico/body0` | 51 × 1.6 × 21 | 0.000000, 0.226966, 0.090842 |
| `/Assembly/Electronics/led/lens1` | 5.6 × 7.87 × 5.6 | 0.391573, 0.001518, 0.005182 |

The LED measurement includes the lens flange and excludes the leads. The Model I/O export experiment above uses a simple box for the LED.

The full circuit went through `USDZ.write`. Model I/O reopened seven named components and five named wires. The assembly measured 102 × 31 × 64 mm. The tests checked the base, lid and Pico positions and body dimensions, the Pico material, and the geometry of each wire. Each layer also reopened independently.

As a separate development check, all seven archives passed `usdchecker` and `unzip -t`. These were the three-part sample, the complete circuit, and the Base, Controller, Electronics, Enclosure and Wiring layers. Each archive contained one uncompressed `Assembly.usda` payload starting at byte offset 64.

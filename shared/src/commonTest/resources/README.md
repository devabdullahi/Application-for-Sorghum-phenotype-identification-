# Test fixtures

Generated files. Do not edit them by hand: `model/` writes them when it exports a model
bundle, and they must match the `traits-vN` model that is bundled in the apps.

| Folder | Holds | Written by | Read by |
|---|---|---|---|
| `species/` | Species test photos at model input size, plus `expected.json` (INT8 logits, probabilities, `logitStep`) | `model/sorghum_model/bundle_export.py` (species fixtures from `export.py`) | `ios/SorghumCaptureTests/SpeciesModelParityTests.swift` |
| `basic-race/` | Two basic-race test photos per race, plus `expected.json` (logits, probabilities, the Python answer) | `model/sorghum_model/bundle_export.py` | `ios/SorghumCaptureTests/BasicRaceModelParityTests.swift` |

Regenerate both folders with `python -m sorghum_model.cli bundle-heads ... --fixtures-root
../shared/src/commonTest/resources` (see `model/README.md`). Bump N and regenerate whenever
the weights, the state order or the preprocessing change.

Why they exist: the parity tests (risk R7) run these photos through the app's own path (photo
to `PixelImage`, shared crop, resize and quantization, then LiteRT) and check that the logits
stay within 2 x `logitStep` of what `model/` recorded. A wrong channel order, resize or
quantization moves the logits much further than that.

The photos are at model input size on purpose, so the shared resize leaves them unchanged and
only decoding, quantization and inference are compared.

iOS bundles these folders through `ios/project.yml`. No Kotlin `commonTest` reads them yet;
`commonTest` tests build their images by hand from pixel arrays instead (see
`kotlin/com/sorghum/imaging/TestImages.kt`).

# models/

The server loads from this folder:

| File | Where it comes from |
|---|---|
| `manifest.json` + 5 `.onnx` files | `tools/export_onnx.py` on Colab (from your checkpoint6 weights) |
| `outlook_model.json` | the price folder (`price_final/outlook_model.json`, outlook-v1) - already here |

`manifest.json` decides everything about grading: model files, the crop (0.70 for checkpoint4/6 models), photo
orientation and shape, the pre-registered thresholds and the photo-check limits. Every grade saved in the
database records the manifest `version`, so change the version whenever you change a model or a value.

To test the server before the real models exist: `python tools/make_dummy_models.py models` (stand-in models,
grades mean nothing; their version is `dummy-0.1`).

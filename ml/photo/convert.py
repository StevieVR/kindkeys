"""Turns GantMan's open nsfw_model (MIT, github.com/GantMan/nsfw_model) into the small models the apps use.

Runs on GitHub's machines (see .github/workflows/photo-model.yml), never on a phone or the server:
    python convert.py <unzipped model folder> <out folder> tflite    # Android: photo_check.tflite
    python convert.py <unzipped model folder> <out folder> coreml    # iPhone: PhotoCheck.mlmodelc (macOS only)
    python convert.py <unzipped model folder> <out folder> onnx      # ReThink for Computers: photo_check.onnx

The model takes a 224x224 picture, its colours scaled to 0..1, and gives five chances that add up to 1:
drawings, hentai, neutral, porn, sexy. The apps only keep "may show nudity" alerts; pictures never leave the phone.
Each converted model is checked against the original on made-up pictures before it's kept.
"""
import glob
import json
import os
import sys

import numpy as np
import tensorflow as tf

CLASSES = ["drawings", "hentai", "neutral", "porn", "sexy"]
SIZE = 224


def load(root):
    """The original model as a function of one 1x224x224x3 picture (0..1) to its five chances."""
    for p in sorted(glob.glob(os.path.join(root, "**"), recursive=True)):
        print("  ", os.path.relpath(p, root))
    saved = sorted({os.path.dirname(p) for p in glob.glob(os.path.join(root, "**", "saved_model.pb"), recursive=True)})
    h5 = sorted(glob.glob(os.path.join(root, "**", "*.h5"), recursive=True))
    if saved:
        print("SavedModel:", saved[0])
        loaded = tf.saved_model.load(saved[0])
        sig = loaded.signatures["serving_default"]
        name = list(sig.structured_input_signature[1].keys())[0]
        print("input:", name, sig.structured_input_signature[1][name], "outputs:", sig.structured_outputs)

        @tf.function(input_signature=[tf.TensorSpec([1, SIZE, SIZE, 3], tf.float32, name="image")])
        def run(x):
            out = sig(**{name: x})
            return {"chances": tf.identity(list(out.values())[0], name="chances")}

        return run, loaded
    if h5:
        print("Keras:", h5[0])
        custom = {}
        try:
            import tensorflow_hub as hub
            custom["KerasLayer"] = hub.KerasLayer
        except ImportError:
            pass
        model = tf.keras.models.load_model(h5[0], custom_objects=custom, compile=False)

        @tf.function(input_signature=[tf.TensorSpec([1, SIZE, SIZE, 3], tf.float32, name="image")])
        def run(x):
            return {"chances": tf.identity(model(x, training=False), name="chances")}

        return run, model
    raise SystemExit("No SavedModel or .h5 file in " + root)


def samples():
    """Made-up pictures: noise, flat colours and gradients (no real photos are needed to compare two models)."""
    rng = np.random.default_rng(7)
    out = [rng.random((1, SIZE, SIZE, 3), dtype=np.float32) for _ in range(6)]
    for c in ([1, 1, 1], [0, 0, 0], [0.9, 0.7, 0.6], [0.2, 0.5, 0.9]):
        out.append(np.ones((1, SIZE, SIZE, 3), np.float32) * np.array(c, np.float32))
    ramp = np.linspace(0, 1, SIZE, dtype=np.float32)
    out.append(np.stack([np.tile(ramp, (SIZE, 1)), np.tile(ramp[:, None], (1, SIZE)), np.full((SIZE, SIZE), 0.5, np.float32)], -1)[None])
    return out


def check(name, want, got, tol):
    worst = max(float(np.max(np.abs(a - b))) for a, b in zip(want, got))
    print(f"{name}: largest difference from the original {worst:.4f} (allowed {tol})")
    if worst > tol:
        raise SystemExit(f"{name} doesn't match the original closely enough")


def main():
    root, out, kind = sys.argv[1], sys.argv[2], sys.argv[3]
    os.makedirs(out, exist_ok=True)
    run, keep = load(root)
    pics = samples()
    want = [run(tf.constant(p))["chances"].numpy() for p in pics]
    print("original on made-up pictures:", [dict(zip(CLASSES, np.round(w[0], 3).tolist())) for w in want[:3]])
    if not all(abs(float(w.sum()) - 1) < 0.01 for w in want):
        raise SystemExit("The original's chances don't add up to 1: not the model expected")

    if kind == "tflite":
        conv = tf.lite.TFLiteConverter.from_concrete_functions([run.get_concrete_function()], keep)
        # 16-bit weights: half the size, answers stay close to the original (8-bit weights moved them by up to 0.16).
        conv.optimizations = [tf.lite.Optimize.DEFAULT]
        conv.target_spec.supported_types = [tf.float16]
        data = conv.convert()
        path = os.path.join(out, "photo_check.tflite")
        open(path, "wb").write(data)
        it = tf.lite.Interpreter(model_content=data)
        it.allocate_tensors()
        i, o = it.get_input_details()[0], it.get_output_details()[0]
        got = []
        for p in pics:
            it.set_tensor(i["index"], p)
            it.invoke()
            got.append(it.get_tensor(o["index"]))
        check("TFLite", want, got, 0.08)
        print("wrote", path, len(data) // 1024, "KB")
    elif kind == "coreml":
        import coremltools as ct
        ml = ct.convert([run.get_concrete_function()], source="tensorflow", convert_to="mlprogram",
                        minimum_deployment_target=ct.target.iOS17,
                        compute_precision=ct.precision.FLOAT16,  # 16-bit weights, like Android's
                        inputs=[ct.ImageType(name="image", shape=(1, SIZE, SIZE, 3), scale=1 / 255.0, color_layout=ct.colorlayout.RGB)])
        ml.short_description = "May a picture show nudity? From GantMan's nsfw_model (MIT). Runs on the phone only."
        pkg = os.path.join(out, "PhotoCheck.mlpackage")
        ml.save(pkg)
        from PIL import Image
        spec_out = ml.get_spec().description.output[0].name
        got = []
        for p in pics:
            img = Image.fromarray(np.clip(np.round(p[0] * 255), 0, 255).astype(np.uint8), "RGB")
            got.append(np.array(ml.predict({"image": img})[spec_out]).reshape(1, -1))
        # Pictures go in as 8-bit colours here, so a little more difference is allowed than for TFLite.
        check("Core ML", want, got, 0.1)
        os.system(f'xcrun coremlcompiler compile "{pkg}" "{out}"')
        if not os.path.isdir(os.path.join(out, "PhotoCheck.mlmodelc")):
            raise SystemExit("coremlcompiler didn't make PhotoCheck.mlmodelc")
        print("output name:", spec_out)
        json.dump({"output": spec_out}, open(os.path.join(out, "coreml.json"), "w"))
    elif kind == "onnx":
        import onnxruntime as ort
        import tf2onnx
        path = os.path.join(out, "photo_check.onnx")
        # 32-bit weights: the computer has room, and tract (the app's runner) needs no conversion.
        tf2onnx.convert.from_function(run, input_signature=run.input_signature, opset=13, output_path=path)
        sess = ort.InferenceSession(path, providers=["CPUExecutionProvider"])
        name = sess.get_inputs()[0].name
        got = [sess.run(None, {name: p})[0] for p in pics]
        check("ONNX", want, got, 0.01)
        # The original's answers for the flat colours, which the app's own test can make again exactly.
        flats = [{"rgb": [float(v) for v in p[0, 0, 0]], "chances": w[0].tolist()} for p, w in zip(pics[6:10], want[6:10])]
        json.dump(flats, open(os.path.join(out, "photo_check_flat.json"), "w"), indent=2)
        print("wrote", path, os.path.getsize(path) // 1024, "KB")
    json.dump({"classes": CLASSES, "size": SIZE, "scale": "0..1", "source": "github.com/GantMan/nsfw_model (MIT)"},
              open(os.path.join(out, "photo_check.json"), "w"), indent=2)


if __name__ == "__main__":
    main()

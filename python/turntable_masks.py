"""Cut the background out of turntable frames for COLMAP.

COLMAP ignores black pixels and looks for a mask named like the photo plus
`.png`, so frame_0001.jpg is masked by frame_0001.jpg.png. The matte from
BRIA RMBG-2.0 is soft gray. Pixels below the cutoff become black.
"""

import argparse
import shutil
import sys
from pathlib import Path

CUTOFF = 128
EXPECTED_BYTES = 1024331469
EXTENSIONS = {".png", ".jpg", ".jpeg", ".webp", ".bmp"}


def binary_value(value, cutoff=CUTOFF):
    return 255 if value >= cutoff else 0


def check_threshold():
    assert binary_value(0) == 0
    assert binary_value(127) == 0
    assert binary_value(128) == 255
    assert binary_value(255) == 255
    print("ok")


def model_destination():
    return Path.home() / ".rembg" / "models" / "bria-rmbg" / "bria-rmbg.onnx"


def usable(path):
    return path.is_file() and path.stat().st_size == EXPECTED_BYTES


def ensure_model(explicit):
    """rembg only loads a weight file that lives in its own model folder."""
    dest = model_destination()
    if usable(dest):
        return dest
    source = Path(explicit).expanduser() if explicit else None
    if source is None or not usable(source):
        raise SystemExit("BRIA RMBG-2.0 weights were not found")
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, dest)
    return dest


def photos(directory):
    names = []
    for path in Path(directory).iterdir():
        if path.is_file() and path.suffix.lower() in EXTENSIONS:
            names.append(path)
    return sorted(names, key=lambda path: path.name)


def binary_mask(mask):
    return mask.convert("L").point(binary_value)


def cut_backgrounds(images, masks, explicit_model):
    import onnxruntime as ort
    from PIL import Image
    from rembg import new_session, remove

    ensure_model(explicit_model)
    options = ort.SessionOptions()
    options.enable_cpu_mem_arena = False
    session = new_session(
        "bria-rmbg",
        sess_opts=options,
        providers=["CPUExecutionProvider"],
    )
    found = photos(images)
    if not found:
        raise SystemExit("no photos found")
    destination = Path(masks)
    destination.mkdir(parents=True, exist_ok=True)
    total = len(found)
    for index, source in enumerate(found, start=1):
        with Image.open(source) as image:
            matte = remove(image.convert("RGB"), session=session, only_mask=True)
        binary_mask(matte).save(destination / f"{source.name}.png")
        print(f"progress {index} {total}", flush=True)


def main(argv):
    if argv == ["--check-threshold"]:
        check_threshold()
        return 0
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True)
    parser.add_argument("--images", required=True)
    parser.add_argument("--masks", required=True)
    args = parser.parse_args(argv)
    try:
        cut_backgrounds(args.images, args.masks, args.model)
    except SystemExit:
        raise
    except Exception as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

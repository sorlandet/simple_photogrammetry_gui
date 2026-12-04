from pathlib import Path
import os

work = Path(os.environ.get("SPG_LENS_WORK", "/private/tmp/ssr5-camera-calibration")).resolve()
project = Path(os.environ.get("SPG_LENS_PROJECT",
                          Path.home() / "Documents/Simple Photogrammetry/ssr-5")).resolve()
repo = Path(__file__).resolve().parents[4]

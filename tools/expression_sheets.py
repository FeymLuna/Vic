"""Turn the frames from tests/expression_capture.tscn into things a human can judge quickly.

For every captured sequence: a labeled contact strip (PNG, frames at fixed times) and an MP4 of the
whole sequence; plus one overview sheet with the settled end frame of every mood.

Usage: py -3.12 tools/expression_sheets.py <frames_dir> <out_dir>
Needs Pillow; ffmpeg on PATH for the MP4s (skipped if missing).
"""
import json
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

STRIP_TIMES = [0.0, 0.2, 0.45, 0.8, 1.3, 2.0, 3.0, 4.2, 5.9]
LABEL_H = 34
BG = (24, 24, 28)
FG = (235, 235, 240)


def font(size):
    for name in ("DejaVuSans.ttf", "arial.ttf"):
        try:
            return ImageFont.truetype(name, size)
        except OSError:
            pass
    return ImageFont.load_default()


def label(img, text, f):
    out = Image.new("RGB", (img.width, img.height + LABEL_H), BG)
    out.paste(img, (0, LABEL_H))
    ImageDraw.Draw(out).text((10, 7), text, fill=FG, font=f)
    return out


def main(src, dst):
    src, dst = Path(src), Path(dst)
    dst.mkdir(parents=True, exist_ok=True)
    index = json.loads((src / "index.json").read_text())
    fps = index["fps"]
    f_small, f_big = font(18), font(26)
    finals = []
    for seq in index["sequences"]:
        name, n = seq["name"], seq["frames"]
        d = src / name
        tiles = []
        for t in STRIP_TIMES:
            i = min(n - 1, round(t * fps))
            tiles.append(label(Image.open(d / f"f{i:04d}.jpg").convert("RGB"), f"t = {t:.1f} s", f_small))
        w, h = tiles[0].size
        what = seq["call"] + "(" + ", ".join(repr(a) for a in seq["args"]) + ")"
        strip = Image.new("RGB", (w * len(tiles), h + 44), BG)
        ImageDraw.Draw(strip).text((12, 8), f"{name}    {what}    (from 'composed')", fill=FG, font=f_big)
        for k, tile in enumerate(tiles):
            strip.paste(tile, (k * w, 44))
        strip.save(dst / f"{name}.png")
        finals.append(label(Image.open(d / f"f{n - 1:04d}.jpg").convert("RGB"), name, f_small))
        if shutil.which("ffmpeg"):
            subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-framerate", str(fps), "-i", str(d / "f%04d.jpg"),
                            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", str(dst / f"{name}.mp4")],
                           check=True)
    cols = 5
    w, h = finals[0].size
    rows = (len(finals) + cols - 1) // cols
    sheet = Image.new("RGB", (w * cols, h * rows), BG)
    for k, tile in enumerate(finals):
        sheet.paste(tile, ((k % cols) * w, (k // cols) * h))
    sheet.save(dst / "_overview.png")
    print(f"wrote {len(finals)} strips + overview to {dst}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])

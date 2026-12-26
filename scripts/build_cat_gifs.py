"""Render the Discord GIFs from the cat sprite sheets. Needs Pillow (dev only)."""
from __future__ import annotations

import json
from pathlib import Path

from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parents[1] / "assets" / "cat"
SCALE = 2
CLEAR = 255  # palette index reserved for transparency


class Sheet:
    def __init__(self, folder: Path, name: str = "sheet") -> None:
        meta = json.loads((folder / f"{name}.json").read_text())
        self.image = Image.open(folder / f"{name}.png").convert("RGBA")
        self.size = meta["frame_w"]
        self.height = meta["frame_h"]
        self.anims = meta["anims"]
        self.palette = self.image.convert("RGB").quantize(colors=CLEAR)

    def frames(self, name: str) -> list[Image.Image]:
        anim, s, h = self.anims[name], self.size, self.height
        return [
            self.image.crop((i * s, anim["row"] * h, (i + 1) * s, (anim["row"] + 1) * h))
            for i in range(anim["frames"])
        ]

    def ms(self, name: str) -> int:
        return round(100 / self.anims[name]["fps"]) * 10  # GIF time is in 10 ms steps

    def save(self, frames: list[Image.Image], durations: list[int], path: Path) -> None:
        out = []
        for frame in frames:
            big = frame.resize((frame.width * SCALE, frame.height * SCALE), Image.Resampling.NEAREST)
            pal = big.convert("RGB").quantize(palette=self.palette, dither=Image.Dither.NONE)
            pal.paste(CLEAR, mask=big.getchannel("A").point(lambda a: 255 if a < 128 else 0))
            out.append(pal)
        out[0].save(
            path, save_all=True, append_images=out[1:], duration=durations,
            loop=0, transparency=CLEAR, disposal=2, optimize=False,
        )


def build(folder: Path) -> None:
    sheet = Sheet(folder)
    s = sheet.size
    out = folder / "gifs"
    out.mkdir(exist_ok=True)

    for gif, anim in (("sleep", "idle"), ("yawn", "wake")):
        frames = sheet.frames(anim)
        sheet.save(frames, [sheet.ms(anim)] * len(frames), out / f"{gif}.gif")

    idle = Sheet(folder, "idle")
    for gif, anim in (("lick", "lick_paw"), ("wash", "wash_face"), ("scratch", "scratch"), ("bat", "bat"), ("meow", "meow"), ("roll", "roll")):
        frames = idle.frames(anim)
        idle.save(frames, [idle.ms(anim)] * len(frames), out / f"{gif}.gif")

    # A run across an empty strip, entering and leaving off the edges.
    width, step = 320, 12
    run = sheet.frames("run")
    crossing = []
    for i, x in enumerate(range(-s, width + 1, step)):
        strip = Image.new("RGBA", (width, s))
        strip.paste(run[i % len(run)], (x, 0))
        crossing.append(strip)
    durations = [sheet.ms("run")] * len(crossing)
    sheet.save(crossing, durations, out / "run_right.gif")
    sheet.save([ImageOps.mirror(c) for c in crossing], durations, out / "run_left.gif")


if __name__ == "__main__":
    build(ROOT / "zaytoon")

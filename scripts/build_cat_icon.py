"""Draws Zaytoon's face, one letter a pixel: the menu bar's picture and the programs' icons. Needs Pillow (dev only)."""
from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
SCALE = 4  # shown at 20 x 18 points, sharp on any screen

INKS = {
    "K": "24100a", "D": "7a3a1a", "O": "cc7c30", "L": "e6a452", "P": "ee9f80",
    "C": "fde4b8", "G": "7cc62c", "B": "120806", "N": "b4523e",
}
# The left half; the right one mirrors it.
FACE = """
.KK.......
.KOK......
.KPOK.....
.KPPOKKKKK
.KPPODODOO
.KPOODODOD
KOOOOODOOD
KDOOOOOOOL
KOOKKKKOOL
KDKGGBGKOL
KOKGGBGKLL
KDOLGGGOLL
KOOLLCCCNN
.KDLCCCCCN
.KOCCCCCCK
..KOCCCKKC
...KKCCCCC
.....KKKKK
""".split()


def draw() -> Image.Image:
    rows = [half + half[::-1] for half in FACE]
    face = Image.new("RGBA", (len(rows[0]), len(rows)))
    for y, row in enumerate(rows):
        for x, ink in enumerate(row):
            if ink != ".":
                face.putpixel((x, y), (*bytes.fromhex(INKS[ink]), 255))
    return face


if __name__ == "__main__":
    face = draw()
    menu = face.resize((face.width * SCALE, face.height * SCALE), Image.Resampling.NEAREST)
    menu.save(ROOT / "assets" / "cat" / "zaytoon" / "icon.png")

    # The programs' own icons: the face alone for Windows, on a tile for the Mac.
    sizes = [16, 20, 24, 32, 48, 64, 128, 256]
    pictures = []
    for size in sizes:
        k = max(1, size // face.width)
        big = face.resize((face.width * k, face.height * k), Image.Resampling.NEAREST)
        if big.width > size:
            big = face.resize((size, round(size * face.height / face.width)), Image.Resampling.LANCZOS)
        square = Image.new("RGBA", (size, size))
        square.alpha_composite(big, ((size - big.width) // 2, (size - big.height) // 2))
        pictures.append(square)
    pictures[-1].save(ROOT / "overlay" / "windows" / "Zaytoon.ico", sizes=[(s, s) for s in sizes], append_images=pictures[:-1])

    tile = Image.new("RGBA", (1024, 1024))
    ImageDraw.Draw(tile).rounded_rectangle((100, 100, 923, 923), 185, fill="#2f5d73")
    big = face.resize((face.width * 32, face.height * 32), Image.Resampling.NEAREST)
    tile.alpha_composite(big, ((1024 - big.width) // 2, (1024 - big.height) // 2))
    tile.save(ROOT / "overlay" / "mac" / "icon.png")
    print("built the icons")

#!/usr/bin/env python3
"""Draw the mock Home Assistant's pictures (data/images/): a doorstep camera's
snapshot, a garden, a floor plan and three album covers (for made-up tracks),
simple drawings of the fictional home.

    python scripts/mock_ha/build_images.py      (needs Pillow)
"""

import pathlib

from PIL import Image, ImageDraw, ImageFont

OUT = pathlib.Path(__file__).parent / "data" / "images"


def font(size):
    return ImageFont.load_default(size=size)


def gradient(draw, box, top, bottom):
    x0, y0, x1, y1 = box
    for y in range(y0, y1):
        f = (y - y0) / max(1, y1 - y0 - 1)
        draw.line([(x0, y), (x1, y)], fill=tuple(round(a + (b - a) * f) for a, b in zip(top, bottom)))


def front_door():
    """A doorstep camera's view: the door, a lamp, a plant and the time stamp."""
    w, h = 640, 360
    img = Image.new("RGB", (w, h))
    d = ImageDraw.Draw(img)
    d.rectangle([0, 0, w, h], fill=(196, 178, 152))  # the wall
    for y in range(0, 290, 24):  # bricks
        offset = 0 if (y // 24) % 2 else 30
        d.line([(0, y), (w, y)], fill=(170, 150, 126))
        for x in range(offset, w, 60):
            d.line([(x, y), (x, y + 24)], fill=(170, 150, 126))
    gradient(d, (0, 290, w, h), (150, 150, 150), (110, 110, 110))  # the steps
    d.rectangle([0, 290, w, 296], fill=(90, 90, 90))
    d.rectangle([230, 60, 410, 292], fill=(70, 50, 40))  # the frame
    d.rectangle([242, 72, 398, 292], fill=(52, 82, 120))  # the door
    for y0 in (90, 190):
        d.rectangle([258, y0, 382, y0 + 80], outline=(36, 60, 92), width=4)
    d.ellipse([372, 182, 386, 196], fill=(212, 180, 90))  # the handle
    d.rectangle([450, 120, 474, 160], fill=(40, 40, 40))  # the lamp
    d.rectangle([454, 126, 470, 154], fill=(250, 232, 170))
    d.rounded_rectangle([110, 230, 170, 292], radius=6, fill=(160, 80, 50))  # the plant
    for cx, cy, r in ((140, 200, 34), (118, 214, 22), (162, 212, 24), (140, 176, 20)):
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(70, 120, 60))
    d.rectangle([500, 266, 600, 292], fill=(120, 96, 60))  # the doormat
    d.rectangle([8, 8, 220, 34], fill=(0, 0, 0))
    d.text((14, 11), "FRONT DOOR  10:17", font=font(18), fill=(255, 255, 255))
    img.save(OUT / "front_door.jpg", quality=82)


def garden():
    """The garden: sky, sun, trees, a fence and a path over the lawn."""
    w, h = 800, 400
    img = Image.new("RGB", (w, h))
    d = ImageDraw.Draw(img)
    gradient(d, (0, 0, w, 230), (120, 170, 220), (210, 230, 245))
    d.ellipse([620, 40, 700, 120], fill=(250, 220, 120))
    gradient(d, (0, 230, w, h), (110, 170, 90), (70, 130, 60))
    for x in range(0, w, 26):  # the fence
        d.rectangle([x, 190, x + 16, 240], fill=(235, 225, 205))
    d.rectangle([0, 205, w, 212], fill=(220, 208, 186))
    for cx, cy, r in ((120, 150, 70), (250, 170, 52), (560, 160, 64)):  # trees
        d.rectangle([cx - 8, cy + r - 20, cx + 8, cy + r + 50], fill=(100, 70, 40))
        d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(60, 110, 55))
    d.polygon([(370, h), (430, h), (415, 240), (395, 240)], fill=(200, 190, 160))  # the path
    for cx, cy in ((300, 330), (330, 350), (520, 320), (560, 345), (600, 330)):  # flowers
        d.ellipse([cx - 9, cy - 9, cx + 9, cy + 9], fill=(230, 120, 140))
        d.ellipse([cx - 3, cy - 3, cx + 3, cy + 3], fill=(250, 230, 120))
    img.save(OUT / "garden.jpg", quality=82)


def floorplan():
    """The floor plan: rooms with their names, on a transparent background."""
    w, h = 800, 450
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    rooms = [
        ("Living room", (20, 20, 420, 270)),
        ("Kitchen", (420, 20, 780, 200)),
        ("Hall", (420, 200, 560, 430)),
        ("Bathroom", (560, 200, 780, 430)),
        ("Bedroom", (20, 270, 420, 430)),
    ]
    for name, box in rooms:
        d.rectangle(box, fill=(245, 245, 245, 255), outline=(40, 40, 40, 255), width=6)
    for name, (x0, y0, x1, y1) in rooms:
        d.text(((x0 + x1) / 2, (y0 + y1) / 2), name, font=font(26), fill=(40, 40, 40, 255), anchor="mm")
    for box in ((200, 264, 260, 276), (414, 300, 426, 360), (554, 300, 566, 360), (470, 194, 530, 206)):  # doors
        d.rectangle(box, fill=(245, 245, 245, 255))
    img.save(OUT / "floorplan.png")


def album_covers():
    """Album covers for the speaker's made-up playlist: simple shapes."""
    size = 400
    covers = [
        ((40, 60, 90), (240, 170, 80), "circles"),
        ((200, 90, 70), (250, 230, 200), "stripes"),
        ((40, 110, 90), (220, 240, 210), "triangles"),
    ]
    for i, (back, front, kind) in enumerate(covers, start=1):
        img = Image.new("RGB", (size, size))
        d = ImageDraw.Draw(img)
        gradient(d, (0, 0, size, size), back, tuple(max(0, c - 40) for c in back))
        if kind == "circles":
            for r in (170, 120, 70):
                d.ellipse([200 - r, 200 - r, 200 + r, 200 + r], outline=front, width=14)
        elif kind == "stripes":
            for y in range(40, size, 60):
                d.rectangle([0, y, size, y + 26], fill=front)
        else:
            d.polygon([(200, 50), (350, 330), (50, 330)], fill=front)
            d.polygon([(200, 150), (280, 300), (120, 300)], fill=back)
        img.save(OUT / f"album_{i}.jpg", quality=82)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    front_door()
    garden()
    floorplan()
    album_covers()
    print("Wrote", ", ".join(sorted(p.name for p in OUT.iterdir())))

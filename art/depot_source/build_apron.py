"""Paint the workshop slab and the surrounding service yard as one surface."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter


WIDTH, HEIGHT = 2048, 1536
MIN_X, MIN_Z = -14.0, -12.0
EXTENT_X, EXTENT_Z = 44.0, 34.0
RNG = np.random.default_rng(94)


def field(columns, rows):
    samples = RNG.integers(0, 256, (rows, columns), dtype=np.uint8)
    return np.asarray(Image.fromarray(samples).resize((WIDTH, HEIGHT), Image.Resampling.BICUBIC),
                      dtype=np.float32) / 255


def px(x, z):
    return (round((x - MIN_X) / EXTENT_X * WIDTH), round((z - MIN_Z) / EXTENT_Z * HEIGHT))


def terrain():
    z, x = np.ogrid[:HEIGHT, :WIDTH]
    z = z.astype(np.float32) * EXTENT_Z / HEIGHT + MIN_Z
    x = x.astype(np.float32) * EXTENT_X / WIDTH + MIN_X
    broad = field(18, 15)
    middle = field(88, 69)
    grain = field(440, 338)
    grit = RNG.random((HEIGHT, WIDTH), dtype=np.float32)
    relief = (broad-.5)*30 + (middle-.5)*28 + (grain-.5)*25 + (grit-.5)*15

    # Asphalt runs along the front of the buildings and breaks up into dusty margins.
    band_center = 11.7 + (x - 7)*.13
    broken_edge = np.abs(z - band_center) - 1.8 + 1.5*(broad-.5) + .62*(middle-.5)
    asphalt = np.clip(.56 - broken_edge*.68, 0, 1)
    colors = np.array([155, 139, 116], dtype=np.float32) + relief[..., None]
    tar = np.array([100, 97, 89], dtype=np.float32) + relief[..., None]*.71
    colors = colors*(1-asphalt[..., None]) + tar*asphalt[..., None]

    # The workshop was poured as a separate slab and has darkened around machinery.
    shop = (x >= 13.62) & (x <= 20.02) & (z >= .82) & (z <= 8.82)
    slab = np.array([118, 117, 109], dtype=np.float32) + relief[..., None]*.69
    colors = np.where(shop[..., None], slab, colors)
    for sx, sz, rx, rz, soot in [(14.8,6.3,2.2,1.1,36), (17.1,2.2,1.7,.8,29),
                                 (6.2,1.9,6.3,.65,38), (11.9,9.1,2.0,.7,18)]:
        falloff = np.exp(-((x-sx)/rx)**2-((z-sz)/rz)**2)
        colors -= (soot*falloff*(.64+.36*middle))[..., None]
    return Image.fromarray(np.uint8(np.clip(colors, 0, 255)))


def paint_repairs(im):
    joints = Image.new("RGBA", im.size)
    pen = ImageDraw.Draw(joints)
    for z in [2.42, 5.63]:
        path = [px(13.63,z), px(19.99,z+.035)]
        pen.line(path, fill=(58,57,50,143), width=2)
        pen.line([(x,y+2) for x,y in path], fill=(190,179,154,87), width=1)
    for sx, sz, heading, reach in [(1.4,6.3,1.2,31), (5.7,12.2,2.7,36),
                                    (9.4,8.5,.2,18), (17.5,6.9,-.6,18),
                                    (-3.6,13.4,.25,40), (20.1,10.6,2.5,20)]:
        x,z = px(sx,sz)
        line = [(x,z)]
        for _ in range(reach):
            heading += RNG.uniform(-.52,.52)
            x += np.cos(heading)*RNG.uniform(3,7)
            z += np.sin(heading)*RNG.uniform(3,7)
            line.append((x,z))
        pen.line([(x+1,z+1) for x,z in line], fill=(192,178,148,99), width=2)
        pen.line(line, fill=(66,60,53,135), width=2)
    return Image.alpha_composite(im.convert("RGBA"), joints.filter(ImageFilter.GaussianBlur(.35))).convert("RGB")


if __name__ == "__main__":
    output = Path(__file__).resolve().parents[1] / "depot_apron.jpg"
    paint_repairs(terrain()).save(output, quality=89, subsampling=0, optimize=True)

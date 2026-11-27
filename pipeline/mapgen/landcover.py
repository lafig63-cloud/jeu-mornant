"""Texture du sol, carte des classes de sol (pour le shader), mini-carte et arbres.

classes.png (lu par le shader du terrain, filtrage "plus proche") :
  R = classe de sol (voir C_*), G = orientation des rangs (0..255 -> 0..pi), B = variante (0..255)
"""
import hashlib
import math

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from .features import LANDUSE_COLORS

# classes de sol
C_MEADOW, C_LAWN, C_FIELD, C_VINE, C_ORCHARD, C_FOREST, C_GRAVEL, C_PAVED, C_ASPHALT, C_WATER, \
    C_PITCH, C_SOIL, C_URBAN, C_BUILDING = range(14)
SOIL_CLASS = {"meadow": C_MEADOW, "grass": C_MEADOW, "farmland": C_FIELD, "vineyard": C_VINE,
              "orchard": C_ORCHARD, "allotments": C_FIELD, "forest": C_FOREST, "shrub": C_MEADOW,
              "wetland": C_MEADOW, "barren": C_SOIL, "urban": C_URBAN, "residential": C_URBAN,
              "industrial": C_GRAVEL, "commercial": C_PAVED, "farmyard": C_GRAVEL, "park": C_LAWN,
              "pitch": C_PITCH, "playground": C_GRAVEL, "cemetery": C_GRAVEL, "school": C_PAVED,
              "plaza": C_PAVED, "parking": C_ASPHALT, "quarry": C_SOIL, "construction": C_SOIL,
              "greenhouse": C_PAVED}
ROWS = {C_FIELD, C_VINE, C_ORCHARD, C_LAWN, C_PITCH}

# classes pour le placement des arbres
T_NONE, T_FOREST, T_GARDEN, T_BLOCK, T_ORCHARD, T_PARK = 0, 1, 2, 3, 4, 5
TREE_CLASS = {"forest": T_FOREST, "residential": T_GARDEN, "orchard": T_ORCHARD,
              "park": T_PARK, "cemetery": T_PARK, "shrub": T_PARK, "urban": T_GARDEN}
BASE = (130, 158, 82)
ROAD_TEX = {"road": (88, 88, 90), "paved": (150, 146, 140), "track": (150, 134, 108), "path": (160, 148, 124)}


class Raster:
    def __init__(self, x0, z0, x1, z1, px):
        self.x0, self.z0, self.px = x0, z0, px
        self.w = int(round((x1 - x0) / px))
        self.h = int(round((z1 - z0) / px))
        self.x1, self.z1 = x0 + self.w * px, z0 + self.h * px

    def to_px(self, coords):
        c = np.asarray(coords)
        return [((x - self.x0) / self.px, (z - self.z0) / self.px) for x, z in c[:, :2]]


def _jitter(color, key, amount=10):
    h = hashlib.md5(str(key).encode()).digest()
    return tuple(int(np.clip(c + (h[i] / 255.0 - 0.5) * 2 * amount, 0, 255)) for i, c in enumerate(color))


def _seed(key):
    return hashlib.md5(str(key).encode()).digest()[3]


def _angle(poly):
    c = np.asarray(poly.minimum_rotated_rectangle.exterior.coords)[:4]
    e1, e2 = c[1] - c[0], c[2] - c[1]
    e = e1 if np.hypot(*e1) >= np.hypot(*e2) else e2
    a = math.atan2(e[1], e[0]) % math.pi
    return int(a / math.pi * 255) % 256


class Painter:
    def __init__(self, R):
        self.R = R
        self.img = Image.new("RGB", (R.w, R.h), BASE)
        self.cls = Image.new("RGB", (R.w, R.h), (C_MEADOW, 0, 0))
        self.tree = Image.new("L", (R.w, R.h), T_NONE)
        self.d = ImageDraw.Draw(self.img)
        self.dc = ImageDraw.Draw(self.cls)
        self.dt = ImageDraw.Draw(self.tree)

    def poly(self, poly, color=None, cls=None, tree=None, holes=True):
        if poly.is_empty:
            return
        for p in getattr(poly, "geoms", [poly]):
            if not hasattr(p, "exterior"):
                continue
            ext = self.R.to_px(p.exterior.coords)
            if color is not None:
                self.d.polygon(ext, fill=color)
            if cls is not None:
                self.dc.polygon(ext, fill=cls)
            if tree is not None:
                self.dt.polygon(ext, fill=tree)
            if holes:
                for h in p.interiors:
                    hp = self.R.to_px(h.coords)
                    if color is not None:
                        self.d.polygon(hp, fill=BASE)
                    if cls is not None:
                        self.dc.polygon(hp, fill=(C_MEADOW, 0, 0))
                    if tree is not None:
                        self.dt.polygon(hp, fill=T_NONE)

    def line(self, line, width_m, color=None, cls=None, tree=None):
        pts = self.R.to_px(line.coords)
        w = max(int(round(width_m / self.R.px)), 1)
        if color is not None:
            self.d.line(pts, fill=color, width=w, joint="curve")
        if cls is not None:
            self.dc.line(pts, fill=cls, width=w, joint="curve")
        if tree is not None:
            self.dt.line(pts, fill=tree, width=w + 2)


def paint(R, data, extra):
    P = Painter(R)
    for lu in sorted(data["landuse"], key=lambda l: LANDUSE_COLORS[l["kind"]][1]):
        k = lu["kind"]
        jit = 14 if k in ("farmland", "meadow", "vineyard", "orchard") else 5
        b = lu["xz"].bounds
        col = _jitter(LANDUSE_COLORS[k][0], (k, round(b[0]), round(b[1])), jit)
        c = SOIL_CLASS.get(k, C_MEADOW)
        P.poly(lu["xz"], col, (c, _angle(lu["xz"]) if c in ROWS else 0, _seed(b)), TREE_CLASS.get(k, T_NONE))
    # jardins : pelouse tondue
    for lot, bld, dense in extra["lots"]:
        if dense:
            P.poly(lot, (150, 146, 132), (C_PAVED, 0, _seed(lot.bounds)), T_BLOCK)
        else:
            P.poly(lot, _jitter((112, 156, 70), lot.bounds, 8), (C_LAWN, _angle(lot), _seed(lot.bounds)), T_GARDEN)
    for yard, bld in extra["yards"]:
        P.poly(yard, (140, 138, 130), (C_GRAVEL, 0, 0), T_BLOCK)
    # terrasses / cours gravillonnees autour des maisons
    for lot, bld, dense in extra["lots"]:
        if not dense:
            apron = bld["xz"].buffer(2.2, join_style="mitre").intersection(lot)
            gravel = _seed(bld["xz"].bounds) < 128
            P.poly(apron, (176, 164, 140) if gravel else (164, 158, 150),
                   (C_GRAVEL if gravel else C_PAVED, 0, 0), T_BLOCK)
    for dw in extra["driveways"]:
        gravel = _seed(dw.bounds) < 140
        P.line(dw, 3.0, (178, 166, 142) if gravel else (120, 120, 122), (C_GRAVEL if gravel else C_ASPHALT, 0, 0), T_BLOCK)
    for w in data["water"]:
        P.poly(w["xz"], (70, 120, 160) if w["kind"] == "water" else (90, 170, 200), (C_WATER, 0, 0), T_BLOCK)
    for ww in data["waterways"]:
        P.line(ww["xz"], ww["width"] + 2, (70, 120, 160), (C_WATER, 0, 0), T_BLOCK)
    if not extra["sidewalks"].is_empty:
        P.poly(extra["sidewalks"], (150, 148, 144), (C_PAVED, 0, 0), T_BLOCK)
    for r in sorted(data["roads"], key=lambda r: r["w"]):
        if r["tunnel"]:
            continue
        m = r["material"]
        cls = C_ASPHALT if m == "road" else (C_PAVED if m == "paved" else C_SOIL)
        P.line(r["xz"], r["w"], ROAD_TEX[m], (cls, 0, 0), T_BLOCK)
    for rl in data["railways"]:
        P.line(rl["xz"], 4, (120, 112, 104), (C_GRAVEL, 0, 0), T_BLOCK)
    for b in data["buildings"]:
        if hasattr(b["xz"], "exterior"):
            P.poly(b["xz"], (120, 112, 104), (C_BUILDING, 0, 0), T_BLOCK, holes=False)
    tcls = np.asarray(P.tree).copy()
    block = (tcls == T_BLOCK).astype(np.uint8) * 255
    block = np.asarray(Image.fromarray(block).filter(ImageFilter.MaxFilter(5))) > 0
    tcls[block] = T_BLOCK
    a = np.asarray(P.img).astype(np.float32)
    rng = np.random.default_rng(42)
    a = np.clip(a + rng.normal(0, 4.0, (R.h, R.w, 1)).astype(np.float32), 0, 255).astype(np.uint8)
    return Image.fromarray(a), P.cls, tcls


def minimap(img, terrain, R, data, extra):
    scale = 2
    small = img.resize((R.w // scale, R.h // scale), Image.LANCZOS)
    g = terrain.g
    gy, gx = np.gradient(terrain.H, g.s)
    shade = np.clip(0.75 + (-gx * 0.7 + -gy * 0.7) * 0.9, 0.45, 1.25)
    sh = Image.fromarray((np.clip(shade / 1.25, 0, 1) * 255).astype(np.uint8)).resize(small.size, Image.BILINEAR)
    a = np.asarray(small).astype(np.float32) * (np.asarray(sh).astype(np.float32)[..., None] / 255.0 * 1.25)
    out = Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))
    d = ImageDraw.Draw(out)
    px = R.px * scale

    def tp(coords):
        c = np.asarray(coords)
        return [((x - R.x0) / px, (z - R.z0) / px) for x, z in c[:, :2]]
    for r in sorted(data["roads"], key=lambda r: r["w"]):
        if r["material"] in ("path",) or r["tunnel"]:
            continue
        col = (255, 214, 120) if r["w"] >= 6.5 else ((235, 235, 230) if r["material"] in ("road", "paved") else (200, 180, 140))
        d.line(tp(r["xz"].coords), fill=col, width=max(int(round(r["w"] / px)) + 1, 2), joint="curve")
    for b in data["buildings"]:
        if hasattr(b["xz"], "exterior"):
            d.polygon(tp(b["xz"].exterior.coords), fill=(150, 130, 120))
    return out


def tree_points(R, tcls, data, frame):
    """Renvoie une liste (x, z, type, echelle, couleur)."""
    rng = np.random.default_rng(7)
    out = []
    greens = np.array([[0.30, 0.45, 0.20], [0.36, 0.50, 0.22], [0.26, 0.40, 0.18], [0.40, 0.52, 0.25]])

    def col(typ):
        c = greens[rng.integers(0, len(greens))] * rng.uniform(0.85, 1.15)
        return tuple(c * np.array([0.75, 0.9, 0.85])) if typ == 1 else tuple(c)

    def scatter(spacing, cls_id, keep, conifer_p, scale_rng):
        xs = np.arange(R.x0 + spacing / 2, R.x1, spacing)
        zs = np.arange(R.z0 + spacing / 2, R.z1, spacing)
        X, Z = np.meshgrid(xs, zs)
        X = (X + rng.uniform(-0.4, 0.4, X.shape) * spacing).ravel()
        Z = (Z + rng.uniform(-0.4, 0.4, Z.shape) * spacing).ravel()
        ci = np.clip(((X - R.x0) / R.px).astype(int), 0, R.w - 1)
        cj = np.clip(((Z - R.z0) / R.px).astype(int), 0, R.h - 1)
        m = (tcls[cj, ci] == cls_id) & (rng.random(X.shape) < keep)
        for x, z in zip(X[m], Z[m]):
            typ = 1 if rng.random() < conifer_p else 0
            out.append((x, z, typ, rng.uniform(*scale_rng), col(typ)))

    scatter(6.5, T_FOREST, 0.92, 0.28, (0.8, 1.35))
    scatter(13.0, T_GARDEN, 0.28, 0.2, (0.5, 1.0))
    scatter(5.0, T_ORCHARD, 0.95, 0.0, (0.35, 0.5))
    scatter(18.0, T_PARK, 0.5, 0.0, (0.7, 1.2))
    for lon, lat in data.get("trees", []):
        x, z = frame.lonlat_to_xz(lon, lat)
        if R.x0 <= x < R.x1 and R.z0 <= z < R.z1:
            out.append((x, z, 0, rng.uniform(0.8, 1.2), col(0)))
    return out

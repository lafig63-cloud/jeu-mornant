"""LiDAR HD de l'IGN (Licence Ouverte Etalab 2.0) : hauteur de tout ce qui depasse du sol.

On recupere le modele numerique de surface (MNS : sol + arbres + toits) et le modele de terrain
(MNT : sol nu), via le WMS-Raster de la Geoplateforme. MNS - MNT = hauteur de la vegetation et
des batiments, a 2 m pres. On s'en sert pour placer les VRAIS arbres (position et taille) au lieu
d'en semer au hasard dans les zones vertes.
Le service n'est joignable que depuis GitHub / le PC de Tom : en cas d'echec, renvoie None.
"""
import os
import re

import numpy as np
import requests
from PIL import Image, ImageDraw

from .elevation import _decode_bil

WMS = "https://data.geopf.fr/wms-r/wms"
UA = {"User-Agent": "jeu-monde-ouvert-pipeline/1.0"}
TILE = 1000


def _layers(log):
    """Noms des couches LiDAR HD (MNT / MNS / MNH) annoncees par le service."""
    r = requests.get(WMS, params={"SERVICE": "WMS", "REQUEST": "GetCapabilities", "VERSION": "1.3.0"},
                     headers=UA, timeout=120)
    r.raise_for_status()
    names = re.findall(r"<Name>([^<]+)</Name>", r.text)
    lid = [n for n in names if "LIDAR" in n.upper()]
    log(f"  LiDAR HD : couches disponibles {lid[:12]}")

    def pick(tag):
        c = [n for n in lid if tag in n.upper() and "SHADOW" not in n.upper() and "OMBRA" not in n.upper()]
        c.sort(key=lambda n: (0 if "ELEVATIONGRIDCOVERAGE" in n.upper() else 1, len(n)))
        return c[0] if c else None
    return pick("MNT"), pick("MNS"), pick("MNH")


def _grid(layer, x0, z0, W, H, px, frame, cache_dir, tag):
    out = np.full((H, W), np.nan, np.float32)
    for b in range(0, H, TILE):
        for a in range(0, W, TILE):
            w, h = min(TILE, W - a), min(TILE, H - b)
            e0 = frame.e0 + x0 + a * px
            n1 = frame.n0 - (z0 + b * px)
            bbox = (e0, n1 - h * px, e0 + w * px, n1)
            cache = os.path.join(cache_dir, f"lidar_{tag}_{px}_{bbox[0]:.0f}_{bbox[1]:.0f}_{w}x{h}.bil")
            if os.path.exists(cache):
                raw = open(cache, "rb").read()
            else:
                params = {"SERVICE": "WMS", "VERSION": "1.3.0", "REQUEST": "GetMap", "LAYERS": layer,
                          "STYLES": "", "CRS": "EPSG:2154", "BBOX": ",".join(f"{v:.2f}" for v in bbox),
                          "WIDTH": w, "HEIGHT": h, "FORMAT": "image/x-bil;bits=32"}
                r = requests.get(WMS, params=params, headers=UA, timeout=180)
                r.raise_for_status()
                raw = r.content
                if len(raw) < w * h * 4:
                    raise RuntimeError(f"reponse inattendue pour {layer} : " + raw[:200].decode("utf-8", "replace"))
                open(cache, "wb").write(raw)
            out[b:b + h, a:a + w] = _decode_bil(raw, w, h)
    return out


def canopy(x0, z0, x1, z1, frame, cache_dir, px=2.0, log=print):
    """Renvoie (chm, (x0, z0, px)) : hauteur au-dessus du sol en metres, ou None."""
    os.makedirs(cache_dir, exist_ok=True)
    mnt, mns, mnh = _layers(log)
    W, H = int(round((x1 - x0) / px)), int(round((z1 - z0) / px))
    if mnh:
        chm = _grid(mnh, x0, z0, W, H, px, frame, cache_dir, "mnh")
    elif mnt and mns:
        chm = _grid(mns, x0, z0, W, H, px, frame, cache_dir, "mns") - _grid(mnt, x0, z0, W, H, px, frame, cache_dir, "mnt")
    else:
        raise RuntimeError("couches LiDAR HD introuvables")
    ok = np.isfinite(chm)
    if ok.mean() < 0.3:
        raise RuntimeError(f"LiDAR HD : zone peu couverte ({ok.mean() * 100:.0f} %)")
    chm[~ok] = 0.0
    chm = np.clip(chm, 0.0, 60.0)
    log(f"  LiDAR HD : {W} x {H} mailles de {px:g} m, couverture {ok.mean() * 100:.0f} %")
    return chm, (x0, z0, px)


def trees(chm, ref, buildings, roads_union, rng_seed=11):
    """Vrais arbres : sommets locaux de la canopee (> 3 m), hors batiments et chaussees.
    Renvoie une liste (x, z, type, echelle, couleur) comme landcover.tree_points."""
    x0, z0, px = ref
    H, W = chm.shape
    # masque des batiments et routes (on ne plante pas sur un toit)
    mask = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(mask)

    def draw(poly, grow):
        for p in getattr(poly.buffer(grow), "geoms", [poly.buffer(grow)]):
            if p.is_empty:
                continue
            c = [((x - x0) / px, (z - z0) / px) for x, z in np.asarray(p.exterior.coords)]
            if len(c) >= 3:
                d.polygon(c, fill=255)
    for b in buildings:
        draw(b["xz"], 1.5)
    if roads_union is not None and not roads_union.is_empty:
        draw(roads_union, 0.5)
    blocked = np.asarray(mask) > 0
    # sommets : maximum local sur une fenetre de 7 x 7 mailles (~14 m) parmi les points > 3 m
    p = np.pad(chm, 3, mode="constant")
    mx = chm.copy()
    for dj in range(-3, 4):
        for di in range(-3, 4):
            mx = np.maximum(mx, p[3 + dj:3 + dj + H, 3 + di:3 + di + W])
    top = (chm >= mx - 1e-3) & (chm > 3.0) & ~blocked
    # en foret dense, on complete avec des sommets plus serres (fenetre 3 x 3)
    mx3 = chm.copy()
    for dj in (-1, 0, 1):
        for di in (-1, 0, 1):
            mx3 = np.maximum(mx3, p[3 + dj:3 + dj + H, 3 + di:3 + di + W])
    top3 = (chm >= mx3 - 1e-3) & (chm > 6.0) & ~blocked
    top3 &= np.random.default_rng(rng_seed).random(chm.shape) < 0.5
    jj, ii = np.nonzero(top | top3)
    rng = np.random.default_rng(rng_seed)
    greens = np.array([[0.30, 0.45, 0.20], [0.36, 0.50, 0.22], [0.26, 0.40, 0.18], [0.40, 0.52, 0.25]])
    out = []
    for j, i in zip(jj, ii):
        h = float(chm[j, i])
        x = x0 + (i + 0.5 + rng.uniform(-0.3, 0.3)) * px
        z = z0 + (j + 0.5 + rng.uniform(-0.3, 0.3)) * px
        typ = 1 if (h > 14 and rng.random() < 0.25) else 0
        s = float(np.clip(h / (9.3 if typ == 1 else 7.0), 0.35, 2.5))   # hauteur des modeles a l'echelle 1
        c = greens[rng.integers(0, len(greens))] * rng.uniform(0.85, 1.15)
        if typ == 1:
            c = c * np.array([0.75, 0.9, 0.85])
        out.append((x, z, typ, s, tuple(c)))
    return out

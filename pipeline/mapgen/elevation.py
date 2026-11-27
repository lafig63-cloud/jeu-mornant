"""Relief (altitude) sur une grille reguliere du repere du jeu.

Sources :
  - "ign"      : IGN RGE ALTI (1 m a 5 m), via le service WMS-Raster de la Geoplateforme.
                 Licence Ouverte Etalab 2.0. C'est la source la plus precise.
  - "terrarium": tuiles d'altitude AWS Terrain Tiles (~10-30 m en France).
                 Solution de secours si le service IGN n'est pas joignable.
"""
import io
import math
import os

import numpy as np
import requests
from PIL import Image
from pyproj import Transformer

_l93_to_wgs = Transformer.from_crs("EPSG:2154", "EPSG:4326", always_xy=True)
UA = {"User-Agent": "jeu-monde-ouvert-pipeline/1.0"}


class Grid:
    """Grille de points : x = x0 + i*s (i < nx), z = z0 + j*s (j < nz). H[j, i]."""
    def __init__(self, x0, z0, nx, nz, s):
        self.x0, self.z0, self.nx, self.nz, self.s = x0, z0, nx, nz, s

    @property
    def x1(self):
        return self.x0 + (self.nx - 1) * self.s

    @property
    def z1(self):
        return self.z0 + (self.nz - 1) * self.s

    def to_meta(self):
        return {"x0": self.x0, "z0": self.z0, "nx": self.nx, "nz": self.nz, "spacing": self.s}


def _fill_nan_simple(h):
    """Remplit les trous en propageant les voisins (sans scipy)."""
    h = h.copy()
    for _ in range(200):
        m = np.isnan(h)
        if not m.any():
            break
        p = np.pad(h, 1, mode="edge")
        neigh = np.stack([p[:-2, 1:-1], p[2:, 1:-1], p[1:-1, :-2], p[1:-1, 2:]])
        with np.errstate(all="ignore"):
            mean = np.nanmean(neigh, axis=0)
        h[m] = mean[m]
    h[np.isnan(h)] = np.nanmean(h) if not np.isnan(h).all() else 0.0
    return h


def blur(h, passes=1):
    for _ in range(passes):
        p = np.pad(h, 1, mode="edge")
        h = (p[:-2, 1:-1] + p[2:, 1:-1] + p[1:-1, :-2] + p[1:-1, 2:] + 4 * p[1:-1, 1:-1]) / 8.0
    return h


# ---------------------------------------------------------------- IGN -------
IGN_WMS = "https://data.geopf.fr/wms-r/wms"
IGN_LAYER = "ELEVATION.ELEVATIONGRIDCOVERAGE.HIGHRES"


def _decode_bil(raw, w, h):
    best = None
    for dt in ("<f4", ">f4"):
        a = np.frombuffer(raw, dtype=dt, count=w * h).astype(np.float64).reshape(h, w)
        ok = a[(a > -500) & (a < 5000)]
        score = ok.size
        if best is None or score > best[0]:
            best = (score, a)
    a = best[1].copy()
    a[(a < -500) | (a > 5000)] = np.nan
    return a


def fetch_ign(grid, frame, cache_dir, tile=1000):
    os.makedirs(cache_dir, exist_ok=True)
    H = np.full((grid.nz, grid.nx), np.nan)
    s = grid.s
    for b in range(0, grid.nz, tile):
        for a in range(0, grid.nx, tile):
            W, Hh = min(tile, grid.nx - a), min(tile, grid.nz - b)
            emin = frame.e0 + grid.x0 + a * s - s / 2
            nmax = frame.n0 - (grid.z0 + b * s) + s / 2
            bbox = (emin, nmax - Hh * s, emin + W * s, nmax)
            cache = os.path.join(cache_dir, f"ign_{s}_{bbox[0]:.0f}_{bbox[1]:.0f}_{W}x{Hh}.bil")
            if os.path.exists(cache):
                raw = open(cache, "rb").read()
            else:
                params = {"SERVICE": "WMS", "VERSION": "1.3.0", "REQUEST": "GetMap",
                          "LAYERS": IGN_LAYER, "STYLES": "", "CRS": "EPSG:2154",
                          "BBOX": ",".join(f"{v:.2f}" for v in bbox),
                          "WIDTH": W, "HEIGHT": Hh, "FORMAT": "image/x-bil;bits=32"}
                print(f"  IGN RGE ALTI : tuile {a},{b} ({W}x{Hh})", flush=True)
                r = requests.get(IGN_WMS, params=params, headers=UA, timeout=120)
                r.raise_for_status()
                raw = r.content
                if len(raw) < W * Hh * 4:
                    raise RuntimeError("reponse IGN inattendue : " + raw[:300].decode("utf-8", "replace"))
                open(cache, "wb").write(raw)
            H[b:b + Hh, a:a + W] = _decode_bil(raw, W, Hh)
    return _fill_nan_simple(H)


# ----------------------------------------------------------- Terrarium -------
TERRARIUM = "https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"


def _merc(lon, lat, z):
    n = 2 ** z
    x = (lon + 180.0) / 360.0 * n * 256
    lat_r = np.radians(lat)
    y = (1.0 - np.log(np.tan(lat_r) + 1 / np.cos(lat_r)) / math.pi) / 2.0 * n * 256
    return x, y


def fetch_terrarium(grid, frame, cache_dir):
    os.makedirs(cache_dir, exist_ok=True)
    # zoom adapte a la resolution voulue
    z = 14 if grid.s <= 8 else (13 if grid.s <= 16 else 11)
    xs = grid.x0 + np.arange(grid.nx) * grid.s
    zs = grid.z0 + np.arange(grid.nz) * grid.s
    X, Z = np.meshgrid(xs, zs)
    lon, lat = _l93_to_wgs.transform(X + frame.e0, -Z + frame.n0)
    px, py = _merc(lon, lat, z)
    tx0, tx1 = int(px.min() // 256), int(px.max() // 256)
    ty0, ty1 = int(py.min() // 256), int(py.max() // 256)
    mosaic = np.zeros(((ty1 - ty0 + 1) * 256, (tx1 - tx0 + 1) * 256))
    for ty in range(ty0, ty1 + 1):
        for tx in range(tx0, tx1 + 1):
            cache = os.path.join(cache_dir, f"terrarium_{z}_{tx}_{ty}.png")
            if not os.path.exists(cache):
                r = requests.get(TERRARIUM.format(z=z, x=tx, y=ty), headers=UA, timeout=60)
                r.raise_for_status()
                open(cache, "wb").write(r.content)
            im = np.asarray(Image.open(cache).convert("RGB")).astype(np.float64)
            h = im[..., 0] * 256 + im[..., 1] + im[..., 2] / 256 - 32768
            mosaic[(ty - ty0) * 256:(ty - ty0 + 1) * 256, (tx - tx0) * 256:(tx - tx0 + 1) * 256] = h
    # interpolation bilineaire
    fx, fy = px - tx0 * 256 - 0.5, py - ty0 * 256 - 0.5
    ix, iy = np.clip(np.floor(fx).astype(int), 0, mosaic.shape[1] - 2), np.clip(np.floor(fy).astype(int), 0, mosaic.shape[0] - 2)
    ax, ay = np.clip(fx - ix, 0, 1), np.clip(fy - iy, 0, 1)
    m = mosaic
    H = (m[iy, ix] * (1 - ax) * (1 - ay) + m[iy, ix + 1] * ax * (1 - ay) +
         m[iy + 1, ix] * (1 - ax) * ay + m[iy + 1, ix + 1] * ax * ay)
    # Les tuiles sont plus grossieres que notre grille : on lisse les "marches"
    return blur(H, passes=3 if grid.s <= 8 else 1)


def fetch(grid, frame, cache_dir, source="ign"):
    if source == "ign":
        try:
            return fetch_ign(grid, frame, cache_dir), "IGN RGE ALTI"
        except Exception as e:
            print(f"  !! IGN indisponible ({e}). Repli sur AWS Terrain Tiles.")
    return fetch_terrarium(grid, frame, cache_dir), "AWS Terrain Tiles"

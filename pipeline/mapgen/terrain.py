"""Terrain : echantillonnage, aplanissement sous les routes, creusement de l'eau, maillages."""
import numpy as np
from shapely.geometry import Polygon

from .features import ROAD_STYLE
from .glb import MeshBuilder


class Terrain:
    def __init__(self, grid, H):
        self.g = grid
        self.H = H.astype(np.float64)
        self.H0 = self.H.copy()   # relief d'origine (avant terrassements)

    def H0_sample(self, x, z):
        return self.sample(x, z, self.H0)

    # Interpolation identique a la triangulation du maillage (diagonale b-c)
    def sample(self, x, z, H=None):
        g = self.g
        fx = (np.asarray(x, np.float64) - g.x0) / g.s
        fz = (np.asarray(z, np.float64) - g.z0) / g.s
        i = np.clip(np.floor(fx).astype(int), 0, g.nx - 2)
        j = np.clip(np.floor(fz).astype(int), 0, g.nz - 2)
        u = np.clip(fx - i, 0, 1)
        v = np.clip(fz - j, 0, 1)
        if H is None:
            H = self.H
        a, b, c, d = H[j, i], H[j, i + 1], H[j + 1, i], H[j + 1, i + 1]
        lower = (u + v) <= 1
        h1 = a + (b - a) * u + (c - a) * v
        h2 = d + (c - d) * (1 - u) + (b - d) * (1 - v)
        return np.where(lower, h1, h2)

    def _cells_in(self, minx, minz, maxx, maxz):
        g = self.g
        i0 = max(int(np.floor((minx - g.x0) / g.s)), 0)
        i1 = min(int(np.ceil((maxx - g.x0) / g.s)), g.nx - 1)
        j0 = max(int(np.floor((minz - g.z0) / g.s)), 0)
        j1 = min(int(np.ceil((maxz - g.z0) / g.s)), g.nz - 1)
        return i0, i1, j0, j1

    # ------------------------------------------------------------------
    def flatten_roads(self, roads, blend=7.0):
        """Rend la chaussee plate en travers et lisse en long, comme une vraie route."""
        g = self.g
        W = np.zeros_like(self.H)        # poids de la route la plus forte
        R = np.zeros_like(self.H)        # altitude de cette route
        P = np.full(self.H.shape, -1)    # rang
        todo = [r for r in roads if not (r["bridge"] or r["tunnel"])]
        for road in todo:   # profils calcules sur le relief d'origine
            road["profile"] = road_profile(self, road["xz"])
        for road in sorted(todo, key=lambda r: ROAD_STYLE[r["kind"]][1]):
            pts, hs = road["profile"]
            half = road["w"] / 2 + road.get("flat_extra", 0.0)
            rank = ROAD_STYLE[road["kind"]][1]
            for k in range(len(pts) - 1):
                p, q = pts[k], pts[k + 1]
                d = q - p
                L2 = float(d @ d)
                if L2 < 1e-6:
                    continue
                r = half + 1.0 + blend
                i0, i1, j0, j1 = self._cells_in(min(p[0], q[0]) - r, min(p[1], q[1]) - r,
                                                max(p[0], q[0]) + r, max(p[1], q[1]) + r)
                if i1 < i0 or j1 < j0:
                    continue
                xs = g.x0 + np.arange(i0, i1 + 1) * g.s
                zs = g.z0 + np.arange(j0, j1 + 1) * g.s
                X, Z = np.meshgrid(xs, zs)
                t = np.clip(((X - p[0]) * d[0] + (Z - p[1]) * d[1]) / L2, 0, 1)
                dist = np.hypot(X - (p[0] + t * d[0]), Z - (p[1] + t * d[1]))
                hr = hs[k] + (hs[k + 1] - hs[k]) * t
                w = np.clip(1 - (dist - half - 1.0) / blend, 0, 1)
                w = w * w * (3 - 2 * w)
                sl = (slice(j0, j1 + 1), slice(i0, i1 + 1))
                better = (w > W[sl]) | ((w >= 0.999) & (rank > P[sl]))
                better &= w > 0
                W[sl] = np.where(better, w, W[sl])
                R[sl] = np.where(better, hr, R[sl])
                P[sl] = np.where(better, rank, P[sl])
        self.H = self.H * (1 - W) + R * W

    def normals(self):
        s = self.g.s
        p = np.pad(self.H, 1, mode="edge")
        dx = (p[1:-1, 2:] - p[1:-1, :-2]) / (2 * s)
        dz = (p[2:, 1:-1] - p[:-2, 1:-1]) / (2 * s)
        n = np.stack([-dx, np.ones_like(dx), -dz], axis=-1)
        return n / np.linalg.norm(n, axis=-1, keepdims=True)


def road_profile(terrain, line, step=4.0, window=24.0):
    """Points de la route tous les `step` m + altitude lissee le long de la route."""
    L = line.length
    n = max(int(np.ceil(L / step)), 1)
    pts = np.array([line.interpolate(L * k / n).coords[0] for k in range(n + 1)])
    h = terrain.sample(pts[:, 0], pts[:, 1])
    k = max(int(window / (L / n) / 2), 1) if n > 2 else 0
    if k > 0:
        # moyenne glissante qui garde les extremites (raccords aux carrefours)
        pad = np.concatenate([np.full(k, h[0]), h, np.full(k, h[-1])])
        ker = np.ones(2 * k + 1) / (2 * k + 1)
        hs = np.convolve(pad, ker, mode="valid")
    else:
        hs = h
    return pts, hs


def grid_mesh(H, N, x0, z0, s, uv_rect, material="terrain", y_offset=0.0):
    """Maillage d'une grille de hauteurs. uv_rect = (ux0, uz0, uw, ud) pour la texture du sol."""
    nz, nx = H.shape
    xs = x0 + np.arange(nx) * s
    zs = z0 + np.arange(nz) * s
    X, Z = np.meshgrid(xs, zs)
    pos = np.stack([X, H + y_offset, Z], axis=-1).reshape(-1, 3)
    ux0, uz0, uw, ud = uv_rect
    uv = np.stack([(X - ux0) / uw, (Z - uz0) / ud], axis=-1).reshape(-1, 2)
    ii, jj = np.meshgrid(np.arange(nx - 1), np.arange(nz - 1))
    a = (jj * nx + ii).ravel()
    b, c, d = a + 1, a + nx, a + nx + 1
    idx = np.stack([a, c, b, b, c, d], axis=-1).ravel()
    mb = MeshBuilder(material, with_uv=True, with_color=False)
    mb.add(pos, N.reshape(-1, 3), idx, uv=uv)
    return mb

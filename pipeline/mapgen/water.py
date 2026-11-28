"""Eau : ruisseaux dont le niveau descend toujours vers l'aval, lits et berges creuses,
buses sous les routes, plans d'eau plats ou en pente (rivieres larges), piscines avec margelle."""
import numpy as np
import shapely
from shapely.geometry import Polygon, LineString, MultiLineString
from shapely.ops import unary_union
from shapely.prepared import prep
from shapely import contains_xy

from .meshutil import triangulate, densify
from .roads import ribbon


def _smooth(h, k):
    if k <= 0 or len(h) < 3:
        return h
    pad = np.concatenate([np.full(k, h[0]), h, np.full(k, h[-1])])
    return np.convolve(pad, np.ones(2 * k + 1) / (2 * k + 1), mode="valid")


class Water:
    def __init__(self, terrain, data, network):
        self.t = terrain
        self.streams = data["waterways"]
        self.polys = [w for w in data["water"] if w["kind"] != "pool"]
        self.pools = [w for w in data["water"] if w["kind"] == "pool"]
        corr = [r["xz"].buffer(r["w"] / 2 + 2.5, cap_style="flat") for r in network.veh if not r["bridge"]]
        self.corridor = unary_union(corr) if corr else Polygon()
        self.corr_prep = prep(self.corridor)
        self._profiles()

    # ------------------------------------------------------------ profils
    def _profiles(self):
        H0 = self.t.H0_sample
        pts_all = []
        for ww in self.streams:
            pts = densify(np.asarray(ww["xz"].coords), 4.0)
            if len(pts) < 2:
                ww["pts"] = None
                continue
            h = _smooth(H0(pts[:, 0], pts[:, 1]), 8)
            # le sens de la ligne est le sens d'ecoulement : le niveau ne peut que descendre
            run = np.minimum.accumulate(h)
            level = np.maximum(run, h - 3.0)
            level = np.minimum.accumulate(_smooth(level, 3)) - 0.35
            ww["pts"], ww["level"] = pts, level
            seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
            ww["s"] = np.concatenate([[0], np.cumsum(seg)])
            pts_all.append(np.column_stack([pts, level]))
        self.profile_pts = np.vstack(pts_all) if pts_all else np.zeros((0, 3))

    def level_near(self, x, z):
        """Niveau du cours d'eau le plus proche (pour les rivieres larges)."""
        P = self.profile_pts
        x = np.atleast_1d(x)
        z = np.atleast_1d(z)
        out = np.empty(len(x))
        for a in range(0, len(x), 2048):
            dx = x[a:a + 2048, None] - P[None, :, 0]
            dz = z[a:a + 2048, None] - P[None, :, 1]
            out[a:a + 2048] = P[np.argmin(dx * dx + dz * dz, axis=1), 2]
        return out

    # ------------------------------------------------------------ creusement
    def carve(self):
        g = self.t.g
        H = self.t.H
        for ww in self.streams:
            if ww.get("pts") is None:
                continue
            pts, lev = ww["pts"], ww["level"]
            half = max(ww["width"], 2.0) / 2
            reach = half + 5.0
            for k in range(len(pts) - 1):
                p, q = pts[k], pts[k + 1]
                d = q - p
                L2 = float(d @ d)
                if L2 < 1e-6:
                    continue
                i0, i1, j0, j1 = self.t._cells_in(min(p[0], q[0]) - reach, min(p[1], q[1]) - reach,
                                                  max(p[0], q[0]) + reach, max(p[1], q[1]) + reach)
                if i1 < i0 or j1 < j0:
                    continue
                xs = g.x0 + np.arange(i0, i1 + 1) * g.s
                zs = g.z0 + np.arange(j0, j1 + 1) * g.s
                X, Z = np.meshgrid(xs, zs)
                t = np.clip(((X - p[0]) * d[0] + (Z - p[1]) * d[1]) / L2, 0, 1)
                dist = np.hypot(X - (p[0] + t * d[0]), Z - (p[1] + t * d[1]))
                level = lev[k] + (lev[k + 1] - lev[k]) * t
                # lit plat puis berges en pente douce
                target = level - 0.7 + np.clip(dist - half, 0, None) * 0.75
                target = np.where(dist <= reach, target, np.inf)
                keep = ~contains_xy(self.corridor, X, Z)   # buse sous la route : on ne creuse pas
                sl = (slice(j0, j1 + 1), slice(i0, i1 + 1))
                H[sl] = np.where(keep, np.minimum(H[sl], target), H[sl])

        for w in self.polys:
            poly = w["xz"]
            ring = np.asarray(poly.exterior.coords)
            sloped = self._is_river(poly)
            w["sloped"] = sloped
            if not sloped:
                w["level"] = float(self.t.H0_sample(ring[:, 0], ring[:, 1]).min()) - 0.3
            i0, i1, j0, j1 = self.t._cells_in(*poly.buffer(g.s).bounds)
            if i1 < i0 or j1 < j0:
                continue
            xs = g.x0 + np.arange(i0, i1 + 1) * g.s
            zs = g.z0 + np.arange(j0, j1 + 1) * g.s
            X, Z = np.meshgrid(xs, zs)
            # On ne creuse que les points de la grille situes DANS le plan d'eau (pas autour) :
            # creuser autour laissait des fosses sans eau au bord des petits etangs.
            # Les petits plans d'eau ne sont presque pas creuses (la grille de 5 m est trop grossiere).
            inside = contains_xy(poly, X, Z)
            if not inside.any():
                continue
            depth = 1.3 if poly.area > 2500 else 0.25
            sl = (slice(j0, j1 + 1), slice(i0, i1 + 1))
            if sloped:
                lv = np.full(X.shape, np.inf)
                lv[inside] = self.level_near(X[inside], Z[inside])
            else:
                lv = np.full(X.shape, w["level"])
            H[sl] = np.where(inside, np.minimum(H[sl], lv - depth), H[sl])

        for w in self.pools:
            poly = w["xz"]
            ring = np.asarray(poly.exterior.coords)
            ground = float(np.median(self.t.sample(ring[:, 0], ring[:, 1])))
            # piscine a fleur de sol : le terrain est aplani autour et l'eau posee juste au-dessus.
            # (Creuser un bassin dans une grille de 5 m faisait des cratères autour des piscines.)
            w["level"] = ground + 0.04
            w["ground"] = ground
            i0, i1, j0, j1 = self.t._cells_in(*poly.buffer(2.0 + g.s).bounds)
            if i1 < i0 or j1 < j0:
                continue
            xs = g.x0 + np.arange(i0, i1 + 1) * g.s
            zs = g.z0 + np.arange(j0, j1 + 1) * g.s
            X, Z = np.meshgrid(xs, zs)
            sl = (slice(j0, j1 + 1), slice(i0, i1 + 1))
            terrace = contains_xy(poly.buffer(2.0 + g.s * 0.5), X, Z)
            H[sl] = np.where(terrace, ground, H[sl])

    def _is_river(self, poly):
        if poly.area < 1500 or len(self.profile_pts) == 0:
            return False
        r = poly.minimum_rotated_rectangle
        c = np.asarray(r.exterior.coords)
        long_side = max(np.hypot(*(c[1] - c[0])), np.hypot(*(c[2] - c[1])))
        elongated = poly.area / (long_side ** 2) < 0.2
        crossed = any(ww.get("pts") is not None and ww["xz"].intersects(poly) for ww in self.streams)
        return elongated and crossed

    # ------------------------------------------------------------ maillages
    def build(self, add, chunk):
        from shapely.geometry import box
        from .solids import slab
        for ww in self.streams:
            if ww.get("pts") is None:
                continue
            half = max(ww["width"], 2.0) / 2
            visible = ww["xz"].difference(self.corridor)
            for piece in getattr(visible, "geoms", [visible]):
                if not isinstance(piece, LineString) or piece.length < 2:
                    continue
                pts = densify(np.asarray(piece.coords), 3.0)
                s = np.array([ww["xz"].project(shapely.Point(p)) for p in pts])
                lv = np.interp(s, ww["s"], ww["level"])
                pos, nrm, uv, col, idx = ribbon(pts, (lv, lv), half)
                mid = pts[len(pts) // 2]
                add(mid[0], mid[1], "water", "water", pos, nrm, uv, col, idx)
        for w in self.polys:
            poly = w["xz"]
            x0, z0, x1, z1 = poly.bounds
            for ci in range(int(np.floor(x0 / chunk)), int(np.floor(x1 / chunk)) + 1):
                for cj in range(int(np.floor(z0 / chunk)), int(np.floor(z1 / chunk)) + 1):
                    part = poly.intersection(box(ci * chunk, cj * chunk, (ci + 1) * chunk, (cj + 1) * chunk))
                    for p in getattr(part, "geoms", [part]):
                        if not isinstance(p, Polygon) or p.is_empty:
                            continue
                        T = triangulate(shapely.segmentize(p, 4.0) if w.get("sloped") else p)
                        if len(T) == 0:
                            continue
                        P = T.reshape(-1, 2)
                        y = self.level_near(P[:, 0], P[:, 1]) if w.get("sloped") else np.full(len(P), w["level"])
                        pos = np.stack([P[:, 0], y, P[:, 1]], axis=1)
                        nrm = np.tile([0, 1, 0], (len(P), 1))
                        add(ci * chunk + 1, cj * chunk + 1, "water", "water", pos, nrm, P, None, np.arange(len(P)))
        for w in self.pools:
            if "level" not in w:
                continue
            p = w["xz"]
            T = triangulate(p)
            if len(T):
                P = T.reshape(-1, 2)
                pos = np.stack([P[:, 0], np.full(len(P), w["level"]), P[:, 1]], axis=1)
                c = p.centroid
                add(c.x, c.y, "water", "pool", pos, np.tile([0, 1, 0], (len(P), 1)), P, None, np.arange(len(P)))
            # margelle
            ring = p.buffer(0.4, join_style="mitre").difference(p)
            slab(add, ring, self.t, 0.06, "paved", "props_solid", (0.9, 0.88, 0.84, 0), chunk=chunk, seg=1.0, bottom=-0.3)

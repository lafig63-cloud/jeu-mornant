"""Mobilier et vegetation instancies (MultiMesh dans Godot) + collisions simplifiees.

Types : 0 feuillu, 1 conifere, 2 lampadaire, 3 poteau electrique, 4 panneau stop,
        5 banc, 6 arbuste, 7 pied de vigne
"""
import hashlib
import math

import numpy as np
from shapely.geometry import Point, Polygon
from shapely.prepared import prep
from shapely.ops import unary_union

from .network import SIDEWALK_W
from .meshutil import polyline_frames, densify

N_TYPES = 8
# rayon et hauteur du "tronc" de collision (avant mise a l'echelle), None = pas de collision
COLLIDE = {0: (0.3, 3.0), 1: (0.28, 3.0), 2: (0.12, 6.0), 3: (0.16, 8.0), 4: (0.06, 2.2)}


def _h(*key):
    return hashlib.md5(str(key).encode()).digest()[0] / 255.0


class Props:
    def __init__(self, terrain):
        self.t = terrain
        self.items = []   # (type, x, z, yaw, scale, (r, g, b))

    def add(self, typ, x, z, yaw=0.0, scale=1.0, color=(1, 1, 1)):
        self.items.append((typ, x, z, yaw, scale, color))

    # ------------------------------------------------------------ generation
    def street_furniture(self, network, sidewalks, buildings_union, water_union):
        sw = prep(sidewalks) if not sidewalks.is_empty else None
        blocked = prep(unary_union([network.carriage.buffer(0.8), buildings_union.buffer(1.0), water_union.buffer(1.0)]))
        for ri, r in enumerate(network.veh):
            if r["bridge"]:
                continue
            urban = network.is_urban_road(r)
            rural_ok = r["kind"] in ("tertiary", "unclassified", "residential", "secondary") and not urban
            if not urban and not rural_ok:
                continue
            pts = densify(np.asarray(r["xz"].coords), 2.0)
            if len(pts) < 3:
                continue
            _, right = polyline_frames(pts)
            seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
            s = np.concatenate([[0], np.cumsum(seg)])
            side = 1 if _h(ri) < 0.5 else -1
            step = 30.0 if urban else 45.0
            for target in np.arange(step / 2, s[-1] - 5, step):
                k = int(np.searchsorted(s, target))
                k = min(k, len(pts) - 1)
                rn = right[k] / max(np.linalg.norm(right[k]), 1e-6)
                if urban:
                    off = r["w"] / 2 + SIDEWALK_W - 0.35
                    x, z = pts[k] + rn * off * side
                    if sw is None or not sw.contains(Point(x, z)):
                        continue
                    to_road = -rn * side
                    self.add(2, x, z, math.atan2(-to_road[1], to_road[0]), 1.0)
                else:
                    off = r["w"] / 2 + 2.3
                    x, z = pts[k] + rn * off * side
                    if blocked.contains(Point(x, z)):
                        continue
                    self.add(3, x, z, math.atan2(-rn[1], rn[0]), 1.0 + 0.1 * _h(x, z))
        # panneaux stop sur les petites routes qui debouchent sur une plus grande
        for jn in network.junctions:
            if jn["deg"] < 3:
                continue
            for i in jn["members"]:
                r = network.veh[i]
                from .features import ROAD_STYLE
                rank = ROAD_STYLE[r["kind"]][1]
                if rank >= jn["max_rank"] or jn["max_rank"] < 5 or r["kind"] not in ("residential", "unclassified", "service", "tertiary", "living_street"):
                    continue
                L = r["xz"]
                at_start = Point(L.coords[0]).distance(Point(jn["pos"])) < 1.0
                at_end = Point(L.coords[-1]).distance(Point(jn["pos"])) < 1.0
                if not (at_start or at_end) or L.length < jn["r"] + 4:
                    continue
                d = jn["r"] + 1.2
                s0 = d if at_start else L.length - d
                p = np.asarray(L.interpolate(s0).coords[0])
                q = np.asarray(L.interpolate(min(s0 + 1.0, L.length) if at_start else max(s0 - 1.0, 0)).coords[0])
                out = q - p   # direction qui s'eloigne du carrefour
                out /= np.linalg.norm(out) + 1e-9
                approach = -out
                right_of_driver = np.array([-approach[1], approach[0]])
                x, z = p + right_of_driver * (r["w"] / 2 + 0.7)
                self.add(4, x, z, math.atan2(out[0], out[1]), 1.0)

    def gardens(self, parcels):
        rng = np.random.default_rng(11)
        avoid = unary_union([d.buffer(2.0) for d in parcels.driveways] + [parcels.all_blds.buffer(2.0)])
        avoid_p = prep(avoid)
        for lot, b, dense in parcels.lots:
            if dense:
                continue
            n = min(int(lot.area / 90), 6)
            x0, z0, x1, z1 = lot.bounds
            inner = prep(lot.buffer(-0.8))
            placed = 0
            for _ in range(n * 5):
                if placed >= n:
                    break
                x, z = rng.uniform(x0, x1), rng.uniform(z0, z1)
                pt = Point(x, z)
                if inner.contains(pt) and not avoid_p.contains(pt):
                    g = rng.uniform(0.8, 1.15)
                    self.add(6, x, z, rng.uniform(0, 6.28), rng.uniform(0.6, 1.4), (0.25 * g, 0.42 * g, 0.18 * g))
                    placed += 1

    def vineyards(self, landuse):
        for lu in landuse:
            if lu["kind"] != "vineyard":
                continue
            poly = lu["xz"]
            mrr = poly.minimum_rotated_rectangle
            c = np.asarray(mrr.exterior.coords)[:4]
            e1, e2 = c[1] - c[0], c[2] - c[1]
            u = e1 if np.hypot(*e1) >= np.hypot(*e2) else e2
            u = u / np.linalg.norm(u)
            v = np.array([-u[1], u[0]])
            ctr = np.asarray(poly.centroid.coords[0])
            R = np.hypot(*(e1)) + np.hypot(*(e2))
            inner = prep(poly.buffer(-1.0))
            yaw = math.atan2(-u[1], u[0])
            for b in np.arange(-R / 2, R / 2, 2.2):
                for a in np.arange(-R / 2, R / 2, 1.3):
                    x, z = ctr + u * a + v * b
                    if inner.contains(Point(x, z)):
                        self.add(7, x, z, yaw, 0.9 + 0.2 * _h(round(x), round(z)))

    def parks(self, landuse, blocked_union):
        rng = np.random.default_rng(5)
        blocked = prep(blocked_union)
        for lu in landuse:
            if lu["kind"] not in ("park", "plaza", "playground"):
                continue
            poly = lu["xz"]
            n = min(int(poly.area / 500) + 1, 8)
            x0, z0, x1, z1 = poly.bounds
            placed = 0
            for _ in range(n * 8):
                if placed >= n:
                    break
                x, z = rng.uniform(x0, x1), rng.uniform(z0, z1)
                pt = Point(x, z)
                if poly.contains(pt) and not blocked.contains(pt):
                    self.add(5, x, z, rng.uniform(0, 6.28), 1.0)
                    placed += 1

    def trees(self, rows):
        for x, z, typ, s, col in rows:
            self.add(int(typ), x, z, _h(round(x, 1), round(z, 1)) * 6.283, s, col)

    # ------------------------------------------------------------ sortie
    def write(self, chunk_of, add_to_chunk, chunk=500.0):
        """Renvoie {tuile: tableau (n, 17)}. Les collisions sont creees par le jeu a partir des positions."""
        if not self.items:
            return {}
        typ = np.array([it[0] for it in self.items])
        X = np.array([it[1] for it in self.items])
        Z = np.array([it[2] for it in self.items])
        Y = self.t.sample(X, Z) - 0.05
        out = {}
        for k, (t_, x, z, yaw, s, col) in enumerate(self.items):
            c, sn = math.cos(yaw) * s, math.sin(yaw) * s
            # base : rotation autour de Y puis echelle (lignes de la matrice 3x4)
            row = [t_, c, 0, sn, x, 0, s, 0, Y[k], -sn, 0, c, z, col[0], col[1], col[2], 1.0]
            key = chunk_of(x, z)
            out.setdefault(key, []).append(row)
        return {k: np.array(v, np.float32) for k, v in out.items()}

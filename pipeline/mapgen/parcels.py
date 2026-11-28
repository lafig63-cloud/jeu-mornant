"""Ce qu'il y a entre les routes : ilots, parcelles de jardin, clotures, haies, murets, allees."""
import hashlib

import numpy as np
import shapely
from shapely.geometry import Polygon, LineString, MultiPoint, Point, box
from shapely.ops import unary_union, polygonize, substring
from shapely.strtree import STRtree

from .buildings import INDUS, SMALL
from .network import polys_of, SIDEWALK_W


def _h(key):
    return hashlib.md5(str(key).encode()).digest()[0] / 255.0


def _lines(g):
    if g.is_empty:
        return []
    if isinstance(g, LineString):
        return [g]
    out = []
    for x in getattr(g, "geoms", []):
        out += _lines(x)
    return out


class Parcels:
    def __init__(self, network, buildings, rect, sidewalks):
        self.net = network
        self.lots = []          # (polygone, batiment, dense)
        self.fences = []        # {"line", "style", "front"}
        self.driveways = []     # LineString
        self.yards = []         # cours industrielles
        houses, indus = [], []
        for b in buildings:
            p = b["xz"]
            if not isinstance(p, Polygon):
                continue
            k = b.get("kind")
            if k in INDUS or (p.area > 500 and k not in ("apartments", "house", "detached")):
                if p.area > 250:
                    indus.append(b)
            elif k not in SMALL and 30 < p.area < 500:
                houses.append(b)
        self.all_blds = unary_union([b["xz"] for b in buildings if isinstance(b["xz"], Polygon)])
        road_zone = network.carriage.buffer(0.6)
        if not sidewalks.is_empty:
            road_zone = road_zone.union(sidewalks.buffer(0.3))
        self.road_zone = road_zone
        self.carriage = network.carriage
        lines = [r["xz"] for r in network.veh if not r["bridge"]] + [rect.exterior]
        faces = list(polygonize(unary_union(lines)))
        blocks = [f.difference(road_zone) for f in faces]
        blocks = [p for f in blocks for p in polys_of(f) if p.area > 50]
        self.blocks = blocks
        btree = STRtree(blocks)
        by_block = {}
        for b in houses:
            c = b["xz"].representative_point()
            for bi in btree.query(c, predicate="within"):
                by_block.setdefault(int(bi), []).append(b)
                break
        for bi, hs in by_block.items():
            self._lots_for_block(blocks[bi], hs)
        for b in indus:
            c = b["xz"].representative_point()
            for bi in btree.query(c, predicate="within"):
                yard = blocks[bi].intersection(b["xz"].buffer(9, join_style="mitre"))
                for y in polys_of(yard):
                    if y.contains(c):
                        self.yards.append((y, b))
                break
        self._fences()

    def _lots_for_block(self, block, houses):
        if len(houses) == 1:
            cells = [block]
        else:
            pts = MultiPoint([b["xz"].representative_point() for b in houses])
            vor = shapely.voronoi_polygons(pts, extend_to=block)
            cells = list(vor.geoms)
        ctree = STRtree(cells)
        for b in houses:
            c = b["xz"].representative_point()
            cell = None
            for ci in ctree.query(c, predicate="intersects"):
                if cells[ci].contains(c):
                    cell = cells[ci]
                    break
            if cell is None:
                continue
            lot = cell.intersection(block).intersection(b["xz"].buffer(22, join_style="round"))
            lot = [p for p in polys_of(lot) if p.contains(c)]
            if not lot:
                continue
            lot = lot[0]
            dense = lot.area < 160 or b["xz"].area / lot.area > 0.5
            self.lots.append((lot, b, dense))

    def _fences(self):
        if not self.lots and not self.yards:
            return
        rings = [lot.exterior for lot, b, dense in self.lots if not dense]
        yard_rings = [y.exterior for y, b in self.yards]
        cut = self.all_blds.buffer(0.5)
        lw = unary_union(rings).difference(cut) if rings else LineString()
        yw = unary_union(yard_rings).difference(cut) if yard_rings else LineString()
        rz = self.road_zone.buffer(2.6)
        # les bords arrondis des parcelles (limite des 22 m autour d'une maison isolee)
        # ne sont pas de vraies limites : pas de haie en cercle au milieu d'un pre
        houses = [b["xz"] for lot, b, dense in self.lots]
        htree = STRtree(houses) if houses else None
        segs = []
        for ln in _lines(shapely.line_merge(lw) if not lw.is_empty else lw):
            for piece in self._split(ln, 25.0):
                mid = piece.interpolate(0.5, normalized=True)
                front = rz.contains(mid)
                if not front and htree is not None:
                    k = htree.query_nearest(mid)
                    if len(k) and houses[int(k[0])].distance(mid) > 20.5:
                        continue
                segs.append({"line": piece, "front": front, "indus": False})
        for ln in _lines(shapely.line_merge(yw) if not yw.is_empty else yw):
            for piece in self._split(ln, 25.0):
                segs.append({"line": piece, "front": False, "indus": True})
        # un portail par maison, sur la cloture cote rue la plus proche
        front = [s for s in segs if s["front"]]
        if front:
            ftree = STRtree([s["line"] for s in front])
            gated = set()
            for lot, b, dense in self.lots:
                if dense:
                    continue
                c = b["xz"].centroid
                near = ftree.query_nearest(c, max_distance=35.0)
                if len(near) == 0:
                    continue
                k = int(near[0])
                if k in gated:
                    continue
                gated.add(k)
                ln = front[k]["line"]
                s = ln.project(c)
                gate = ln.interpolate(s)
                a, e = max(s - 1.75, 0), min(s + 1.75, ln.length)
                pieces = [g for g in (substring(ln, 0, a), substring(ln, e, ln.length))
                          if isinstance(g, LineString) and g.length > 0.8]
                front[k]["line"] = pieces[0] if pieces else None
                for extra in pieces[1:]:
                    segs.append({"line": extra, "front": True, "indus": False})
                target = b["xz"].exterior.interpolate(b["xz"].exterior.project(gate))
                self.driveways.append(LineString([gate.coords[0], target.coords[0]]))
        # pas de muret / haie colle a la chaussee (sans trottoir) : les voitures s'y arretaient net
        keep_off = self.carriage.buffer(2.0)
        shapely.prepare(keep_off)
        for s in segs:
            if s["line"] is None or s["line"].length < 0.8:
                continue
            if s["line"].intersects(keep_off):
                g = s["line"].difference(keep_off)
                parts = [p for p in _lines(g) if p.length >= 1.5]
                if not parts:
                    continue
                s["line"] = parts[0]
                for extra in parts[1:]:
                    segs.append({"line": extra, "front": s["front"], "indus": s["indus"]})
            # jardins fermes : muret ou haie cote rue, haie haute ou mur de pierre entre voisins et
            # au fond (jamais de grillage invente) ; rien autour des zones industrielles
            if s["indus"]:
                continue
            m = s["line"].interpolate(0.5, normalized=True)
            r = _h((round(m.x, 0), round(m.y, 0)))
            if s["front"]:
                style = "wall" if r < 0.45 else "hedge"
            else:
                style = "wall_high" if r < 0.35 else "hedge_high"
            self.fences.append({"line": s["line"], "style": style, "front": s["front"]})

    @staticmethod
    def _split(ln, max_len):
        if ln.length <= max_len:
            return [ln]
        n = int(np.ceil(ln.length / max_len))
        return [substring(ln, ln.length * k / n, ln.length * (k + 1) / n) for k in range(n)]

    # ------------------------------------------------------------------ geometrie
    def build(self, add, terrain):
        from .solids import strip, panel
        hedge_cols = [(0.20, 0.33, 0.14), (0.24, 0.36, 0.16), (0.18, 0.30, 0.15)]
        wall_cols = [(0.86, 0.82, 0.74), (0.80, 0.74, 0.64), (0.90, 0.88, 0.82), (0.72, 0.66, 0.58)]
        for f in self.fences:
            pts = np.asarray(f["line"].coords)
            m = pts[len(pts) // 2]
            r = _h((round(m[0]), round(m[1]), "c"))
            st = f["style"]
            if st == "hedge":
                c = hedge_cols[int(r * 3) % 3]
                strip(add, pts, terrain, 1.1 + r * 0.4, 0.8, "hedge", "fences", c + (0.0,))
            elif st == "hedge_high":
                c = hedge_cols[int(r * 3) % 3]
                strip(add, pts, terrain, 1.6 + r * 0.4, 0.9, "hedge", "fences", c + (0.0,))
            elif st == "wall_high":
                c = wall_cols[int(r * 4) % 4]
                strip(add, pts, terrain, 1.6 + r * 0.3, 0.3, "wall_low", "fences", c + (0.0,))
            elif st in ("wall", "wall_fence"):
                c = wall_cols[int(r * 4) % 4]
                h = 0.8 if st == "wall_fence" else 0.6 + r * 0.35
                strip(add, pts, terrain, h, 0.25, "wall_low", "fences", c + (0.0,))
                if st == "wall_fence":
                    panel(add, pts, terrain, 0.7, "fence", "fences", (0.15, 0.25, 0.18, 0.0), base=h)
            elif st == "fence":
                panel(add, pts, terrain, 1.4, "fence", "fences", (0.15, 0.3, 0.2, 0.0))
            else:
                panel(add, pts, terrain, 2.0, "fence_high", "fences")

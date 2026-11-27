"""Reseau routier : carrefours, zones urbaines, trottoirs, emprise des chaussees."""
import numpy as np
import shapely
from shapely.geometry import Point, Polygon, MultiPolygon, LineString
from shapely.ops import unary_union
from shapely.strtree import STRtree
from shapely.prepared import prep

from .features import ROAD_STYLE, DRIVABLE

VEHICLE = DRIVABLE | {"track", "pedestrian"}
URBAN_KINDS = {"primary", "secondary", "tertiary", "residential", "living_street", "unclassified"}
SIDEWALK_W = 1.8
CURB_H = 0.12


def _key(p):
    return (round(p[0] * 2) / 2, round(p[1] * 2) / 2)


def polys_of(g):
    if g is None or g.is_empty:
        return []
    if isinstance(g, Polygon):
        return [g]
    if isinstance(g, MultiPolygon):
        return list(g.geoms)
    return [x for x in getattr(g, "geoms", []) if isinstance(x, Polygon)]


class Network:
    def __init__(self, roads, buildings):
        self.roads = [r for r in roads if not r["tunnel"]]
        self.veh = [r for r in self.roads if r["kind"] in VEHICLE]
        self._find_junctions()
        self._urban(buildings)
        self.carriage = unary_union([r["xz"].buffer(r["w"] / 2, cap_style="flat") for r in self.veh if not r["bridge"]]
                                    + [j["poly"] for j in self.junctions if j["poly"] is not None])
        self.carriage_tree = prep(self.carriage) if not self.carriage.is_empty else None

    # ------------------------------------------------------------------ carrefours
    def _find_junctions(self):
        ends = {}
        for i, r in enumerate(self.veh):
            if r["bridge"]:
                continue
            c = r["xz"].coords
            for which, p in (("start", c[0]), ("end", c[-1])):
                ends.setdefault(_key(p), []).append((i, which))
        tree = STRtree([r["xz"] for r in self.veh])
        self.junctions = []
        self.node_of = {}  # (route, extremite) -> carrefour
        for key, lst in ends.items():
            deg = len(lst)
            members = {i for i, _ in lst}
            pt = Point(key)
            # T : extremite posee au milieu d'une autre route
            for j in tree.query(pt.buffer(0.6)):
                if j in members or self.veh[j]["bridge"]:
                    continue
                L = self.veh[j]["xz"]
                if L.distance(pt) < 0.6:
                    s = L.project(pt)
                    if 1.0 < s < L.length - 1.0:
                        deg += 2
                        members.add(j)
            if deg < 2:
                continue
            widths = [self.veh[i]["w"] for i in members]
            ranks = [ROAD_STYLE[self.veh[i]["kind"]][1] for i in members]
            if deg == 2:
                # simple raccord : on ne fait un "patch" que s'il y a un angle marque
                if len(lst) < 2 or not self._sharp(*lst[0], *lst[1]):
                    continue
            r_j = max(widths) / 2 + (1.5 if deg >= 3 else 0.3)
            jn = {"pos": np.array(key), "deg": deg, "r": r_j, "members": sorted(members),
                  "max_rank": max(ranks), "min_rank": min(ranks), "poly": None}
            jn["poly"] = self._patch(jn) if deg >= 2 else None
            idx = len(self.junctions)
            self.junctions.append(jn)
            for i, which in lst:
                self.node_of[(i, which)] = idx

    def _dir(self, i, which):
        c = np.asarray(self.veh[i]["xz"].coords)
        d = (c[1] - c[0]) if which == "start" else (c[-2] - c[-1])
        n = np.linalg.norm(d)
        return d / n if n > 0 else d

    def _sharp(self, i1, w1, i2, w2):
        d1, d2 = self._dir(i1, w1), self._dir(i2, w2)
        return float(d1 @ d2) > -0.97  # angle de plus de ~15 degres

    def _patch(self, jn):
        p = Point(jn["pos"])
        circle = p.buffer(jn["r"] + 2.5)
        parts = []
        for i in jn["members"]:
            r = self.veh[i]
            seg = r["xz"].intersection(p.buffer(jn["r"] + 4.0))
            if seg.is_empty:
                continue
            parts.append(seg.buffer(r["w"] / 2, cap_style="flat", join_style="round"))
        if not parts:
            return None
        u = unary_union(parts)
        if jn["deg"] >= 3:
            # arrondis des bordures de trottoir aux angles
            u = u.buffer(2.5, join_style="round").buffer(-2.5, join_style="round")
        u = u.intersection(circle)
        ps = polys_of(u)
        return max(ps, key=lambda g: g.area) if ps else None

    # ------------------------------------------------------------------ ville
    def _urban(self, buildings):
        polys = [b["xz"] for b in buildings if isinstance(b["xz"], Polygon) and b["xz"].area > 30]
        if not polys:
            self.urban = Polygon()
            return
        u = unary_union([p.centroid.buffer(32, quad_segs=4) for p in polys])
        u = u.buffer(-12)
        # on ne garde que les zones avec un minimum de batiments (pas les fermes isolees)
        keep = []
        tree = STRtree([p.centroid for p in polys])
        for g in polys_of(u):
            if len(tree.query(g, predicate="contains")) >= 6:
                keep.append(g)
        self.urban = unary_union(keep) if keep else Polygon()
        self.urban_prep = prep(self.urban)

    def is_urban_road(self, r):
        if r["kind"] not in URBAN_KINDS or r["bridge"] or self.urban.is_empty:
            return False
        L = r["xz"]
        inside = L.intersection(self.urban).length
        return inside > 0.6 * L.length

    def is_urban_point(self, x, z):
        return (not self.urban.is_empty) and self.urban_prep.contains(Point(x, z))

    # ------------------------------------------------------------------ trottoirs
    def sidewalks(self, buildings, water_polys):
        bands = [r["xz"].buffer(r["w"] / 2 + SIDEWALK_W, cap_style="flat", join_style="round")
                 for r in self.veh if self.is_urban_road(r)]
        if not bands:
            return Polygon()
        band = unary_union(bands)
        # arrondis aux angles des carrefours
        for jn in self.junctions:
            if jn["deg"] >= 3 and jn["poly"] is not None and self.is_urban_point(*jn["pos"]):
                band = band.union(jn["poly"].buffer(SIDEWALK_W))
        blds = unary_union([b["xz"].buffer(0.05) for b in buildings if isinstance(b["xz"], Polygon)])
        cut = unary_union([self.carriage, blds] + list(water_polys))
        sw = band.difference(cut)
        sw = sw.buffer(-0.25, join_style="mitre").buffer(0.25, join_style="mitre")
        return unary_union([p for p in polys_of(sw) if p.area > 3.0])

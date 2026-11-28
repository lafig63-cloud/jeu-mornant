"""Graphe routier pour la circulation et les pietons (roads.json) + portes des logements (homes.json).

roads.json :
  nodes : [[x, y, z], ...]
  edges : [{"a", "b", "pts": [[x, y, z], ...], "kind", "rank", "speed" (km/h), "oneway" (0/1, sens a->b),
            "w" (largeur), "urban", "car" (ouvert aux voitures), "name"}]
Regles du code de la route utilisees par le jeu :
  - sens uniques issus d'OpenStreetMap (oneway) ;
  - au carrefour, la route de rang inferieur cede le passage (stop / cedez-le-passage),
    a rang egal : priorite a droite.
"""
import json

import numpy as np
from shapely.geometry import LineString, Point
from shapely.ops import substring
from shapely.strtree import STRtree

from .features import ROAD_STYLE, DRIVABLE

CAR_KINDS = DRIVABLE - {"track"}
WALK_ONLY = {"footway", "path", "pedestrian", "steps", "cycleway", "track", "living_street"}
DEFAULT_SPEED = {"motorway": 130, "trunk": 90, "primary": 80, "secondary": 80, "tertiary": 70,
                 "unclassified": 50, "residential": 50, "living_street": 20, "service": 20, "track": 20}


def _speed(r, urban):
    if r.get("maxspeed"):
        return float(r["maxspeed"])
    v = DEFAULT_SPEED.get(r["kind"], 30)
    if urban:
        v = min(v, 50 if r["kind"] in ("primary", "secondary", "tertiary") else 30)
    return v


def build(network, terrain, all_roads):
    """all_roads : toutes les routes projetees (y compris chemins pietons)."""
    roads = [r for r in all_roads if not r.get("tunnel") and r["kind"] in (CAR_KINDS | WALK_ONLY)
             and r["xz"].length > 1.0]
    lines = [r["xz"] for r in roads]
    tree = STRtree(lines)
    # points de coupure : extremite d'une route posee au milieu d'une autre (carrefour en T)
    cuts = {i: [] for i in range(len(roads))}
    for i, r in enumerate(roads):
        if r.get("bridge"):
            continue
        for p in (r["xz"].coords[0], r["xz"].coords[-1]):
            pt = Point(p)
            for j in tree.query(pt.buffer(0.8)):
                j = int(j)
                if j == i or roads[j].get("bridge"):
                    continue
                L = lines[j]
                if L.distance(pt) < 0.8:
                    s = L.project(pt)
                    if 1.0 < s < L.length - 1.0:
                        cuts[j].append(s)
    # carrefours en X : deux routes qui partagent un point au milieu de chacune (meme noeud OSM)
    # -> on coupe les deux, sinon la circulation ne peut pas tourner a ce croisement
    for i, r in enumerate(roads):
        if r.get("bridge"):
            continue
        vi = {(round(x, 1), round(z, 1)) for x, z in lines[i].coords[1:-1]}
        if not vi:
            continue
        for j in tree.query(lines[i]):
            j = int(j)
            if j <= i or roads[j].get("bridge"):
                continue
            for x, z in lines[j].coords[1:-1]:
                if (round(x, 1), round(z, 1)) in vi:
                    pt = Point(x, z)
                    si, sj = lines[i].project(pt), lines[j].project(pt)
                    if 1.0 < si < lines[i].length - 1.0:
                        cuts[i].append(si)
                    if 1.0 < sj < lines[j].length - 1.0:
                        cuts[j].append(sj)
    # noeuds : extremites accrochees sur une grille de 1 m
    node_id, nodes = {}, []

    def node(p):
        k = (round(p[0]), round(p[1]))
        for dx in (-1, 0, 1):
            for dz in (-1, 0, 1):
                kk = (k[0] + dx, k[1] + dz)
                if kk in node_id:
                    return node_id[kk]
        node_id[k] = len(nodes)
        nodes.append([float(p[0]), float(terrain.sample(p[0], p[1])), float(p[1])])
        return node_id[k]

    edges = []
    for i, r in enumerate(roads):
        L = lines[i]
        ds = [0.0] + sorted(set(round(s, 2) for s in cuts[i])) + [L.length]
        urban = bool(network.is_urban_point(*L.interpolate(0.5, normalized=True).coords[0]))
        for a, b in zip(ds[:-1], ds[1:]):
            if b - a < 0.5:
                continue
            piece = substring(L, a, b)
            if not isinstance(piece, LineString):
                continue
            piece = piece.simplify(0.4)
            # points tous les 6 m maximum, altitude du sol (rampe droite sur les ponts)
            n = max(int(piece.length / 6.0), 1)
            pts2 = [piece.interpolate(k / n, normalized=True).coords[0] for k in range(n + 1)]
            pts2 = [piece.coords[0]] + [p for p in pts2[1:-1]] + [piece.coords[-1]]
            if r.get("bridge"):
                y0 = float(terrain.sample(*pts2[0]))
                y1 = float(terrain.sample(*pts2[-1]))
                ys = np.linspace(y0, y1, len(pts2)) + 0.25
            else:
                ys = terrain.sample(np.array([p[0] for p in pts2]), np.array([p[1] for p in pts2]))
            pts3 = [[round(p[0], 2), round(float(y), 2), round(p[1], 2)] for p, y in zip(pts2, ys)]
            oneway = int(r.get("oneway") or 0)
            if oneway < 0:
                pts3 = pts3[::-1]
                pts2 = pts2[::-1]
                oneway = 1
            na, nb = node(pts2[0]), node(pts2[-1])
            if na == nb:
                continue
            edges.append({"a": na, "b": nb, "pts": pts3, "kind": r["kind"],
                          "rank": ROAD_STYLE[r["kind"]][1], "speed": round(_speed(r, urban)),
                          "oneway": oneway, "w": round(float(r.get("w") or 4.0), 1), "urban": urban,
                          "car": r["kind"] in CAR_KINDS, "name": r.get("name") or ""})
    return {"nodes": [[round(v, 2) for v in n] for n in nodes], "edges": edges}


def homes(buildings, terrain, network, rect, max_n=6000):
    """Portes des logements (maisons et immeubles), pour donner un domicile aux habitants."""
    from .buildings import INDUS, SMALL
    road_lines = [r["xz"] for r in network.veh]
    rtree = STRtree(road_lines) if road_lines else None
    out = []
    for i, b in enumerate(buildings):
        poly = b["xz"]
        k = b.get("kind")
        if poly.area < 45 or k in INDUS or k in SMALL or k in ("church", "chapel") or not rect.contains(poly.centroid):
            continue
        if poly.area > 900:
            continue
        c = poly.centroid
        door = (c.x, c.y)
        if rtree is not None:
            near = rtree.query_nearest(c, max_distance=50.0)
            if len(near) == 0:
                continue
            road = road_lines[int(near[0])]
            q = road.interpolate(road.project(c))
            d = poly.exterior.interpolate(poly.exterior.project(q))
            v = np.array([q.x - d.x, q.y - d.y])
            v = v / (np.linalg.norm(v) + 1e-9)
            door = (d.x + v[0] * 1.0, d.y + v[1] * 1.0)
        apt = (b.get("height") or 0) > 8.5 or k == "apartments" or poly.area > 300
        out.append([round(door[0], 2), round(float(terrain.sample(*door)), 2), round(door[1], 2), i, 1 if apt else 0])
    if len(out) > max_n:
        rng = np.random.default_rng(7)
        out = [out[k] for k in sorted(rng.choice(len(out), max_n, replace=False))]
    return out


def write(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"))

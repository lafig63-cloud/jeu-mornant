"""Remplit les grands espaces qui etaient vides : cimetieres (mur d'enceinte, allees de tombes),
parkings (places peintes + emplacements pour des voitures garees), places (fontaine, arbres,
bancs, lampadaires)."""
# NB : tombes et fontaines vont dans la couche "buildings" (toujours affichee) : la couche
# props_solid est masquee selon la distance au centre de la tuile, les tombes disparaissaient.
import math

import numpy as np
from shapely.geometry import LineString, Point
from shapely.prepared import prep

from .solids import boxes, strip


def _axes(poly):
    mrr = poly.minimum_rotated_rectangle
    c = np.asarray(mrr.exterior.coords)[:4]
    e1, e2 = c[1] - c[0], c[2] - c[1]
    u = e1 if np.hypot(*e1) >= np.hypot(*e2) else e2
    u = u / (np.linalg.norm(u) + 1e-9)
    v = np.array([-u[1], u[0]])
    R = np.hypot(*e1) + np.hypot(*e2)
    return u, v, np.asarray(poly.centroid.coords[0]), R


def _chunk_groups(items, C=500.0):
    out = {}
    for it in items:
        k = (int(math.floor(it[0][0] / C)), int(math.floor(it[0][1] / C)))
        out.setdefault(k, []).append(it)
    return out


def cemeteries(add, landuse, terrain, carriage, blds):
    n_graves = 0
    for lu in landuse:
        if lu.get("kind") != "cemetery" or lu["xz"].area < 150:
            continue
        poly = lu["xz"].difference(blds.buffer(0.5))
        if poly.is_empty:
            continue
        poly = max(getattr(poly, "geoms", [poly]), key=lambda p: p.area)
        # mur d'enceinte en pierre, avec une entree du cote de la route la plus proche
        ring = poly.exterior
        entry = ring.interpolate(ring.project(carriage.centroid)) if not carriage.is_empty else None
        try:
            from shapely.ops import nearest_points
            entry = nearest_points(ring, carriage)[0]
        except Exception:
            pass
        s0 = ring.project(entry) if entry is not None else 0.0
        L = ring.length
        a, b = (s0 + 2.0) % L, (s0 - 2.0) % L
        from shapely.ops import substring
        if a < b:
            wall = substring(ring, a, b)
            pieces = [wall]
        else:
            pieces = [substring(ring, a, L), substring(ring, 0, b)]
        for w in pieces:
            if isinstance(w, LineString) and w.length > 1.0:
                strip(add, np.asarray(w.coords), terrain, 1.9, 0.4, "wall_low", "fences", (0.78, 0.74, 0.66, 0.0))
        # tombes en rangees le long du grand axe, avec des allees
        u, v, ctr, R = _axes(poly)
        inner = prep(poly.buffer(-3.0))
        yaw = math.atan2(v[0], v[1])     # longueur des tombes (axe z local) le long de v
        items = []
        rng = np.random.default_rng(int(abs(ctr[0] * 7 + ctr[1])) % 100000)
        for bi, bpos in enumerate(np.arange(-R / 2, R / 2, 2.9)):
            if bi % 4 == 3:
                continue        # allee
            for apos in np.arange(-R / 2, R / 2, 1.5):
                x, z = ctr + u * apos + v * bpos
                if not inner.contains(Point(x, z)):
                    continue
                g = rng.uniform(0.55, 0.85)
                items.append(((x, z), g))
        groups = _chunk_groups(items)
        for key, its in groups.items():
            cs = [(x, z) for (x, z), _ in its]
            ys = terrain.sample(np.array([c[0] for c in cs]), np.array([c[1] for c in cs]))
            # dalle
            boxes(add, cs, [(0.8, 0.18, 1.8)] * len(cs), [yaw] * len(cs), list(ys - 0.05), "stone", "buildings",
                  (0.62, 0.62, 0.6, 0.0), where=cs[0])
            # stele a la tete de la tombe
            hc = [(c[0] + v[0] * -0.8, c[1] + v[1] * -0.8) for c in cs]
            boxes(add, hc, [(0.6, 0.65, 0.12)] * len(cs), [yaw] * len(cs), list(ys - 0.05), "stone", "buildings",
                  (0.5, 0.5, 0.5, 0.0), where=cs[0])
            n_graves += len(cs)
    return n_graves


def parkings(add, landuse, terrain, carriage, blds, lines=True):
    """Places peintes + emplacements de voitures garees (pour le jeu)."""
    draw = lines
    spots = []
    for lu in landuse:
        if lu.get("kind") != "parking" or lu["xz"].area < 120:
            continue
        poly = lu["xz"].difference(carriage.buffer(0.3)).difference(blds.buffer(0.8))
        if poly.is_empty:
            continue
        for part in getattr(poly, "geoms", [poly]):
            if part.area < 80:
                continue
            u, v, ctr, R = _axes(part)
            inner = prep(part.buffer(-0.4))
            yaw = math.atan2(v[0], v[1])  # lignes de 5 m le long de v
            lines = []
            # rangees de places : 5 m de profondeur, allee de 6 m entre deux doubles rangees
            for row in np.arange(-R / 2, R / 2, 16.0):
                for off in (row, row + 5.0 + 6.0):
                    for a in np.arange(-R / 2, R / 2, 2.5):
                        p0 = ctr + v * off + u * a
                        p1 = p0 + v * 5.0
                        mid = (p0 + p1) / 2
                        if not (inner.contains(Point(*p0)) and inner.contains(Point(*p1))):
                            continue
                        lines.append(mid)
                        pc = mid + u * 1.25
                        if inner.contains(Point(*pc)) and inner.contains(Point(*(pc + v * 2.3))) \
                                and inner.contains(Point(*(pc - v * 2.3))):
                            y = float(terrain.sample(pc[0], pc[1]))
                            spots.append([round(pc[0], 2), round(y + 0.07, 2), round(pc[1], 2),
                                          round(math.atan2(-v[0], -v[1]), 3)])
            if lines and draw:
                cs = [(m[0], m[1]) for m in lines]
                ys = terrain.sample(np.array([c[0] for c in cs]), np.array([c[1] for c in cs]))
                boxes(add, cs, [(0.12, 0.03, 5.0)] * len(cs), [yaw] * len(cs),
                      list(ys + 0.075), "marking", "roads", (1, 1, 1, 0.0), where=cs[0])
    return spots


def plazas(add, props, landuse, terrain, blocked_union):
    """Places : fontaine au centre des grandes places, arbres en alignement, bancs, lampadaires."""
    blocked = prep(blocked_union)
    n = 0
    for lu in landuse:
        if lu.get("kind") != "plaza" or lu["xz"].area < 150:
            continue
        poly = lu["xz"]
        inner = prep(poly.buffer(-1.5))
        c = poly.representative_point()
        if poly.area > 500 and inner.contains(c) and not blocked.contains(c):
            y = float(terrain.sample(c.x, c.y))
            seg = []
            for k in range(8):
                ang = k * math.pi / 4
                seg.append((c.x + math.cos(ang) * 2.3, c.y + math.sin(ang) * 2.3))
            boxes(add, seg, [(1.9, 0.6, 0.35)] * 8, [-(k * math.pi / 4 + math.pi / 2) for k in range(8)], [y] * 8,
                  "stone", "buildings", (0.75, 0.72, 0.66, 0.0), where=(c.x, c.y))
            boxes(add, [(c.x, c.y)], [(0.6, 1.8, 0.6)], [0.0], [y], "stone", "buildings", (0.7, 0.68, 0.62, 0.0),
                  where=(c.x, c.y))
            boxes(add, [(c.x, c.y)], [(4.2, 0.05, 4.2)], [math.pi / 8], [y + 0.35], "pool", "water", (1, 1, 1, 0.0),
                  where=(c.x, c.y))
            n += 1
        # arbres le long du bord, bancs et lampadaires
        ring = poly.buffer(-3.0).exterior if not poly.buffer(-3.0).is_empty and hasattr(poly.buffer(-3.0), "exterior") else None
        if ring is None:
            continue
        s = 4.0
        k = 0
        while s < ring.length:
            p = ring.interpolate(s)
            if not blocked.contains(p):
                if k % 3 == 1:
                    props.add(5, p.x, p.y, (s * 0.37) % 6.28, 1.0)
                elif k % 3 == 2 and k % 6 == 2:
                    props.add(2, p.x, p.y, 0.0, 0.8)
                else:
                    props.add(0, p.x, p.y, (s * 1.7) % 6.28, 0.75, (0.30, 0.48, 0.22))
            s += 7.0
            k += 1
    return n

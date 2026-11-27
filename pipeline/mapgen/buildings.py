"""Batiments extrudes depuis les emprises reelles.

- facades : fenetres reparties en travees sur chaque mur, porte sur la facade cote rue,
  vitrines au rez-de-chaussee quand un commerce reel est dans le batiment,
  murs mitoyens aveugles ;
- toits : decomposes en rectangles (toits a 2 ou 4 pans qui se croisent pour les maisons en L),
  cheminees, toits plats avec acrotere et climatiseurs pour les grands batiments.

Style des villages du Lyonnais : enduits ocre, sable et rose, pierre doree apparente sur une
partie des maisons anciennes, chaines d'angle en pierre, genoises sous les toits de tuiles,
volets colores, balcons sur les immeubles, eglises avec clocher.

Codage pour les shaders (canal alpha de COLOR = code entier / 255, voir wall.gdshader) :
  murs : type (code % 16) + 16 si pierre apparente + 32 si maison ancienne
  toits : 0 tuiles, 1 toit plat
UV des murs : x = numero de travee (fract = position dans la travee), y = metres depuis le pied du mur.
"""
import hashlib
import math

import numpy as np
from shapely import contains_xy
from shapely.geometry import Polygon, Point, LineString
from shapely.geometry.polygon import orient
from shapely.strtree import STRtree

from .meshutil import triangulate

# enduits courants dans les Monts du Lyonnais : ocre jaune, sable, rose saumon, beige, blanc casse
FACADES = [(224, 196, 150), (232, 212, 172), (214, 172, 124), (226, 182, 150), (236, 222, 196),
           (206, 166, 116), (240, 232, 214), (219, 190, 160), (228, 200, 166), (210, 150, 118),
           (230, 214, 186), (200, 172, 136)]
FACADES_INDUS = [(200, 200, 196), (185, 189, 191), (214, 210, 196), (170, 176, 180)]
TILES = [(181, 86, 47), (168, 75, 42), (192, 101, 58), (158, 74, 44), (176, 96, 62)]
FLAT_ROOFS = [(138, 138, 138), (122, 125, 128), (150, 146, 140)]
STONE = (196, 160, 110)       # pierre doree

# types de murs (voir wall.gdshader)
T_BLANK, T_INDUS, T_HOUSE, T_HOUSE_FRONT, T_APT, T_APT_SHOP, T_APT_FRONT = 0, 1, 2, 3, 4, 5, 6
T_QUOIN, T_GENOISE, T_STONE, T_CHURCH, T_BELFRY, T_BALCONY, T_RAIL = 7, 8, 9, 10, 11, 12, 13
F_STONE, F_OLD = 16, 32


def code(t, flags=0):
    return (t | flags) / 255.0

INDUS = {"industrial", "warehouse", "commercial", "retail", "supermarket", "service",
         "farm_auxiliary", "barn", "hangar", "greenhouse", "storage_tank", "transportation"}
SMALL = {"garage", "garages", "shed", "carport", "hut", "shelter", "roof", "kiosk"}
SHOP_CATS = ("store", "shop", "restaurant", "bar", "cafe", "bakery", "pharmacy", "bank", "boutique",
             "salon", "hairdresser", "butcher", "florist", "optician", "pizza", "food", "retail",
             "beauty", "tobacco", "newsagent", "real_estate", "insurance", "clothing", "supermarket")


def _rand(key, n=1):
    h = hashlib.md5(str(key).encode()).digest()
    return [h[i] / 255.0 for i in range(n)]


def guess_height(b, area):
    if b.get("height") and b["height"] > 1:
        return b["height"], "data"
    if b.get("levels") and b["levels"] > 0:
        return b["levels"] * 3.0 + 1.0, "levels"
    k = b.get("kind")
    if k in SMALL or area < 25:
        return 2.8, "guess"
    if k in ("church", "chapel", "cathedral"):
        return 14.0, "guess"
    if k in ("apartments", "school", "hospital", "civic", "public", "townhall", "office"):
        return 11.0, "guess"
    if k in INDUS:
        return 7.0, "guess"
    if area > 600:
        return 8.0, "guess"
    return 6.0, "guess"


def _fix_winding(pos, idx, nrm):
    P = np.asarray(pos, np.float64)
    I = np.asarray(idx).reshape(-1, 3).copy()
    N = np.asarray(nrm, np.float64)
    a, b, c = P[I[:, 0]], P[I[:, 1]], P[I[:, 2]]
    fn = np.cross(b - a, c - a)
    wrong = np.einsum("ij,ij->i", fn, N[I[:, 0]]) < 0
    I[wrong] = I[wrong][:, [0, 2, 1]]
    return I.ravel()


class Mesh:
    def __init__(self):
        self.pos, self.nrm, self.uv, self.col, self.idx = [], [], [], [], []

    def quad(self, p, n, uv, col):
        b = len(self.pos)
        self.pos += p
        self.nrm += [n] * 4
        self.uv += uv
        self.col += [col] * 4
        self.idx += [b, b + 1, b + 2, b + 2, b + 1, b + 3]

    def poly(self, pts, n, col, uvs=None):
        b = len(self.pos)
        for k, p in enumerate(pts):
            self.pos.append(tuple(p))
            self.nrm.append(tuple(n))
            self.uv.append(uvs[k] if uvs is not None else (p[0], p[2]))
            self.col.append(col)
        for k in range(1, len(pts) - 1):
            self.idx += [b, b + k, b + k + 1]

    def emit(self, add, x, z, layer, material):
        if not self.pos:
            return
        ix = _fix_winding(self.pos, self.idx, self.nrm)
        add(x, z, layer, material, np.array(self.pos), np.array(self.nrm), np.array(self.uv), np.array(self.col), ix)


# ------------------------------------------------------------------ toits
def _max_rect(M):
    """Plus grand rectangle de 1 dans une matrice booleenne : (aire, r0, r1, c0, c1)."""
    rows, cols = M.shape
    h = np.zeros(cols, int)
    best = (0, 0, 0, 0, 0)
    for r in range(rows):
        h = np.where(M[r], h + 1, 0)
        stack = []
        for c in range(cols + 1):
            cur = h[c] if c < cols else 0
            start = c
            while stack and stack[-1][1] >= cur:
                s, hh = stack.pop()
                area = hh * (c - s)
                if area > best[0]:
                    best = (area, r - hh + 1, r + 1, s, c)
                start = s
            stack.append((start, cur))
    return best


def roof_rects(poly, max_rects=4, cell=0.8):
    """Couvre l'emprise par quelques rectangles orientes (pour composer des toits en L, en T...)."""
    mrr = poly.minimum_rotated_rectangle
    c = np.asarray(mrr.exterior.coords)[:4]
    e = c[1] - c[0]
    ang = math.atan2(e[1], e[0])
    ca, sa = math.cos(ang), math.sin(ang)
    origin = np.asarray(poly.centroid.coords[0])
    P = np.asarray(poly.exterior.coords) - origin
    loc = np.stack([P[:, 0] * ca + P[:, 1] * sa, -P[:, 0] * sa + P[:, 1] * ca], axis=1)
    lp = Polygon(loc, [np.stack([(np.asarray(r.coords) - origin)[:, 0] * ca + (np.asarray(r.coords) - origin)[:, 1] * sa,
                                 -(np.asarray(r.coords) - origin)[:, 0] * sa + (np.asarray(r.coords) - origin)[:, 1] * ca], 1)
                       for r in poly.interiors])
    x0, y0, x1, y1 = lp.bounds
    xs = np.arange(x0 + cell / 2, x1, cell)
    ys = np.arange(y0 + cell / 2, y1, cell)
    if len(xs) < 2 or len(ys) < 2:
        return []
    X, Y = np.meshgrid(xs, ys)
    M = contains_xy(lp, X, Y)
    total = M.sum()
    rects = []
    covered = np.zeros_like(M)
    for _ in range(max_rects):
        area, r0, r1, c0, c1 = _max_rect(M & ~covered)
        if area * cell * cell < 12 or (r1 - r0) < 4 or (c1 - c0) < 4:
            break
        covered[r0:r1, c0:c1] = True
        lx0, lx1 = xs[c0] - cell / 2, xs[c1 - 1] + cell / 2
        ly0, ly1 = ys[r0] - cell / 2, ys[r1 - 1] + cell / 2
        corners = np.array([(lx0, ly0), (lx1, ly0), (lx1, ly1), (lx0, ly1)])
        w = np.stack([corners[:, 0] * ca - corners[:, 1] * sa, corners[:, 0] * sa + corners[:, 1] * ca], 1) + origin
        rects.append(Polygon(w))
        if covered.sum() > 0.93 * total:
            break
    return rects


def pitched_roof(mesh, rect, eave, color, hipped, pitch_deg=22.0, overhang=0.35):
    """Toit a 2 pans (pignon) ou 4 pans sur un rectangle. Renvoie (pignons, faitage, hauteur du faitage)."""
    c = np.asarray(rect.exterior.coords)[:4]
    e1, e2 = c[1] - c[0], c[2] - c[1]
    if np.hypot(*e1) < np.hypot(*e2):
        c = np.roll(c, -1, axis=0)
        e1, e2 = c[1] - c[0], c[2] - c[1]
    Lg, Wd = np.hypot(*e1), np.hypot(*e2)
    u, v = e1 / Lg, e2 / Wd
    center = c.mean(axis=0)
    tanp = math.tan(math.radians(pitch_deg))
    A, B = Lg / 2 + overhang, Wd / 2 + overhang
    rise = (Wd / 2) * tanp
    ridge_half = max(A - (B if hipped else 0.0), 0.0)
    eave_y = eave - overhang * tanp
    top = eave + rise

    def P(a, b, y):
        p = center + u * a + v * b
        return np.array([p[0], y, p[1]])

    c00, c10, c11, c01 = P(-A, -B, eave_y), P(A, -B, eave_y), P(A, B, eave_y), P(-A, B, eave_y)
    r0, r1 = P(-ridge_half, 0, top), P(ridge_half, 0, top)
    slope_len = B / math.cos(math.radians(pitch_deg))
    faces = [[c00, c10, r1, r0], [c11, c01, r0, r1]]
    if hipped:
        faces += [[c10, c11, r1], [c01, c00, r0]]
    for f in faces:
        f = np.array(f)
        n = np.cross(f[1] - f[0], f[2] - f[0])
        n /= np.linalg.norm(n) + 1e-9
        if n[1] < 0:
            n = -n
        # UV : x le long de la gouttiere, y = distance depuis le faitage le long de la pente
        eave_dir = (f[1] - f[0])
        eave_dir = eave_dir / (np.linalg.norm(eave_dir) + 1e-9)
        uvs = [(float(p @ eave_dir), float((top - p[1]) / max(math.sin(math.radians(pitch_deg)), 1e-3)))
               for p in f]
        mesh.poly(f, n, color + (0.0,), uvs)
    # bord du toit (planche de rive) : epaisseur visible sous les tuiles
    eaves = [(c00, c10), (c11, c01)] + ([(c10, c11), (c01, c00)] if hipped else [])
    dark = tuple(x * 0.55 for x in color)
    for a, b in eaves:
        d = b - a
        nn = np.array([d[2], 0.0, -d[0]])
        nn /= np.linalg.norm(nn) + 1e-9
        mid = (a + b) / 2
        if (mid[0] - center[0]) * nn[0] + (mid[2] - center[1]) * nn[2] < 0:
            nn = -nn
        lo = np.array([0.0, 0.14, 0.0])
        mesh.poly([a, b, b - lo, a - lo], nn, dark + (1.0,), [(0, 0)] * 4)
    gables = [] if hipped else [[c10, c11, r1], [c01, c00, r0]]
    return gables, (r0, r1), top, (u, v, center, slope_len)


# ------------------------------------------------------------------ eglises
def _wall_quad(mesh, a, b, y0, y1, col, uv_x=None, uv_y=None, off=0.0):
    """Mur vertical a->b (points xz), normale vers l'exterieur (a gauche du sens a->b pour un anneau CCW)."""
    d = b - a
    L = float(np.hypot(*d))
    if L < 1e-3:
        return
    nx, nz = d[1] / L, -d[0] / L
    a2 = a + np.array([nx, nz]) * off
    b2 = b + np.array([nx, nz]) * off
    ux = uv_x if uv_x is not None else (0.0, L)
    uy = uv_y if uv_y is not None else (y0, y1)
    mesh.quad([(a2[0], y0, a2[1]), (b2[0], y0, b2[1]), (a2[0], y1, a2[1]), (b2[0], y1, b2[1])],
              (nx, 0.0, nz), [(ux[0], uy[0]), (ux[1], uy[0]), (ux[0], uy[1]), (ux[1], uy[1])], col)


def build_church(poly, ground_lo, ground_ref, height, walls, roof, r):
    """Eglise : nef en pierre a toit pentu, clocher carre avec etage des cloches et toit pyramidal."""
    stone = tuple(c / 255.0 for c in STONE)
    eave = ground_ref + float(np.clip(height * 0.65, 8.0, 13.0))
    rects = roof_rects(poly, max_rects=2)
    if not rects:
        return
    main = max(rects, key=lambda q: q.area)
    c = np.asarray(main.exterior.coords)[:4]
    e1, e2 = c[1] - c[0], c[2] - c[1]
    if np.hypot(*e1) < np.hypot(*e2):
        c = np.roll(c, -1, axis=0)
        e1, e2 = c[1] - c[0], c[2] - c[1]
    Lg, Wd = np.hypot(*e1), np.hypot(*e2)
    u, v = e1 / Lg, e2 / Wd
    center = c.mean(axis=0)
    # murs de la nef (sur l'emprise reelle)
    ring = np.asarray(poly.exterior.coords)[:-1]
    for k in range(len(ring)):
        a, b = ring[k], ring[(k + 1) % len(ring)]
        L = float(np.hypot(*(b - a)))
        nb = max(int(round(L / 4.5)), 1)
        _wall_quad(walls, a, b, ground_lo, eave, stone + (code(T_CHURCH if L > 6 else T_STONE),),
                   uv_x=(-(nb // 2), nb - nb // 2), uv_y=(ground_lo - ground_ref, eave - ground_ref))
    tile = tuple(x / 255.0 for x in TILES[int(r[1] * len(TILES)) % len(TILES)])
    for t in triangulate(poly):
        roof.poly([(p[0], eave - 0.05, p[1]) for p in t], (0, 1, 0), tile + (0.0,))
    for rect in rects:
        gables, _, _, _ = pitched_roof(roof, rect, eave, tile, False, pitch_deg=42.0, overhang=0.3)
        for g in gables:
            g = np.array(g)
            nv = np.cross(g[1] - g[0], g[2] - g[0])
            nv /= np.linalg.norm(nv) + 1e-9
            out = g.mean(axis=0)[[0, 2]] - np.asarray(rect.centroid.coords[0])
            if nv[0] * out[0] + nv[2] * out[1] < 0:
                nv = -nv
            walls.poly(g, nv, stone + (code(T_STONE),), [(float(q @ np.array([u[0], 0, u[1]])), q[1] - ground_ref) for q in g])
    # clocher a l'extremite ouest de la nef
    s_ = float(np.clip(Wd * 0.75, 4.5, 7.5))
    side = -1.0 if u[0] > 0 else 1.0
    tc = center + u * side * (Lg / 2 - s_ / 2)
    top = eave + Wd / 2 * math.tan(math.radians(42.0)) + 6.0
    corners = [tc + (-u * s_ / 2 - v * s_ / 2), tc + (u * s_ / 2 - v * s_ / 2),
               tc + (u * s_ / 2 + v * s_ / 2), tc + (-u * s_ / 2 + v * s_ / 2)]
    if Polygon(corners).exterior.is_ccw is False:
        corners = corners[::-1]
    belfry = 4.0
    for k in range(4):
        a, b = corners[k], corners[(k + 1) % 4]
        _wall_quad(walls, a, b, ground_lo, top - belfry, stone + (code(T_STONE),),
                   uv_y=(ground_lo - ground_ref, top - belfry - ground_ref), off=0.15)
        L = float(np.hypot(*(b - a)))
        _wall_quad(walls, a, b, top - belfry, top, stone + (code(T_BELFRY),),
                   uv_x=(-L / 2, L / 2), uv_y=(0.0, belfry), off=0.15)
    # toit pyramidal (ardoise sombre ou tuile)
    apex = np.array([tc[0], top + s_ * 1.3, tc[1]])
    spire = (0.33, 0.33, 0.36) if r[2] < 0.5 else tile
    ov = 0.35
    cc = [tc + (q - tc) * (1 + 2 * ov / s_) for q in corners]
    for k in range(4):
        a, b = cc[k], cc[(k + 1) % 4]
        f = [np.array([a[0], top, a[1]]), np.array([b[0], top, b[1]]), apex]
        nv = np.cross(f[1] - f[0], f[2] - f[0])
        nv /= np.linalg.norm(nv) + 1e-9
        if nv[1] < 0:
            nv = -nv
        ed = (f[1] - f[0]) / (np.linalg.norm(f[1] - f[0]) + 1e-9)
        slen = np.linalg.norm(apex - (f[0] + f[1]) / 2)
        roof.poly(f, nv, spire + (0.0,), [(float(f[0] @ ed), slen), (float(f[1] @ ed), slen), (float(apex @ ed), 0.0)])


# ------------------------------------------------------------------ batiments
def build_buildings(buildings, terrain, add_to_chunk, network=None, places=None):
    from .solids import boxes
    stats = {"data": 0, "levels": 0, "guess": 0}
    polys = [b["xz"] for b in buildings]
    btree = STRtree(polys)
    road_lines = [r["xz"] for r in network.veh] if network else []
    rtree = STRtree(road_lines) if road_lines else None
    shop_pts = [Point(p["xz"]) for p in (places or []) if any(k in (p.get("category") or "") for k in SHOP_CATS)]
    stree = STRtree(shop_pts) if shop_pts else None
    church_pts = [Point(p["xz"]) for p in (places or [])
                  if any(k in (p.get("category") or "") for k in ("church", "place_of_worship", "chapel"))]
    ctree = STRtree(church_pts) if church_pts else None
    stats["churches"] = 0

    for i, b in enumerate(buildings):
        poly = b["xz"]
        if not isinstance(poly, Polygon) or poly.area < 6:
            continue
        poly = orient(poly.simplify(0.15), sign=1.0)
        if poly.is_empty or not isinstance(poly, Polygon) or not poly.is_valid:
            continue
        area = poly.area
        height, src = guess_height(b, area)
        stats[src] += 1
        ring = np.asarray(poly.exterior.coords)
        samples = terrain.sample(ring[:, 0], ring[:, 1])
        ground_lo = float(samples.min()) - 0.4
        ground_ref = float(np.median(samples))
        top = max(ground_ref + height, float(samples.max()) + 2.2)
        kind = b.get("kind")
        r = _rand((round(ring[0, 0], 1), round(ring[0, 1], 1)), 8)
        indus = kind in INDUS or (area > 600 and kind not in ("apartments", "house"))
        small = kind in SMALL or area < 25
        apt = (height > 8.5 or kind in ("apartments", "civic", "townhall", "school", "office")) and not indus
        cx, cz = poly.centroid.x, poly.centroid.y
        church = kind in ("church", "chapel", "cathedral") or (
            ctree is not None and area > 120 and len(ctree.query(poly.buffer(4.0), predicate="intersects")) > 0)
        walls = Mesh()
        roof = Mesh()
        if church and area > 80:
            build_church(poly, ground_lo, ground_ref, height, walls, roof, r)
            walls.emit(add_to_chunk, cx, cz, "buildings", "wall")
            roof.emit(add_to_chunk, cx, cz, "buildings", "roof")
            stats["churches"] += 1
            continue
        urban = bool(network.is_urban_point(cx, cz)) if network else False
        farm = kind in ("farm", "barn", "farm_auxiliary", "stable")
        # maisons anciennes : centre bourg et fermes ; une partie en pierre doree apparente
        old = (not indus and not small) and ((urban and r[5] < 0.75) or farm or (not urban and r[5] < 0.3))
        stone = old and (r[4] < 0.22 or farm)
        wm = b.get("wall_mat")             # materiau reel (IGN BD TOPO) quand il est connu
        if wm == "stone":
            stone, old = True, True
        elif wm in ("concrete", "brick", "metal"):
            stone = False
        flags = (F_OLD if old else 0) | (F_STONE if stone else 0)
        if indus:
            wall_col = FACADES_INDUS[int(r[0] * len(FACADES_INDUS)) % len(FACADES_INDUS)]
        elif stone:
            wall_col = STONE
        else:
            wall_col = FACADES[int(r[0] * len(FACADES)) % len(FACADES)]
        wall_col = tuple(c / 255.0 for c in wall_col)
        has_shop = bool(stree is not None and len(stree.query(poly.buffer(6.0), predicate="intersects")))
        shape = (b.get("roof_shape") or "").lower()
        pitched = (shape in ("gabled", "hipped", "pyramidal", "half-hipped") or
                   (not shape and not indus and 20 < area < 700 and height <= 14))
        if shape == "flat":
            pitched = False
        roof_h = b.get("roof_h")
        if roof_h is not None and b.get("roof_mat") in ("concrete", "glass") and roof_h < 0.6:
            pitched = False                # toit-terrasse reel
        elif roof_h is not None and roof_h > 1.0 and not indus and area < 900:
            pitched = True
        balconies = apt and not old and r[6] < 0.55 and height > 7.0
        fh = 3.0 if apt else 2.9

        # ---------------- murs
        for ring_coords, is_hole in [(poly.exterior.coords, False)] + [(h.coords, True) for h in poly.interiors]:
            pts = np.asarray(ring_coords)[:-1]
            n = len(pts)
            for k in range(n):
                a, bb = pts[k], pts[(k + 1) % n]
                d = bb - a
                L = float(np.hypot(*d))
                if L < 1e-3:
                    continue
                nx, nz = d[1] / L, -d[0] / L
                mid = (a + bb) / 2
                # mitoyennete : un autre batiment colle a ce mur ?
                probe = Point(mid[0] + nx * 0.7, mid[1] + nz * 0.7)
                party = any(j != i and polys[j].contains(probe) for j in btree.query(probe))
                front = False
                if rtree is not None and not is_hole and not party:
                    near = rtree.query_nearest(Point(mid), max_distance=30.0)
                    if len(near):
                        q = road_lines[int(near[0])].interpolate(road_lines[int(near[0])].project(Point(mid)))
                        dv = np.array([q.x - mid[0], q.y - mid[1]])
                        dl = np.linalg.norm(dv)
                        front = dl > 0.1 and (dv @ np.array([nx, nz])) / dl > 0.55 and L > 3.0
                f = flags
                if party or small or L < 2.0:
                    t, bay, f = T_BLANK, 3.5, (F_STONE if stone else 0)
                elif indus:
                    t, bay = T_INDUS, 4.0
                elif apt:
                    t, bay = (T_APT_SHOP if has_shop else T_APT_FRONT) if front else T_APT, 3.2
                else:
                    t, bay = (T_HOUSE_FRONT if front else T_HOUSE), 3.8
                nb = max(int(round(L / bay)), 1)
                k0 = nb // 2   # la travee 0 (porte) est celle du milieu
                walls.quad([(a[0], ground_lo, a[1]), (bb[0], ground_lo, bb[1]), (a[0], top, a[1]), (bb[0], top, bb[1])],
                           (nx, 0.0, nz),
                           [(-k0, ground_lo - ground_ref), (nb - k0, ground_lo - ground_ref),
                            (-k0, top - ground_ref), (nb - k0, top - ground_ref)],
                           wall_col + (code(t, f),))
                if party or small or indus or is_hole:
                    continue
                u = d / L
                # chaines d'angle en pierre aux deux extremites du mur (maisons anciennes)
                if old and L > 3.0:
                    for end, sgn in ((a, 1.0), (bb, -1.0)):
                        e2 = end + u * sgn * 0.5
                        p0, p1 = (end, e2) if sgn > 0 else (e2, end)
                        ux = (0.0, 0.5) if sgn > 0 else (0.5, 0.0)
                        _wall_quad(walls, p0, p1, ground_lo, top - (0.38 if pitched else 0.0),
                                   wall_col + (code(T_QUOIN),), uv_x=ux,
                                   uv_y=(ground_lo - ground_ref, top - (0.38 if pitched else 0.0) - ground_ref), off=0.025)
                # genoise sous le toit de tuiles (+ sous-face)
                if pitched and L > 2.0:
                    _wall_quad(walls, a, bb, top - 0.38, top, wall_col + (code(T_GENOISE),),
                               uv_x=(0.0, L), uv_y=(0.0, 0.38), off=0.11)
                    o = np.array([nx, nz]) * 0.11
                    walls.quad([(a[0], top - 0.38, a[1]), (bb[0], top - 0.38, bb[1]),
                                (a[0] + o[0], top - 0.38, a[1] + o[1]), (bb[0] + o[0], top - 0.38, bb[1] + o[1])],
                               (0.0, -1.0, 0.0), [(0, 0)] * 4, wall_col + (code(T_GENOISE),))
                # balcons sur les facades d'immeubles (une travee sur deux, a partir du 1er etage)
                if balconies and front and L > 6.0:
                    levels = int((top - ground_ref) / fh)
                    bw = L / nb
                    nvec = np.array([nx, nz])
                    for kb in range(nb):
                        if (kb - k0) % 2:
                            continue
                        c0 = a + u * (kb + 0.5) * bw
                        half = min(bw * 0.38, 1.4)
                        for lv in range(1, levels):
                            y0 = ground_ref + lv * fh
                            if y0 + 1.1 > top - 0.5:
                                break
                            p0, p1 = c0 - u * half, c0 + u * half
                            q0, q1 = p0 + nvec * 0.9, p1 + nvec * 0.9
                            col12 = wall_col + (code(T_BALCONY),)
                            walls.quad([(p0[0], y0, p0[1]), (p1[0], y0, p1[1]), (q0[0], y0, q0[1]), (q1[0], y0, q1[1])],
                                       (0, 1, 0), [(0, 0)] * 4, col12)
                            walls.quad([(p0[0], y0 - 0.15, p0[1]), (p1[0], y0 - 0.15, p1[1]),
                                        (q0[0], y0 - 0.15, q0[1]), (q1[0], y0 - 0.15, q1[1])],
                                       (0, -1, 0), [(0, 0)] * 4, col12)
                            _wall_quad(walls, q0, q1, y0 - 0.15, y0, col12)
                            colr = wall_col + (code(T_RAIL),)
                            for ra, rb in ((q0, q1), (p0, q0), (q1, p1)):
                                _wall_quad(walls, ra, rb, y0, y0 + 1.0, colr,
                                           uv_x=(0.0, float(np.hypot(*(rb - ra)))), uv_y=(0.0, 1.0))
                                _wall_quad(walls, rb, ra, y0, y0 + 1.0, colr,
                                           uv_x=(0.0, float(np.hypot(*(rb - ra)))), uv_y=(0.0, 1.0))

        # ---------------- toit
        rects = roof_rects(poly) if pitched else []
        if pitched and rects:
            tile = tuple(c / 255.0 for c in TILES[int(r[1] * len(TILES)) % len(TILES)])
            if b.get("roof_mat") == "slate":
                tile = (0.30, 0.31, 0.34)
            elif b.get("roof_mat") == "metal":
                tile = (0.52, 0.54, 0.55)
            pitch = 22.0
            if roof_h is not None and roof_h > 0.5:
                # pente reelle a partir de la hauteur du toit mesuree par l'IGN
                w = min(min(np.hypot(*(np.asarray(q.exterior.coords)[1] - np.asarray(q.exterior.coords)[0])),
                            np.hypot(*(np.asarray(q.exterior.coords)[2] - np.asarray(q.exterior.coords)[1])))
                        for q in rects)
                pitch = float(np.clip(math.degrees(math.atan2(roof_h, max(w / 2, 1.0))), 12.0, 50.0))
            hipped = (r[2] < 0.6) if shape not in ("gabled", "hipped") else shape == "hipped"
            # dalle sous les toits pour boucher les recoins non couverts
            for t in triangulate(poly):
                roof.poly([(p[0], top - 0.05, p[1]) for p in t], (0, 1, 0), tile + (0.0,))
            main = None
            for k, rect in enumerate(rects):
                gables, ridge, rtop, frame = pitched_roof(roof, rect, top, tile, hipped, pitch_deg=pitch)
                if main is None:
                    main = (ridge, rtop, frame)
                for g in gables:
                    g = np.array(g)
                    nv = np.cross(g[1] - g[0], g[2] - g[0])
                    nv /= np.linalg.norm(nv) + 1e-9
                    out = g.mean(axis=0)[[0, 2]] - np.asarray(rect.centroid.coords[0])
                    if nv[0] * out[0] + nv[2] * out[1] < 0:
                        nv = -nv
                    walls.poly(g, nv, wall_col + (code(T_BLANK, F_STONE if stone else 0),),
                               [(0.0, float(q[1] - ground_ref)) for q in g])
            # cheminee sur le faitage principal
            if main is not None and area > 40 and not small:
                (r0, r1), rtop, (u, v, center, _) = main
                t = 0.25 + 0.5 * r[3]
                p = r0 + (r1 - r0) * t
                yaw = math.atan2(-u[1], u[0])
                boxes(add_to_chunk, [(p[0] + v[0] * 0.6, p[2] + v[1] * 0.6)], [(0.55, rtop - top + 1.0, 0.55)],
                      [yaw], [top], "chimney", "buildings", wall_col + (0.0,), where=(cx, cz))
        else:
            flat = FLAT_ROOFS[int(r[1] * len(FLAT_ROOFS)) % len(FLAT_ROOFS)] if (indus or area > 300 or apt) \
                else TILES[int(r[1] * len(TILES)) % len(TILES)]
            flat = tuple(c / 255.0 for c in flat)
            style = 1.0 if (indus or area > 300 or apt) else 0.0
            for t in triangulate(poly):
                roof.poly([(p[0], top, p[1]) for p in t], (0, 1, 0), flat + (style,))
            if area > 120 and not small:
                # acrotere (petit muret en bord de toit)
                inner = poly.buffer(-0.3, join_style="mitre")
                if isinstance(inner, Polygon) and not inner.is_empty:
                    for ring_c, outward in ((inner.exterior.coords, -1.0),):
                        pts = np.asarray(ring_c)
                        for k in range(len(pts) - 1):
                            a, bb = pts[k], pts[k + 1]
                            d = bb - a
                            L = float(np.hypot(*d))
                            if L < 1e-3:
                                continue
                            n_in = (-d[1] / L, 0.0, d[0] / L)
                            walls.quad([(a[0], top, a[1]), (bb[0], top, bb[1]), (a[0], top + 0.6, a[1]), (bb[0], top + 0.6, bb[1])],
                                       n_in, [(0, 5.0), (0, 5.0), (0, 5.6), (0, 5.6)], wall_col + (0.0,))
                    for ring_c in (poly.exterior.coords,):
                        pts = np.asarray(ring_c)
                        for k in range(len(pts) - 1):
                            a, bb = pts[k], pts[k + 1]
                            d = bb - a
                            L = float(np.hypot(*d))
                            if L < 1e-3:
                                continue
                            walls.quad([(a[0], top, a[1]), (bb[0], top, bb[1]), (a[0], top + 0.6, a[1]), (bb[0], top + 0.6, bb[1])],
                                       (d[1] / L, 0.0, -d[0] / L), [(0, 5.0), (0, 5.0), (0, 5.6), (0, 5.6)], wall_col + (0.0,))
                    cap = poly.difference(inner)
                    for t in triangulate(cap):
                        roof.poly([(p[0], top + 0.6, p[1]) for p in t], (0, 1, 0), (0.6, 0.6, 0.6, 1.0))
            if indus and area > 300:
                inner = poly.buffer(-3.0)
                if isinstance(inner, Polygon) and not inner.is_empty:
                    n_units = min(int(area / 350) + 1, 8)
                    rng = np.random.default_rng(int(r[4] * 1e6))
                    x0, z0, x1, z1 = inner.bounds
                    cs, ss = [], []
                    for _ in range(n_units * 4):
                        if len(cs) >= n_units:
                            break
                        px, pz = rng.uniform(x0, x1), rng.uniform(z0, z1)
                        if inner.contains(Point(px, pz)):
                            cs.append((px, pz))
                            ss.append((rng.uniform(1.2, 2.5), rng.uniform(0.8, 1.4), rng.uniform(1.2, 2.5)))
                    if cs:
                        boxes(add_to_chunk, cs, ss, [0.0] * len(cs), [top] * len(cs), "concrete", "buildings",
                              (0.7, 0.7, 0.7, 0.0), where=(cx, cz))

        walls.emit(add_to_chunk, cx, cz, "buildings", "wall")
        roof.emit(add_to_chunk, cx, cz, "buildings", "roof")
    return stats

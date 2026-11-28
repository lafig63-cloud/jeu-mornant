"""Maillages des routes, voies ferrees et cours d'eau (rubans poses sur le terrain)."""
import numpy as np
from shapely.geometry import LineString, Point
import shapely

from .features import ROAD_STYLE, CENTER_LINE
from .meshutil import polyline_frames, densify

SURFACE = {"track": "track", "footway": "path", "path": "path", "cycleway": "path",
           "bridleway": "path", "steps": "path", "pedestrian": "paved"}


def road_material(kind):
    return SURFACE.get(kind, "road")


def ribbon(pts, heights, half_w, along0=0.0, color=(0, 0, 0, 0)):
    """Ruban de largeur 2*half_w. UV = (distance le long, decalage lateral en m)."""
    t, right = polyline_frames(pts)
    n = len(pts)
    Lp = pts - right * half_w
    Rp = pts + right * half_w
    hl, hr = heights
    pos = np.empty((2 * n, 3))
    pos[0::2, 0], pos[0::2, 1], pos[0::2, 2] = Lp[:, 0], hl, Lp[:, 1]
    pos[1::2, 0], pos[1::2, 1], pos[1::2, 2] = Rp[:, 0], hr, Rp[:, 1]
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    along = along0 + np.concatenate([[0], np.cumsum(seg)])
    uv = np.empty((2 * n, 2))
    uv[0::2, 0] = along
    uv[1::2, 0] = along
    uv[0::2, 1] = -half_w
    uv[1::2, 1] = half_w
    # normales : perpendiculaires a la pente laterale et longitudinale
    nrm = np.zeros((2 * n, 3))
    nrm[:, 1] = 1.0
    k = np.arange(n - 1)
    a, b, c, d = 2 * k, 2 * k + 1, 2 * k + 2, 2 * k + 3
    idx = np.stack([a, b, c, c, b, d], axis=1).ravel()
    col = np.tile(np.asarray(color, np.float32), (2 * n, 1))
    return pos, nrm, uv, col, idx


def cap(center, h, direction, half_w, segs=6, color=(0, 0, 0, 0), along=0.0):
    """Demi-disque au bout d'une route pour arrondir les carrefours."""
    dx, dz = direction
    rx, rz = -dz, dx
    pos = [(center[0], h, center[1])]
    uv = [(along, 0.0)]
    for s in range(segs + 1):
        a = np.pi * s / segs
        # de la droite vers la gauche en passant par l'avant
        ox = rx * np.cos(a) + dx * np.sin(a)
        oz = rz * np.cos(a) + dz * np.sin(a)
        pos.append((center[0] + ox * half_w, h, center[1] + oz * half_w))
        uv.append((along, half_w * np.cos(a)))
    pos = np.array(pos)
    idx = []
    for s in range(segs):
        i, j = 1 + s, 2 + s
        # orientation vers le haut
        u = pos[i] - pos[0]
        v = pos[j] - pos[0]
        if u[2] * v[0] - u[0] * v[2] >= 0:
            idx += [0, i, j]
        else:
            idx += [0, j, i]
    nrm = np.tile([0.0, 1.0, 0.0], (len(pos), 1))
    col = np.tile(np.asarray(color, np.float32), (len(pos), 1))
    # pas de marquage dans les arrondis
    col[:, 0] = 0
    col[:, 1] = 0
    return pos, nrm, np.array(uv), col, np.array(idx)


def split_pieces(pts, max_len=120.0):
    """Coupe une polyligne en morceaux (pour la repartition en tuiles)."""
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    pieces, start, acc = [], 0, 0.0
    for k, L in enumerate(seg):
        acc += L
        if acc >= max_len and k + 1 < len(pts) - 1:
            pieces.append((start, k + 1))
            start, acc = k + 1, 0.0
    pieces.append((start, len(pts) - 1))
    return pieces


def _lift(kind):
    return 0.05 + ROAD_STYLE[kind][1] * 0.01


def _samples(L, extra):
    """Abscisses le long d'une route : tous les 3 m + points imposes."""
    s = list(np.arange(0.0, L, 3.0)) + [L] + [e for e in extra if 0.0 < e < L]
    return np.unique(np.round(np.array(s), 3))


def build_roads(network, roads, terrain, add_to_chunk):
    """Chaussees (rubans), carrefours (plaques arrondies) et passages pietons."""
    from .meshutil import triangulate
    veh_ids = {id(r) for r in network.veh}
    jobs = [(i, r) for i, r in enumerate(network.veh)] + \
           [(None, r) for r in roads if id(r) not in veh_ids and not r["tunnel"]]
    for i, road in jobs:
        kind = road["kind"]
        half = road["w"] / 2
        rank = ROAD_STYLE[kind][1]
        lift = _lift(kind)
        line = road["xz"]
        L = line.length
        if L < 0.5:
            continue
        # zones de passage pieton aux carrefours urbains
        zebra = []
        if i is not None and network.is_urban_road(road):
            for which in ("start", "end"):
                j = network.node_of.get((i, which))
                if j is None or network.junctions[j]["deg"] < 3:
                    continue
                r_j = network.junctions[j]["r"]
                a, b = r_j + 0.8, r_j + 3.8
                if b > L * 0.45:
                    continue
                zebra.append((a, b) if which == "start" else (L - b, L - a))
        brk = [x for ab in zebra for x in ab]
        S = _samples(L, brk)
        pts = np.array([line.interpolate(s).coords[0] for s in S])
        if len(pts) < 2:
            continue
        mat = road_material(kind)
        center = 1.0 if (kind in CENTER_LINE and road["w"] >= 5.5) else 0.0
        edge = 1.0 if rank >= 5 else 0.0
        col = np.zeros((len(S), 4), np.float32)
        col[:, 0] = center
        col[:, 1] = edge
        col[:, 3] = road["w"] / 20.0
        for a, b in zebra:
            m = (S >= a - 1e-3) & (S <= b + 1e-3)
            col[m, 2] = 1.0
            col[m, 0] = 0.0
        _, right = polyline_frames(pts)
        if road["bridge"]:
            h0 = float(terrain.sample(pts[0, 0], pts[0, 1]))
            h1 = float(terrain.sample(pts[-1, 0], pts[-1, 1]))
            hc = h0 + (h1 - h0) * S / max(L, 1e-6) + lift
            hl = hr = hc
        else:
            prof = road.get("profile")
            if prof is not None:
                # chaussee lisse : altitude du profil en long, plate en travers
                ppts, phs = prof
                pal = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(ppts, axis=0), axis=1))])
                # position de chaque point sur le profil par projection (le troncon dessine peut
                # etre raccourci aux carrefours : un simple etirement decalait l'altitude de
                # plusieurs cm et le terrain (cale sur le profil) depassait de la chaussee)
                pline = LineString(ppts)
                sp = np.array([pline.project(Point(float(q[0]), float(q[1]))) for q in pts])
                hcen = np.interp(sp, pal, phs) + lift
                hl = hr = hcen
            else:
                Lp = pts - right * half
                Rp = pts + right * half
                hcen = terrain.sample(pts[:, 0], pts[:, 1]) + lift
                hl = np.maximum(terrain.sample(Lp[:, 0], Lp[:, 1]) + lift, hcen)
                hr = np.maximum(terrain.sample(Rp[:, 0], Rp[:, 1]) + lift, hcen)
        layer = "bridges" if road["bridge"] else "roads"
        for a, b in split_pieces(pts):
            P = pts[a:b + 1]
            pos, nrm, uv, _, idx = ribbon(P, (hl[a:b + 1], hr[a:b + 1]), half, S[a])
            c = np.repeat(col[a:b + 1], 2, axis=0)
            mid = P[len(P) // 2]
            add_to_chunk(mid[0], mid[1], layer, mat, pos, nrm, uv, c, idx)
            if not road["bridge"] and road.get("profile") is not None:
                # bas-cotes : petite bande qui descend sous le terrain (pas de vide sous le bord)
                for side, hh in ((-1, hl), (1, hr)):
                    E = P + right[a:b + 1] * half * side
                    yy = hh[a:b + 1]
                    _skirt(add_to_chunk, E, yy - 1.6, yy - 0.005, side, right[a:b + 1], mid)
            if road["bridge"]:
                pos2 = pos.copy()
                pos2[:, 1] -= 0.6
                idx2 = idx.reshape(-1, 3)[:, [0, 2, 1]].ravel()
                add_to_chunk(mid[0], mid[1], layer, "concrete", pos2, -nrm, uv, c, idx2)
                # parapets
                for side in (-1, 1):
                    E = P + right[a:b + 1] * half * side
                    hh = hl[a:b + 1]
                    wall_strip(add_to_chunk, E, hh - 0.6, hh + 0.9, "concrete", layer, (0.6, 0.6, 0.58, 0.0))

    # plaques de carrefour (au-dessus des rubans, masquent les raccords)
    for jn in network.junctions:
        poly = jn["poly"]
        if poly is None:
            continue
        kinds = [network.veh[i]["kind"] for i in jn["members"]]
        mats = [road_material(k) for k in kinds]
        mat = "road" if "road" in mats else mats[0]
        lift = max(_lift(k) for k in kinds) + 0.012
        T = triangulate(shapely.segmentize(poly, 1.5))
        if len(T) == 0:
            continue
        P = T.reshape(-1, 2)
        y = terrain.sample(P[:, 0], P[:, 1]) + lift
        pos = np.stack([P[:, 0], y, P[:, 1]], axis=1)
        nrm = np.tile([0.0, 1.0, 0.0], (len(P), 1))
        uv = P.copy()
        c = np.tile([0.0, 0.0, 0.0, 0.3], (len(P), 1))
        add_to_chunk(jn["pos"][0], jn["pos"][1], "roads", mat, pos, nrm, uv, c, np.arange(len(P)))


UV_RECT = None   # (x0, z0, largeur, profondeur) de la texture du sol, fixe par build_world


def _skirt(add_to_chunk, E, y0, y1, side, right, mid):
    """Bas-cote : bande qui descend du bord de la chaussee sous le terrain, habillee comme le
    sol (meme texture, normale vers le haut) pour boucher le vide sans se voir."""
    n = len(E)
    if n < 2 or UV_RECT is None:
        return
    pos = np.empty((2 * n, 3))
    pos[0::2] = np.stack([E[:, 0], y0, E[:, 1]], axis=1)
    pos[1::2] = np.stack([E[:, 0], y1, E[:, 1]], axis=1)
    nn = np.stack([right[:, 0] * side, np.zeros(n), right[:, 1] * side], axis=1)
    up = np.tile([0.0, 1.0, 0.0], (2 * n, 1))
    ux0, uz0, uw, ud = UV_RECT
    uv = np.stack([(pos[:, 0] - ux0) / uw, (pos[:, 2] - uz0) / ud], axis=1)
    k = np.arange(n - 1)
    a, b, c_, dd = 2 * k, 2 * k + 1, 2 * k + 2, 2 * k + 3
    idx = np.stack([a, c_, b, b, c_, dd], axis=1).ravel()
    col = np.zeros((2 * n, 4), np.float32)
    add_to_chunk(mid[0], mid[1], "roads", "terrain", pos, up, uv, col, _orient(pos, idx, np.repeat(nn, 2, axis=0)))


def wall_strip(add_to_chunk, pts, y0, y1, material, layer, color, thickness=0.0):
    """Bande verticale (double face) le long d'une polyligne."""
    n = len(pts)
    if n < 2:
        return
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    along = np.concatenate([[0], np.cumsum(seg)])
    pos = np.empty((2 * n, 3))
    pos[0::2] = np.stack([pts[:, 0], y0, pts[:, 1]], axis=1)
    pos[1::2] = np.stack([pts[:, 0], y1, pts[:, 1]], axis=1)
    uv = np.empty((2 * n, 2))
    uv[0::2, 0] = along
    uv[1::2, 0] = along
    uv[0::2, 1] = 0
    uv[1::2, 1] = y1 - y0
    d = np.diff(pts, axis=0)
    d = np.vstack([d, d[-1:]])
    nn = np.stack([d[:, 1], np.zeros(n), -d[:, 0]], axis=1)
    nn /= np.linalg.norm(nn, axis=1, keepdims=True) + 1e-9
    nrm = np.repeat(nn, 2, axis=0)
    k = np.arange(n - 1)
    a, b, c_, dd = 2 * k, 2 * k + 1, 2 * k + 2, 2 * k + 3
    idx = np.stack([a, c_, b, b, c_, dd], axis=1).ravel()
    col = np.tile(np.asarray(color, np.float32), (2 * n, 1))
    mid = pts[n // 2]
    # face avant + face arriere
    add_to_chunk(mid[0], mid[1], layer, material, pos, nrm, uv, col, _orient(pos, idx, nrm))
    add_to_chunk(mid[0], mid[1], layer, material, pos, -nrm, uv, col, _orient(pos, idx, -nrm))


def _orient(pos, idx, nrm):
    I = np.asarray(idx).reshape(-1, 3).copy()
    a, b, c = pos[I[:, 0]], pos[I[:, 1]], pos[I[:, 2]]
    fn = np.cross(b - a, c - a)
    wrong = np.einsum("ij,ij->i", fn, nrm[I[:, 0]]) < 0
    I[wrong] = I[wrong][:, [0, 2, 1]]
    return I.ravel()


def build_lines(lines, terrain, add_to_chunk, material, width, lift, layer="roads", follow_min=False):
    for ln in lines:
        pts = densify(np.asarray(ln["xz"].coords), 3.0)
        if len(pts) < 2:
            continue
        w = ln.get("width") or width
        half = max(w, width) / 2
        h = terrain.sample(pts[:, 0], pts[:, 1]) + lift
        seglen = np.linalg.norm(np.diff(pts, axis=0), axis=1)
        along = np.concatenate([[0], np.cumsum(seglen)])
        for a, b in split_pieces(pts):
            P = pts[a:b + 1]
            pos, nrm, uv, col, idx = ribbon(P, (h[a:b + 1], h[a:b + 1]), half, along[a])
            mid = P[len(P) // 2]
            add_to_chunk(mid[0], mid[1], layer, material, pos, nrm, uv, col, idx)

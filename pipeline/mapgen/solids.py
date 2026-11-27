"""Volumes simples poses sur le terrain : dalles (trottoirs, margelles), murets, haies, clotures, boites."""
import numpy as np
import shapely
from shapely.geometry import Polygon, box

from .meshutil import triangulate, densify, polyline_frames


def _orient(pos, idx, nrm):
    I = np.asarray(idx).reshape(-1, 3).copy()
    a, b, c = pos[I[:, 0]], pos[I[:, 1]], pos[I[:, 2]]
    fn = np.cross(b - a, c - a)
    wrong = np.einsum("ij,ij->i", fn, nrm[I[:, 0]]) < 0
    I[wrong] = I[wrong][:, [0, 2, 1]]
    return I.ravel()


def slab(add, poly, terrain, top, material, layer, color=(1, 1, 1, 0), chunk=500.0, seg=2.0, bottom=-0.08):
    """Dalle d'epaisseur variable : dessus a terrain+top, cotes jusqu'a terrain+bottom.
    Le polygone est decoupe par tuiles pour le streaming."""
    if poly.is_empty:
        return
    x0, z0, x1, z1 = poly.bounds
    for ci in range(int(np.floor(x0 / chunk)), int(np.floor(x1 / chunk)) + 1):
        for cj in range(int(np.floor(z0 / chunk)), int(np.floor(z1 / chunk)) + 1):
            part = poly.intersection(box(ci * chunk, cj * chunk, (ci + 1) * chunk, (cj + 1) * chunk))
            for p in getattr(part, "geoms", [part]):
                if isinstance(p, Polygon) and p.area > 0.2:
                    _slab_one(add, shapely.segmentize(p, seg), terrain, top, bottom, material, layer, color,
                              (ci * chunk + 1, cj * chunk + 1))


def _slab_one(add, p, terrain, top, bottom, material, layer, color, where):
    T = triangulate(p)
    if len(T) == 0:
        return
    P = T.reshape(-1, 2)
    y = terrain.sample(P[:, 0], P[:, 1]) + top
    pos = np.stack([P[:, 0], y, P[:, 1]], axis=1)
    nrm = np.tile([0.0, 1.0, 0.0], (len(P), 1))
    col = np.tile(np.asarray(color, np.float32), (len(P), 1))
    add(where[0], where[1], layer, material, pos, nrm, P.copy(), col, np.arange(len(P)))
    # bordures (faces verticales, normales vers l'exterieur du polygone)
    for ring, outer in [(p.exterior, True)] + [(r, False) for r in p.interiors]:
        c = np.asarray(ring.coords)
        if len(c) < 3:
            continue
        ccw = ring.is_ccw
        pos, nrm, uv, idx = [], [], [], []
        for k in range(len(c) - 1):
            a, b = c[k], c[k + 1]
            d = b - a
            L = float(np.hypot(*d))
            if L < 1e-3:
                continue
            n = np.array([d[1], 0.0, -d[0]]) / L
            # pour un anneau CCW (aire positive en x,z) la normale exterieure est (dz, -dx)
            if ccw != outer:   # anneau exterieur CW, ou trou CCW
                n = -n
            ha, hb = terrain.sample(np.array([a[0], b[0]]), np.array([a[1], b[1]]))
            bi = len(pos)
            pos += [(a[0], ha + bottom, a[1]), (b[0], hb + bottom, b[1]), (a[0], ha + top, a[1]), (b[0], hb + top, b[1])]
            nrm += [n] * 4
            uv += [(0, 0), (L, 0), (0, top - bottom), (L, top - bottom)]
            idx += [bi, bi + 1, bi + 2, bi + 2, bi + 1, bi + 3]
        if pos:
            pos = np.array(pos)
            nrm = np.array(nrm)
            col = np.tile(np.asarray(color, np.float32), (len(pos), 1))
            add(where[0], where[1], layer, material, pos, nrm, np.array(uv), col, _orient(pos, idx, nrm))


def strip(add, pts, terrain, height, thickness, material, layer, color=(1, 1, 1, 0), sink=0.3, top_cap=True):
    """Muret / haie : boite allongee qui suit le terrain le long d'une polyligne."""
    pts = densify(np.asarray(pts, np.float64), 5.0)
    if len(pts) < 2:
        return
    _, right = polyline_frames(pts)
    right = right / np.maximum(np.linalg.norm(right, axis=1, keepdims=True), 1.0)
    h = terrain.sample(pts[:, 0], pts[:, 1])
    t = thickness / 2
    L_ = pts - right * t
    R_ = pts + right * t
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    along = np.concatenate([[0], np.cumsum(seg)])
    n = len(pts)
    faces = []
    # cote gauche, cote droit, dessus
    for side, E, nsign in (("l", L_, -1), ("r", R_, 1)):
        pos = np.empty((2 * n, 3))
        pos[0::2] = np.stack([E[:, 0], h - sink, E[:, 1]], axis=1)
        pos[1::2] = np.stack([E[:, 0], h + height, E[:, 1]], axis=1)
        nn = np.stack([right[:, 0] * nsign, np.zeros(n), right[:, 1] * nsign], axis=1)
        uv = np.empty((2 * n, 2))
        uv[0::2, 0] = along
        uv[1::2, 0] = along
        uv[0::2, 1] = -sink
        uv[1::2, 1] = height
        faces.append((pos, np.repeat(nn, 2, axis=0), uv))
    if top_cap:
        pos = np.empty((2 * n, 3))
        pos[0::2] = np.stack([L_[:, 0], h + height, L_[:, 1]], axis=1)
        pos[1::2] = np.stack([R_[:, 0], h + height, R_[:, 1]], axis=1)
        uv = np.empty((2 * n, 2))
        uv[0::2, 0] = along
        uv[1::2, 0] = along
        uv[0::2, 1] = height
        uv[1::2, 1] = height + thickness
        faces.append((pos, np.tile([0.0, 1.0, 0.0], (2 * n, 1)), uv))
    k = np.arange(n - 1)
    a, b, c, d = 2 * k, 2 * k + 1, 2 * k + 2, 2 * k + 3
    idx = np.stack([a, c, b, b, c, d], axis=1).ravel()
    mid = pts[n // 2]
    for pos, nrm, uv in faces:
        col = np.tile(np.asarray(color, np.float32), (len(pos), 1))
        add(mid[0], mid[1], layer, material, pos, nrm, uv, col, _orient(pos, idx, nrm))
    # bouts
    for e, sgn in ((0, -1), (n - 1, 1)):
        tdir = pts[min(e + 1, n - 1)] - pts[max(e - 1, 0)]
        tdir = tdir / (np.linalg.norm(tdir) + 1e-9) * sgn
        q = [L_[e], R_[e]]
        pos = np.array([(q[0][0], h[e] - sink, q[0][1]), (q[1][0], h[e] - sink, q[1][1]),
                        (q[0][0], h[e] + height, q[0][1]), (q[1][0], h[e] + height, q[1][1])])
        nrm = np.tile([tdir[0], 0.0, tdir[1]], (4, 1))
        col = np.tile(np.asarray(color, np.float32), (4, 1))
        uv = np.array([(0, 0), (thickness, 0), (0, height), (thickness, height)])
        add(mid[0], mid[1], layer, material, pos, nrm, uv, col, _orient(pos, [0, 1, 2, 2, 1, 3], nrm))


def panel(add, pts, terrain, height, material, layer, color=(1, 1, 1, 0), base=0.0):
    """Grillage : panneau fin double face (le shader dessine les mailles)."""
    pts = densify(np.asarray(pts, np.float64), 5.0)
    if len(pts) < 2:
        return
    h = terrain.sample(pts[:, 0], pts[:, 1])
    n = len(pts)
    seg = np.linalg.norm(np.diff(pts, axis=0), axis=1)
    along = np.concatenate([[0], np.cumsum(seg)])
    pos = np.empty((2 * n, 3))
    pos[0::2] = np.stack([pts[:, 0], h + base - (0.05 if base == 0 else 0.0), pts[:, 1]], axis=1)
    pos[1::2] = np.stack([pts[:, 0], h + base + height, pts[:, 1]], axis=1)
    uv = np.empty((2 * n, 2))
    uv[0::2, 0] = along
    uv[1::2, 0] = along
    uv[0::2, 1] = 0
    uv[1::2, 1] = height
    d = np.diff(pts, axis=0)
    d = np.vstack([d, d[-1:]])
    nn = np.stack([d[:, 1], np.zeros(n), -d[:, 0]], axis=1)
    nn /= np.linalg.norm(nn, axis=1, keepdims=True) + 1e-9
    nrm = np.repeat(nn, 2, axis=0)
    k = np.arange(n - 1)
    a, b, c, dd = 2 * k, 2 * k + 1, 2 * k + 2, 2 * k + 3
    idx = np.stack([a, c, b, b, c, dd], axis=1).ravel()
    col = np.tile(np.asarray(color, np.float32), (2 * n, 1))
    mid = pts[n // 2]
    add(mid[0], mid[1], layer, material, pos, nrm, uv, col, _orient(pos, idx, nrm))


def boxes(add, centers, sizes, yaws, bases, material, layer, color=(1, 1, 1, 0), where=None):
    """Boites orientees (cheminees, climatiseurs...). bases = altitude du bas."""
    allpos, allnrm, alluv, allidx = [], [], [], []
    for (cx, cz), (sx, sy, sz), yaw, y0 in zip(centers, sizes, yaws, bases):
        c, s = np.cos(yaw), np.sin(yaw)
        ux, uz = np.array([c, -s]), np.array([s, c])
        hx, hz = sx / 2, sz / 2
        corners = [np.array([cx, cz]) + ux * a + uz * b for a, b in ((-hx, -hz), (hx, -hz), (hx, hz), (-hx, hz))]
        quads = []
        for k in range(4):
            p, q = corners[k], corners[(k + 1) % 4]
            quads.append([(p[0], y0, p[1]), (q[0], y0, q[1]), (p[0], y0 + sy, p[1]), (q[0], y0 + sy, q[1])])
        quads.append([(corners[0][0], y0 + sy, corners[0][1]), (corners[1][0], y0 + sy, corners[1][1]),
                      (corners[3][0], y0 + sy, corners[3][1]), (corners[2][0], y0 + sy, corners[2][1])])
        ctr = np.array([cx, y0 + sy / 2, cz])
        for qd in quads:
            qd = np.array(qd)
            n = np.cross(qd[1] - qd[0], qd[2] - qd[0])
            n /= np.linalg.norm(n) + 1e-9
            if n @ (qd.mean(axis=0) - ctr) < 0:
                n = -n
            bi = sum(len(x) for x in allpos)
            allpos.append(qd)
            allnrm.append(np.tile(n, (4, 1)))
            alluv.append(np.array([(0, 0), (1, 0), (0, 1), (1, 1)]))
            allidx += [bi, bi + 1, bi + 2, bi + 2, bi + 1, bi + 3]
    if not allpos:
        return
    pos = np.vstack(allpos)
    nrm = np.vstack(allnrm)
    col = np.tile(np.asarray(color, np.float32), (len(pos), 1))
    wx, wz = where if where else (centers[0][0], centers[0][1])
    add(wx, wz, layer, material, pos, nrm, np.vstack(alluv), col, _orient(pos, allidx, nrm))

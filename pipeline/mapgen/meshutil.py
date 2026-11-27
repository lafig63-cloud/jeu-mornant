import numpy as np
import shapely


def triangulate(poly):
    """Triangule un polygone (avec trous). Renvoie un tableau (n, 3, 2) oriente vers le haut (+Y)."""
    try:
        tris = shapely.constrained_delaunay_triangles(poly)
    except Exception:
        return np.zeros((0, 3, 2))
    out = []
    for t in getattr(tris, "geoms", []):
        c = np.asarray(t.exterior.coords)[:3]
        if len(c) < 3:
            continue
        out.append(c)
    if not out:
        return np.zeros((0, 3, 2))
    T = np.array(out)
    # cross(b-a, c-a).y = u.z*v.x - u.x*v.z  (x = col 0, z = col 1)
    u = T[:, 1] - T[:, 0]
    v = T[:, 2] - T[:, 0]
    cy = u[:, 1] * v[:, 0] - u[:, 0] * v[:, 1]
    flip = cy < 0
    T[flip] = T[flip][:, [0, 2, 1]]
    return T


def polyline_frames(pts):
    """Tangentes et normales laterales (vers la droite) pour une polyligne 2D (x, z)."""
    pts = np.asarray(pts, np.float64)
    d = np.diff(pts, axis=0)
    L = np.linalg.norm(d, axis=1, keepdims=True)
    L[L == 0] = 1
    d = d / L
    t = np.zeros_like(pts)
    t[0], t[-1] = d[0], d[-1]
    if len(pts) > 2:
        t[1:-1] = d[:-1] + d[1:]
    tl = np.linalg.norm(t, axis=1, keepdims=True)
    tl[tl == 0] = 1
    t = t / tl
    # vu de dessus (x a droite, z vers le bas), la droite de la direction (tx, tz) est (-tz, tx)
    right = np.stack([-t[:, 1], t[:, 0]], axis=1)
    # compensation de l'angle (largeur constante dans les virages, plafonnee)
    if len(pts) > 2:
        cosang = np.ones(len(pts))
        dd = np.einsum("ij,ij->i", d[:-1], d[1:])
        cosang[1:-1] = np.sqrt(np.clip((1 + dd) / 2, 0.35, 1))
        right = right / cosang[:, None]
    return t, right


def densify(pts, step):
    pts = np.asarray(pts, np.float64)
    out = [pts[0]]
    for a, b in zip(pts[:-1], pts[1:]):
        L = np.linalg.norm(b - a)
        n = max(int(np.ceil(L / step)), 1)
        for k in range(1, n + 1):
            out.append(a + (b - a) * k / n)
    return np.array(out)

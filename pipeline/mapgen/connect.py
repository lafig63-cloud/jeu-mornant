"""Logique du reseau routier : relie les routes qui s'arretent "dans le vide" a quelques metres
d'une autre route (impasses dues a des donnees mal jointes), et retire les petits bouts de route
isoles qui ne menent nulle part.

Les vraies impasses (lotissements, chemins d'acces aux maisons) sont gardees : on ne relie que si
la route voisine est tres proche et que le raccord ne traverse aucun batiment ni plan d'eau.
"""
from shapely.geometry import LineString, Point
from shapely.strtree import STRtree

from .features import DRIVABLE

# types de route dont une fin "dans le vide" est suspecte (pas les acces prives ni les chemins)
LINKABLE = {"motorway", "trunk", "primary", "secondary", "tertiary", "residential",
            "unclassified", "living_street"}
MAX_GAP = 16.0      # m : au-dela, on considere que c'est une vraie impasse
MIN_STUB = 18.0     # m : bout de route isole plus court que ca = retire


def fix(roads, buildings, water, log=print):
    veh = [r for r in roads if r["kind"] in DRIVABLE | {"track"} and not r.get("tunnel")]
    if not veh:
        return roads
    lines = [r["xz"] for r in veh]
    tree = STRtree(lines)

    def touches(i, p, tol=1.2):
        for j in tree.query(p.buffer(tol)):
            j = int(j)
            if j != i and lines[j].distance(p) < tol:
                return True
        return False

    obstacles = [b["xz"] for b in buildings] + [w["xz"] for w in water]
    otree = STRtree(obstacles) if obstacles else None

    added, removed = [], set()
    for i, r in enumerate(veh):
        if r["kind"] not in LINKABLE or r.get("bridge"):
            continue
        L = lines[i]
        ends = [Point(L.coords[0]), Point(L.coords[-1])]
        free = [not touches(i, p) for p in ends]
        # petit bout isole des deux cotes : on l'enleve (souvent un reste de donnees)
        if all(free) and L.length < MIN_STUB:
            removed.add(id(r))
            continue
        for k, p in enumerate(ends):
            if not free[k]:
                continue
            # direction de la route a son extremite : on prefere un raccord dans son prolongement
            q0 = L.coords[1] if k == 0 else L.coords[-2]
            dx, dz = p.x - q0[0], p.y - q0[1]
            n = (dx * dx + dz * dz) ** 0.5 or 1.0
            dx, dz = dx / n, dz / n
            best, best_q, best_score = None, None, 1e9
            for j in tree.query(p.buffer(MAX_GAP)):
                j = int(j)
                if j == i or veh[j].get("bridge"):
                    continue
                q = lines[j].interpolate(lines[j].project(p))
                d = p.distance(q)
                if d < 1.2 or d > MAX_GAP:
                    continue
                ax, az = (q.x - p.x) / d, (q.y - p.y) / d
                along = ax * dx + az * dz       # 1 = tout droit, -1 = demi-tour
                if along < -0.2:
                    continue
                score = d * (1.6 - along)
                if score < best_score:
                    best, best_q, best_score = j, q, score
            if best is None:
                continue
            link = LineString([(p.x, p.y), (best_q.x, best_q.y)])
            if otree is not None:
                blocked = False
                for o in otree.query(link):
                    if obstacles[int(o)].intersects(link):
                        blocked = True
                        break
                if blocked:
                    continue
            nr = dict(r)
            nr["xz"] = link
            nr["bridge"] = False
            nr["synthetic"] = True
            # le raccord prend le plus petit gabarit des deux routes
            nr["w"] = min(float(r.get("w") or 4.0), float(veh[best].get("w") or 4.0))
            added.append(nr)
    out = [r for r in roads if id(r) not in removed] + added
    log(f"  logique du reseau : {len(added)} routes raccordees, {len(removed)} bouts isoles retires")
    return out

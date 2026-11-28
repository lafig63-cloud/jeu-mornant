"""Lieux reels (commerces, mairie, ecoles...) exportes pour le jeu : base des futures quetes."""
import hashlib
import unicodedata

import numpy as np
from shapely.geometry import Point
from shapely.strtree import STRtree
from .features import ROAD_STYLE
from shapely.ops import nearest_points

# (mots-cles dans la categorie source, identifiant de categorie, libelle affiche)
CATEGORIES = [
    (("town_hall", "townhall", "city_hall"), "mairie", "Mairie"),
    (("bakery", "boulangerie", "pastry"), "boulangerie", "Boulangerie"),
    (("pharmacy", "pharmacie"), "pharmacie", "Pharmacie"),
    (("butcher",), "boucherie", "Boucherie"),
    (("supermarket", "grocery", "convenience", "hypermarket", "greengrocer", "deli", "cheese", "farm", "organic",
      "marketplace", "seafood", "wine", "beverages", "alcohol", "frozen_food", "health_food"), "supermarche", "Alimentation"),
    (("pizza", "restaurant", "fast_food", "brasserie", "kebab", "burger", "eatery", "ice_cream", "food_court", "pastry_shop"), "restaurant", "Restaurant"),
    (("bar", "pub", "cafe", "coffee"), "bar", "Bar / Café"),
    (("tobacco", "newsagent", "kiosk", "tabac"), "tabac", "Tabac - Presse"),
    (("post_office", "post"), "poste", "La Poste"),
    (("bank", "atm"), "banque", "Banque"),
    (("church", "place_of_worship", "worship", "chapel", "religious"), "eglise", "Église"),
    (("school", "college", "kindergarten", "education"), "ecole", "École"),
    (("doctor", "doctors", "dentist", "hospital", "clinic", "medical", "veterinary", "optometrist", "physiotherap", "physiotherapist", "health", "nurse", "medicine", "dental", "surgery"), "sante", "Santé"),
    (("hair", "barber", "beauty", "salon"), "coiffeur", "Coiffeur / Beauté"),
    (("car_repair", "auto", "automotive", "car_dealer", "garage", "tire", "tyres", "car", "car_parts", "motorcycle", "car_wash"), "garage", "Garage auto"),
    (("fuel", "gas_station", "petrol"), "station", "Station-service"),
    (("police", "gendarmerie", "police_station"), "gendarmerie", "Gendarmerie"),
    (("fire_station", "pompiers"), "pompiers", "Pompiers"),
    (("library",), "bibliotheque", "Bibliothèque"),
    (("museum", "gallery", "attraction", "monument", "historic"), "patrimoine", "Patrimoine"),
    (("hotel", "guest_house", "bed_and_breakfast", "camp", "campground", "lodging"), "hebergement", "Hébergement"),
    (("sport", "sports", "stadium", "gym", "fitness", "fitness_centre", "sports_centre", "sports_hall", "swimming",
      "swimming_pool", "tennis", "football", "dojo", "dance"), "sport", "Sport"),
    (("park", "playground", "garden"), "parc", "Parc"),
    (("florist", "clothing", "clothes", "shoe", "shoes", "store", "shop", "boutique", "optician", "jewel", "jewelry", "hardware",
      "shopping", "doityourself", "furniture", "electronics", "bicycle", "books", "gift", "variety_store", "mall",
      "department_store", "pet", "toys", "interior_decoration", "garden_centre", "computer", "mobile_phone", "copyshop",
      "stationery", "chocolate", "confectionery", "tea", "kitchen", "houseware", "second_hand", "charity", "cosmetics",
      "perfumery", "photo", "music", "art", "craft", "fabric", "bed", "paint", "trade", "agrarian"), "commerce", "Commerce"),
]


def categorize(raw):
    """raw : categorie principale d'abord, puis categories plus generales (separees par des espaces).
    On compare mot a mot ("bar" ne doit pas reconnaitre "barber" ni "public_safety_service")."""
    for word in (raw or "").lower().split():
        parts = set(word.split("_"))
        for keys, cid, label in CATEGORIES:
            for k in keys:
                if k == word or ("_" not in k and k in parts):
                    return cid, label
    return "service", "Service"


def _slug(name):
    s = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode().lower()
    s = "".join(c if c.isalnum() else "_" for c in s).strip("_")
    while "__" in s:
        s = s.replace("__", "_")
    return s[:40] or "lieu"


# categories qui ont une enseigne sur la facade (texte = vrai nom du lieu)
SIGN_CATS = {"mairie", "boulangerie", "pharmacie", "boucherie", "supermarche", "restaurant", "bar", "tabac",
             "poste", "banque", "coiffeur", "garage", "commerce", "hebergement", "bibliotheque", "gendarmerie",
             "pompiers", "ecole", "station"}


def _facade_frame(ring, q, poly):
    """Point de la facade le plus proche de q, avec la direction du mur et la normale vers l'exterieur."""
    s = ring.project(q)
    d = ring.interpolate(s)
    a, b = ring.interpolate(max(s - 0.6, 0.0)), ring.interpolate(min(s + 0.6, ring.length))
    t = np.array([b.x - a.x, b.y - a.y])
    t = t / (np.linalg.norm(t) + 1e-9)
    n = np.array([t[1], -t[0]])
    if poly.contains(Point(d.x + n[0] * 0.3, d.y + n[1] * 0.3)):
        n = -n
    return np.array([d.x, d.y]), t, n


def _free_facade_point(ring, q, poly, bpolys, btree, self_idx):
    """Point de facade le plus proche de q qui donne vraiment sur l'exterieur : pas un mur
    mitoyen colle au voisin (sinon l'enseigne se retrouvait dans la maison d'a cote), et un
    pan de mur assez long pour la devanture."""
    best, best_d = None, 1e9
    L = ring.length
    s = 0.0
    while s < L:
        p = ring.interpolate(s)
        c, t, n = _facade_frame(ring, p, poly)
        ok = True
        for off in (1.0, 2.5):
            out = Point(c[0] + n[0] * off, c[1] + n[1] * off)
            for j in btree.query(out):
                j = int(j)
                if j != self_idx and bpolys[j].contains(out):
                    ok = False
                    break
            if not ok:
                break
        if ok:
            # pan de mur droit d'au moins 3 m autour du point
            a = ring.interpolate(max(s - 1.5, 0.0))
            b = ring.interpolate(min(s + 1.5, L))
            straight = abs((b.x - a.x) * n[0] + (b.y - a.y) * n[1]) < 0.5
            d = p.distance(q) + (0.0 if straight else 4.0)
            if d < best_d:
                best, best_d = p, d
        s += 1.0
    return best if best is not None else q


def export(places, terrain, buildings, network, rect):
    out, seen = [], set()
    bpolys = [b["xz"] for b in buildings]
    btree = STRtree(bpolys) if bpolys else None
    road_lines = [r["xz"] for r in network.veh]
    rtree = STRtree(road_lines) if road_lines else None
    x0, z0, x1, z1 = rect.bounds
    for p in places:
        x, z = p["xz"]
        if not (x0 < x < x1 and z0 < z < z1) or not p.get("name"):
            continue
        cid, label = categorize(p.get("category"))
        key = (p["name"].lower(), round(x / 20), round(z / 20))
        if key in seen:
            continue
        seen.add(key)
        pt = Point(x, z)
        bidx = None
        door = (x, z)
        frame = None
        if btree is not None:
            hits = [int(j) for j in btree.query(pt.buffer(8.0)) if bpolys[int(j)].distance(pt) < 8.0]
            if hits:
                bidx = min(hits, key=lambda j: bpolys[j].distance(pt))
                ring = bpolys[bidx].exterior
                # porte : sur la facade qui donne sur la rue principale du batiment
                # (une vraie rue nommee plutot qu'une allee de service ou un chemin derriere)
                bp = bpolys[bidx]
                q = None
                if not bp.contains(pt) and bp.exterior.distance(pt) < 6.0:
                    q = pt     # point OSM pose devant l'entree : on le suit
                elif rtree is not None:
                    best, best_score = None, 1e9
                    for j in rtree.query(bp.buffer(45.0)):
                        r = network.veh[int(j)]
                        dist = r["xz"].distance(bp)
                        if dist > 45.0:
                            continue
                        minor = r["kind"] in ("service", "track", "footway", "path", "cycleway", "steps")
                        score = dist + (25.0 if minor else 0.0) - (6.0 if r.get("name") else 0.0) \
                            - ROAD_STYLE[r["kind"]][1] * 0.8
                        if score < best_score:
                            best, best_score = r["xz"], score
                    if best is not None:
                        q = nearest_points(best, bp)[0]
                if q is not None:
                    q = _free_facade_point(ring, q, bp, bpolys, btree, bidx)
                    d = ring.interpolate(ring.project(q))
                    frame = _facade_frame(ring, q, bp)
                    n = frame[2]
                    door = (d.x + n[0] * 1.2, d.y + n[1] * 1.2)
        y = float(terrain.sample(door[0], door[1]))
        uid = _slug(p["name"]) + "_" + hashlib.md5(f"{p['name']}{x:.0f}{z:.0f}".encode()).hexdigest()[:4]
        item = {"id": uid, "name": p["name"], "category": cid, "label": label,
                "pos": [round(door[0], 2), round(y, 2), round(door[1], 2)],
                "building": bidx, "source": p.get("source", "")}
        if frame is not None and cid in SIGN_CATS:
            item["_frame"] = frame
        out.append(item)
    # enseignes : au-dessus de la porte, reparties le long du mur quand plusieurs lieux
    # partagent le meme batiment
    by_b = {}
    for it in out:
        if "_frame" in it:
            by_b.setdefault(it["building"], []).append(it)
    for group in by_b.values():
        # plusieurs lieux dans le meme batiment : on ne decale que ceux poses au meme endroit
        frames = [it.pop("_frame") for it in group]
        for k, it in enumerate(group):
            c, t, n = frames[k]
            same = [j for j in range(len(group)) if np.linalg.norm(frames[j][0] - c) < 3.5]
            m = len(same)
            rank = same.index(k)
            pos = c + t * (rank - (m - 1) / 2) * 3.4 + n * 0.16
            gy = float(terrain.sample(c[0], c[1]))
            it["sign"] = {"pos": [round(pos[0], 2), round(gy + 2.8, 2), round(pos[1], 2)],
                          "yaw": round(float(np.arctan2(n[0], n[1])), 3)}
    return out

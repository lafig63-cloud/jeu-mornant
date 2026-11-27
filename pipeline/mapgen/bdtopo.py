"""Attributs des batiments depuis l'IGN BD TOPO (Licence Ouverte Etalab 2.0).

Pour chaque batiment de la carte, on recupere s'il existe dans la BD TOPO :
  - la hauteur mesuree (hauteur) et le nombre d'etages ;
  - la hauteur du toit (altitude max - altitude min du toit) -> pente reelle du toit ;
  - le materiau des murs (pierre, brique, beton...) et de la toiture (tuiles, ardoises, zinc...) ;
  - l'usage (residentiel, religieux, commercial, industriel, agricole...).

Service : WFS de la Geoplateforme IGN (data.geopf.fr). Il n'est pas joignable depuis tous les
reseaux : en cas d'echec, le generateur continue sans ces informations (hauteurs estimees).
"""
import json
import os

import requests
from shapely.geometry import shape
from shapely.strtree import STRtree

WFS = "https://data.geopf.fr/wfs/ows"
LAYER = "BDTOPO_V3:batiment"
UA = {"User-Agent": "jeu-mornant-mapgen/1.0"}

# codes BD TOPO -> categorie simplifiee (les deux premiers chiffres = materiau principal)
WALLS = {"01": "stone", "02": "stone", "03": "concrete", "04": "brick", "05": "concrete",
         "06": "wood", "07": "concrete", "08": "metal", "09": "other"}
ROOFS = {"01": "tiles", "02": "slate", "03": "metal", "04": "concrete", "05": "glass",
         "06": "other", "09": "other"}


def fetch(bbox_lonlat, cache_dir):
    """Renvoie la liste des entites (GeoJSON) de la BD TOPO dans la zone, ou [] si indisponible."""
    os.makedirs(cache_dir, exist_ok=True)
    cache = os.path.join(cache_dir, "bdtopo_batiment.geojson")
    if os.path.exists(cache):
        with open(cache, encoding="utf-8") as f:
            return json.load(f)["features"]
    lon0, lat0, lon1, lat1 = bbox_lonlat
    feats, start, page = [], 0, 5000
    try:
        while True:
            params = {"SERVICE": "WFS", "VERSION": "2.0.0", "REQUEST": "GetFeature", "TYPENAMES": LAYER,
                      "OUTPUTFORMAT": "application/json", "SRSNAME": "EPSG:4326",
                      "BBOX": f"{lat0},{lon0},{lat1},{lon1},urn:ogc:def:crs:EPSG::4326",
                      "COUNT": page, "STARTINDEX": start}
            r = requests.get(WFS, params=params, headers=UA, timeout=120)
            r.raise_for_status()
            batch = r.json().get("features", [])
            feats += batch
            if len(batch) < page:
                break
            start += page
    except Exception as e:  # reseau bloque, service indisponible...
        print(f"  !! BD TOPO indisponible ({type(e).__name__}) : hauteurs et materiaux estimes")
        return []
    with open(cache, "w", encoding="utf-8") as f:
        json.dump({"type": "FeatureCollection", "features": feats}, f)
    return feats


def _code(v, table):
    if not v:
        return None
    return table.get(str(v)[:2])


def enrich(buildings, feats, frame):
    """Complete les batiments (deja projetes, cle "xz") avec les attributs BD TOPO. Renvoie le nombre apparie."""
    if not feats or not buildings:
        return 0
    polys, props = [], []
    for f in feats:
        try:
            g = frame.geom_to_xz(shape(f["geometry"]))
        except Exception:
            continue
        for p in getattr(g, "geoms", [g]):
            if not p.is_empty and p.area > 4:
                polys.append(p)
                props.append(f.get("properties") or {})
    if not polys:
        return 0
    tree = STRtree(polys)
    n = 0
    for b in buildings:
        poly = b["xz"]
        best, best_a = None, 0.0
        for j in tree.query(poly):
            j = int(j)
            a = polys[j].intersection(poly).area
            if a > best_a:
                best, best_a = j, a
        if best is None or best_a < 0.4 * min(poly.area, polys[best].area):
            continue
        pr = props[best]
        h = pr.get("hauteur")
        if h and float(h) > 1.5:
            b["height"] = float(h)
        lv = pr.get("nombre_d_etages")
        if lv:
            b["levels"] = int(lv)
        tmin, tmax = pr.get("altitude_minimale_toit"), pr.get("altitude_maximale_toit")
        if tmin is not None and tmax is not None:
            b["roof_h"] = max(float(tmax) - float(tmin), 0.0)
        b["wall_mat"] = _code(pr.get("materiaux_des_murs"), WALLS)
        b["roof_mat"] = _code(pr.get("materiaux_de_la_toiture"), ROOFS)
        usage = (pr.get("usage_1") or "").lower()
        b["usage"] = usage
        nature = (pr.get("nature") or "").lower()
        if "religieux" in usage or "eglise" in nature or "église" in nature or "chapelle" in nature:
            b["kind"] = "church"
        elif "industriel" in usage or "industriel" in nature:
            b.setdefault("kind", "industrial")
        elif "agricole" in usage:
            b["kind"] = b.get("kind") or "farm"
        n += 1
    return n

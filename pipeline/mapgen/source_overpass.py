"""Source OpenStreetMap directe via l'API Overpass (donnees OSM brutes, les plus a jour).

(c) les contributeurs d'OpenStreetMap, licence ODbL.
"""
import hashlib
import json
import os
import time

import requests
from shapely.geometry import LineString, Polygon, MultiPolygon, Point
from shapely.ops import polygonize, unary_union

from .features import normalize_road_kind, normalize_landuse, parse_float

ENDPOINTS = ["https://overpass-api.de/api/interpreter",
             "https://overpass.private.coffee/api/interpreter",
             "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
             "https://overpass.kumi.systems/api/interpreter"]
UA = {"User-Agent": "jeu-monde-ouvert-pipeline/1.0"}


def _run(query, cache_file):
    if os.path.exists(cache_file):
        with open(cache_file, encoding="utf-8") as f:
            return json.load(f)
    last = None
    for attempt in range(5):
        for url in ENDPOINTS:
            try:
                print(f"  Overpass : requete vers {url} ...", flush=True)
                r = requests.post(url, data={"data": query}, headers=UA, timeout=200)
                r.raise_for_status()
                js = r.json()
                with open(cache_file, "w", encoding="utf-8") as f:
                    json.dump(js, f)
                return js
            except requests.exceptions.ProxyError as e:  # reseau bloque : inutile d'insister
                raise RuntimeError(f"acces reseau refuse ({e})")
            except Exception as e:  # serveur surcharge : on reessaie
                last = e
                print(f"    echec ({e}), nouvel essai...")
                time.sleep(10 * (attempt + 1))
    raise RuntimeError(f"Overpass injoignable : {last}")


def _way_line(el):
    pts = [(p["lon"], p["lat"]) for p in el.get("geometry", []) if p]
    return LineString(pts) if len(pts) >= 2 else None


def _way_poly(el):
    pts = [(p["lon"], p["lat"]) for p in el.get("geometry", []) if p]
    if len(pts) >= 4 and pts[0] == pts[-1]:
        p = Polygon(pts)
        return p if p.is_valid else p.buffer(0)
    return None


def _relation_poly(el):
    outer, inner = [], []
    for m in el.get("members", []):
        if m.get("type") != "way" or not m.get("geometry"):
            continue
        pts = [(p["lon"], p["lat"]) for p in m["geometry"] if p]
        if len(pts) < 2:
            continue
        (inner if m.get("role") == "inner" else outer).append(LineString(pts))
    if not outer:
        return None
    o = unary_union(list(polygonize(unary_union(outer))))
    if inner:
        o = o.difference(unary_union(list(polygonize(unary_union(inner)))))
    return o if not o.is_empty else None


def _polys(g):
    if g is None:
        return []
    if isinstance(g, Polygon):
        return [g]
    if isinstance(g, MultiPolygon):
        return list(g.geoms)
    if hasattr(g, "geoms"):
        return [x for x in g.geoms if isinstance(x, Polygon)]
    return []


def fetch_boundary(town, cache_dir):
    q = f"""[out:json][timeout:120];
relation["boundary"="administrative"]["admin_level"="8"]["ref:INSEE"="{town['insee']}"];
out geom;"""
    js = _run(q, os.path.join(cache_dir, "overpass_boundary.json"))
    for el in js.get("elements", []):
        g = _relation_poly(el)
        if g is not None:
            return max(_polys(g), key=lambda p: p.area) if not isinstance(g, Polygon) else g
    return None


def _query(b):
    return f"""[out:json][timeout:240][maxsize:536870912];
(
  way["highway"]({b});
  way["building"]({b}); relation["building"]({b});
  way["landuse"]({b}); relation["landuse"]({b});
  way["natural"]({b}); relation["natural"]({b});
  way["leisure"]({b}); relation["leisure"]({b});
  way["amenity"~"parking|school|grave_yard|marketplace"]({b});
  way["place"="square"]({b}); relation["place"="square"]({b});
  relation["highway"="pedestrian"]({b});
  way["waterway"]({b});
  way["railway"="rail"]({b});
  node["natural"="tree"]({b});
  node["name"]["amenity"]({b}); node["name"]["shop"]({b}); node["name"]["tourism"]({b}); node["name"]["office"]({b});
  node["name"]["leisure"~"fitness_centre|sports_centre|sports_hall|swimming_pool|stadium|dance"]({b});
  way["name"]["leisure"~"fitness_centre|sports_centre|sports_hall|swimming_pool|stadium"]({b});
  node["name"]["craft"]({b}); node["name"]["healthcare"]({b});
  way["name"]["amenity"]({b}); way["name"]["shop"]({b}); way["name"]["tourism"]({b});
);
out geom;"""


def fetch(bbox, cache_dir, tiles=3):
    """La zone est decoupee en tiles x tiles morceaux : des requetes plus petites passent
    meme quand les serveurs Overpass sont charges (chaque morceau est mis en cache)."""
    xmin, ymin, xmax, ymax = bbox
    seen = set()
    elements = []
    for j in range(tiles):
        for i in range(tiles):
            x0 = xmin + (xmax - xmin) * i / tiles
            x1 = xmin + (xmax - xmin) * (i + 1) / tiles
            y0 = ymin + (ymax - ymin) * j / tiles
            y1 = ymin + (ymax - ymin) * (j + 1) / tiles
            b = f"{y0},{x0},{y1},{x1}"
            q = _query(b)
            qh = hashlib.md5(q.encode()).hexdigest()[:8]   # requete modifiee -> nouveau telechargement
            part = _run(q, os.path.join(cache_dir, f"overpass_features_{tiles}_{i}_{j}_{qh}.json"))
            for el in part.get("elements", []):
                key = (el["type"], el["id"])
                if key not in seen:
                    seen.add(key)
                    elements.append(el)
            print(f"  Overpass : morceau {j * tiles + i + 1}/{tiles * tiles} ({len(elements)} objets)", flush=True)
    js = {"elements": elements}
    data = {k: [] for k in ("roads", "buildings", "landuse", "water", "waterways", "railways", "trees", "places")}
    for el in js.get("elements", []):
        t = el.get("tags", {})
        typ = el["type"]
        poi_cat = " ".join(t.get(k, "") for k in ("amenity", "shop", "tourism", "leisure", "healthcare", "craft", "office")).strip()
        if t.get("name") and poi_cat and typ in ("node", "way"):
            if typ == "node":
                pt = Point(el["lon"], el["lat"])
            else:
                g = _way_poly(el) or _way_line(el)
                pt = g.centroid if g is not None else None
            if pt is not None:
                data["places"].append({"geom": pt, "name": t["name"], "category": poi_cat, "source": "OSM"})
        if typ == "node":
            if t.get("natural") == "tree":
                data["trees"].append((el["lon"], el["lat"]))
            continue
        if "highway" in t and typ == "way":
            kind = normalize_road_kind(t["highway"])
            line = _way_line(el)
            if t.get("area") == "yes" and t["highway"] in ("pedestrian", "footway", "service"):
                # place pietonne, parvis : une zone paveee
                for p in _polys(_way_poly(el)):
                    data["landuse"].append({"geom": p, "kind": "plaza"})
                continue
            if kind and line is not None and t.get("area") != "yes":
                data["roads"].append({"geom": line, "kind": kind, "name": t.get("name"),
                                      "bridge": t.get("bridge") not in (None, "no"),
                                      "tunnel": t.get("tunnel") not in (None, "no", "building_passage"),
                                      "width": parse_float(t.get("width")),
                                      "oneway": {"yes": 1, "1": 1, "true": 1, "-1": -1}.get(t.get("oneway"),
                                                 1 if t.get("junction") == "roundabout" else 0),
                                      "maxspeed": parse_float((t.get("maxspeed") or "").replace("FR:urban", "50")
                                                              .replace("FR:rural", "80").replace("FR:zone30", "30"))})
            continue
        if t.get("railway") == "rail" and typ == "way":
            line = _way_line(el)
            if line is not None and t.get("tunnel") in (None, "no"):
                data["railways"].append({"geom": line})
            continue
        if "waterway" in t and typ == "way":
            line = _way_line(el)
            if line is not None and t["waterway"] in ("stream", "river", "canal", "drain", "ditch") \
                    and t.get("tunnel") in (None, "no"):
                w = parse_float(t.get("width")) or {"river": 8.0, "canal": 4.0}.get(t["waterway"], 1.5)
                data["waterways"].append({"geom": line, "kind": t["waterway"], "width": w})
            continue
        geom = _way_poly(el) if typ == "way" else _relation_poly(el)
        if geom is None:
            continue
        if "building" in t and t.get("location") != "underground":
            for p in _polys(geom):
                data["buildings"].append({
                    "geom": p, "kind": t.get("building", "yes"),
                    "height": parse_float(t.get("height")),
                    "levels": parse_float(t.get("building:levels")),
                    "min_height": parse_float(t.get("min_height")),
                    "roof_shape": t.get("roof:shape"), "name": t.get("name")})
            continue
        if t.get("natural") == "water" or t.get("leisure") == "swimming_pool" or t.get("landuse") in ("reservoir", "basin"):
            kind = "pool" if t.get("leisure") == "swimming_pool" else "water"
            for p in _polys(geom):
                data["water"].append({"geom": p, "kind": kind})
            continue
        kind = None
        if t.get("place") == "square" or t.get("amenity") == "marketplace" or t.get("highway") == "pedestrian":
            kind = "plaza"
        for key in ("landuse", "natural", "leisure"):
            if kind:
                break
            if key in t:
                kind = normalize_landuse(t[key])
                if kind:
                    break
        if kind is None and t.get("amenity") == "parking":
            kind = "parking"
        elif kind is None and t.get("amenity") == "school":
            kind = "school"
        elif kind is None and t.get("amenity") == "grave_yard":
            kind = "cemetery"
        if kind:
            for p in _polys(geom):
                data["landuse"].append({"geom": p, "kind": kind})
    return data

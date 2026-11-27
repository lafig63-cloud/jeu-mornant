"""Format commun des donnees, quelle que soit la source (Overpass/OSM ou Overture).

Chaque source renvoie un dictionnaire :
  roads     : [{geom: LineString lon/lat, kind, name, bridge, tunnel, width}]
  buildings : [{geom: Polygon lon/lat, kind, height, levels, min_height, roof_shape, name}]
  landuse   : [{geom: Polygon, kind}]   kind dans LANDUSE_COLORS
  water     : [{geom: Polygon, kind}]   (lacs, rivieres larges, piscines)
  waterways : [{geom: LineString, kind, width}]  (ruisseaux)
  railways  : [{geom: LineString}]
  trees     : [(lon, lat)]  arbres isoles (OSM uniquement)
"""
import json
from shapely.geometry import shape, mapping

# Largeur (m) et "rang" (le rang decide qui passe dessus aux croisements)
ROAD_STYLE = {
    "motorway":      (12.0, 9), "trunk": (10.0, 8), "primary": (8.0, 7),
    "secondary":     (7.0, 6), "tertiary": (6.5, 5), "residential": (5.5, 4),
    "unclassified":  (5.0, 4), "living_street": (5.0, 4), "pedestrian": (5.0, 3),
    "service":       (3.5, 3), "track": (3.0, 2),
    "footway":       (1.8, 1), "path": (1.6, 1), "cycleway": (2.0, 1),
    "bridleway":     (1.6, 1), "steps": (1.8, 1),
}
DRIVABLE = {"motorway", "trunk", "primary", "secondary", "tertiary", "residential",
            "unclassified", "living_street", "service"}
# Types de route avec une ligne au centre
CENTER_LINE = {"motorway", "trunk", "primary", "secondary", "tertiary"}


def normalize_road_kind(kind):
    if not kind:
        return None
    kind = kind.replace("_link", "")
    if kind in ("unknown", "road"):
        return "unclassified"
    if kind in ("corridor", "sidewalk", "crossing"):
        return "footway"
    return kind if kind in ROAD_STYLE else None


# Couleurs de la texture du sol (RGB) + priorite d'affichage (plus haut = dessine apres)
LANDUSE_COLORS = {
    "meadow":      ((128, 160, 78), 1),
    "grass":       ((118, 158, 70), 2),
    "farmland":    ((176, 168, 96), 1),
    "orchard":     ((104, 140, 64), 3),
    "vineyard":    ((140, 146, 78), 3),
    "greenhouse":  ((200, 204, 200), 4),
    "allotments":  ((120, 140, 76), 3),
    "shrub":       ((96, 124, 64), 2),
    "forest":      ((58, 94, 48), 3),
    "barren":      ((160, 146, 120), 1),
    "wetland":     ((96, 128, 96), 2),
    "urban":       ((150, 148, 132), 0),
    "residential": ((158, 156, 136), 1),
    "industrial":  ((150, 148, 142), 2),
    "commercial":  ((156, 150, 140), 2),
    "farmyard":    ((150, 140, 112), 2),
    "park":        ((108, 156, 72), 4),
    "pitch":       ((92, 150, 64), 5),
    "playground":  ((180, 160, 120), 5),
    "cemetery":    ((128, 136, 112), 4),
    "school":      ((166, 160, 140), 3),
    "plaza":       ((176, 170, 156), 5),
    "parking":     ((128, 128, 128), 5),
    "quarry":      ((180, 172, 156), 4),
    "construction": ((168, 150, 120), 4),
}


def normalize_landuse(kind):
    alias = {
        "wood": "forest", "scrub": "shrub", "heath": "shrub", "grassland": "meadow",
        "crop": "farmland", "greenhouse_horticulture": "greenhouse", "village_green": "grass",
        "recreation_ground": "park", "garden": "park", "sports_centre": "pitch", "track": "pitch",
        "retail": "commercial", "brownfield": "construction", "greenfield": "construction",
        "landfill": "quarry", "bare_rock": "barren", "sand": "barren", "scree": "barren",
        "university": "school", "college": "school", "kindergarten": "school",
        "camp_site": "park", "golf_course": "grass", "flowerbed": "grass",
        "religious": "plaza", "pedestrian": "plaza", "plant_nursery": "orchard",
        "military": "industrial", "railway": "industrial", "garages": "parking",
    }
    kind = alias.get(kind, kind)
    return kind if kind in LANDUSE_COLORS else None


def save_geojson(data, path):
    out = {}
    for layer, items in data.items():
        if layer == "trees":
            out[layer] = items
            continue
        feats = []
        for it in items:
            props = {k: v for k, v in it.items() if k != "geom"}
            feats.append({"type": "Feature", "geometry": mapping(it["geom"]), "properties": props})
        out[layer] = {"type": "FeatureCollection", "features": feats}
    with open(path, "w", encoding="utf-8") as f:
        json.dump(out, f)


def load_geojson(path):
    with open(path, encoding="utf-8") as f:
        raw = json.load(f)
    data = {}
    for layer, fc in raw.items():
        if layer == "trees":
            data[layer] = [tuple(p) for p in fc]
            continue
        data[layer] = [dict(f["properties"], geom=shape(f["geometry"])) for f in fc["features"]]
    return data


def parse_float(v):
    if v is None:
        return None
    try:
        s = str(v).lower().replace("m", "").replace(",", ".").strip()
        return float(s.split(";")[0])
    except ValueError:
        return None

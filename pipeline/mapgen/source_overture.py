"""Source Overture Maps (https://overturemaps.org), hebergee en libre acces sur AWS S3.

Les routes, l'eau et la plupart des batiments d'Overture viennent d'OpenStreetMap
(licence ODbL). C'est une alternative quand l'API Overpass n'est pas joignable.
"""
import os
import shapely
from shapely import wkb
from shapely.geometry import LineString, Polygon, MultiPolygon
from shapely.ops import substring

from .features import normalize_road_kind, normalize_landuse, parse_float

BUCKET = "overturemaps-us-west-2"
DEFAULT_RELEASE = "2026-11-18.0"


def _fs():
    import pyarrow.fs as pafs
    return pafs.S3FileSystem(anonymous=True, region="us-west-2")


def latest_release():
    try:
        sel = _fs().get_file_info(__import__("pyarrow.fs", fromlist=["FileSelector"]).FileSelector(f"{BUCKET}/release/"))
        rel = sorted(i.base_name for i in sel if i.type.name == "Directory")
        return rel[-1] if rel else DEFAULT_RELEASE
    except Exception:
        return DEFAULT_RELEASE


def _query(theme, typ, bbox, cache_dir, release, columns=None):
    import pyarrow.dataset as ds
    import pyarrow.compute as pc
    import pyarrow.parquet as pq
    cache = os.path.join(cache_dir, f"overture_{typ}.parquet")
    if os.path.exists(cache):
        return pq.read_table(cache).to_pylist()
    xmin, ymin, xmax, ymax = bbox
    print(f"  Overture : telechargement {theme}/{typ} ...", flush=True)
    d = ds.dataset(f"{BUCKET}/release/{release}/theme={theme}/type={typ}/", filesystem=_fs(), format="parquet")
    flt = ((pc.field("bbox", "xmin") < xmax) & (pc.field("bbox", "xmax") > xmin) &
           (pc.field("bbox", "ymin") < ymax) & (pc.field("bbox", "ymax") > ymin))
    tb = d.to_table(filter=flt, columns=columns)
    pq.write_table(tb, cache)
    return tb.to_pylist()


def fetch_boundary(town, search_bbox, cache_dir, release=None):
    release = release or latest_release()
    rows = _query("divisions", "division_area", search_bbox, cache_dir, release,
                  columns=["id", "names", "subtype", "country", "geometry", "bbox"])
    best = None
    for r in rows:
        if r["subtype"] != "locality" or r.get("country") != "FR":
            continue
        if (r["names"] or {}).get("primary", "").lower() == town["name"].lower():
            g = wkb.loads(r["geometry"])
            if best is None or g.area > best.area:
                best = g
    return best


def _flag_ranges(flags, name):
    """Renvoie la liste des intervalles [a, b] (0..1) ou le drapeau s'applique."""
    out = []
    for f in flags or []:
        if name in (f.get("values") or []):
            out.append(tuple(f["between"]) if f.get("between") else (0.0, 1.0))
    return out


def _split_by_flags(line, flags):
    """Decoupe une route en morceaux (geom, pont, tunnel)."""
    cuts = {0.0, 1.0}
    br = _flag_ranges(flags, "is_bridge")
    tu = _flag_ranges(flags, "is_tunnel")
    for a, b in br + tu:
        cuts.update((a, b))
    cuts = sorted(cuts)
    pieces = []
    for a, b in zip(cuts[:-1], cuts[1:]):
        if b - a < 1e-6:
            continue
        mid = (a + b) / 2
        is_br = any(x <= mid <= y for x, y in br)
        is_tu = any(x <= mid <= y for x, y in tu)
        g = line if (a == 0.0 and b == 1.0) else substring(line, a, b, normalized=True)
        if isinstance(g, LineString) and g.length > 0:
            pieces.append((g, is_br, is_tu))
    return pieces


def _polys(g):
    if isinstance(g, Polygon):
        return [g]
    if isinstance(g, MultiPolygon):
        return list(g.geoms)
    return []


def _oneway_speed(r):
    """Sens unique (+1 dans le sens du trace, -1 en sens inverse, 0 double sens) et vitesse maxi (km/h)."""
    oneway = 0
    for a in (r.get("access_restrictions") or []):
        w = a.get("when") or {}
        if a.get("access_type") == "denied" and w.get("heading") and not w.get("mode") \
                and not w.get("using") and not w.get("vehicle") and not w.get("during"):
            oneway = 1 if w["heading"] == "backward" else -1
    speed = None
    for sl in (r.get("speed_limits") or []):
        m = sl.get("max_speed")
        if m and m.get("value") and not sl.get("when"):
            v = float(m["value"]) * (1.609 if m.get("unit") == "mph" else 1.0)
            speed = v if speed is None else min(speed, v)
    return oneway, speed


def fetch(bbox, cache_dir, release=None):
    release = release or latest_release()
    print(f"  Overture release {release}")
    data = {k: [] for k in ("roads", "buildings", "landuse", "water", "waterways", "railways", "trees", "places")}

    for r in _query("transportation", "segment", bbox, cache_dir, release):
        g = wkb.loads(r["geometry"])
        if not isinstance(g, LineString):
            continue
        if r["subtype"] == "rail":
            data["railways"].append({"geom": g})
            continue
        if r["subtype"] != "road":
            continue
        kind = normalize_road_kind(r["class"])
        if kind is None:
            continue
        name = (r.get("names") or {}).get("primary")
        oneway, maxspeed = _oneway_speed(r)
        for piece, is_br, is_tu in _split_by_flags(g, r.get("road_flags")):
            data["roads"].append({"geom": piece, "kind": kind, "name": name,
                                  "bridge": is_br, "tunnel": is_tu, "width": None,
                                  "oneway": oneway, "maxspeed": maxspeed})

    for r in _query("buildings", "building", bbox, cache_dir, release):
        if r.get("is_underground"):
            continue
        g = wkb.loads(r["geometry"])
        for p in _polys(g):
            data["buildings"].append({
                "geom": p, "kind": r.get("class") or r.get("subtype") or "yes",
                "height": parse_float(r.get("height")), "levels": parse_float(r.get("num_floors")),
                "min_height": parse_float(r.get("min_height")), "roof_shape": r.get("roof_shape"),
                "name": (r.get("names") or {}).get("primary")})

    for r in _query("base", "land_cover", bbox, cache_dir, release):
        kind = normalize_landuse(r["subtype"])
        if kind:
            for p in _polys(wkb.loads(r["geometry"])):
                data["landuse"].append({"geom": p, "kind": kind})
    for r in _query("base", "land_use", bbox, cache_dir, release):
        kind = normalize_landuse(r["class"]) or normalize_landuse(r["subtype"])
        if kind:
            for p in _polys(wkb.loads(r["geometry"])):
                data["landuse"].append({"geom": p, "kind": kind})

    for r in _query("base", "water", bbox, cache_dir, release):
        g = wkb.loads(r["geometry"])
        if isinstance(g, LineString):
            if r["class"] in ("stream", "river", "canal", "drain", "ditch"):
                w = {"river": 8.0, "canal": 4.0}.get(r["class"], 1.5)
                data["waterways"].append({"geom": g, "kind": r["class"], "width": w})
        else:
            kind = "pool" if r["class"] == "swimming_pool" else "water"
            for p in _polys(g):
                data["water"].append({"geom": p, "kind": kind})
    for r in _query("places", "place", bbox, cache_dir, release,
                    columns=["id", "names", "geometry", "confidence", "operating_status", "basic_category", "taxonomy"]):
        name = (r.get("names") or {}).get("primary")
        if not name or (r.get("confidence") or 0) < 0.45 or r.get("operating_status") in ("permanently_closed", "temporarily_closed"):
            continue
        tax = r.get("taxonomy") or {}
        cat = " ".join([tax.get("primary") or "", r.get("basic_category") or ""] + list(tax.get("hierarchy") or []))
        data["places"].append({"geom": wkb.loads(r["geometry"]), "name": name, "category": cat, "source": "Overture"})
    return data

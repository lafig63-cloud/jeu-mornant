#!/usr/bin/env python3
"""Genere le monde du jeu a partir de donnees reelles.

Exemples :
    python build_world.py                      # Mornant, sources automatiques
    python build_world.py mornant givors       # plusieurs villes d'un coup
    python build_world.py --source overture --dem terrarium

Les fichiers sont ecrits dans ../game/data/world/ (le projet Godot).
"""
import argparse
import json
import os
import shutil
import sys
import time

import numpy as np
from shapely.geometry import LineString, Polygon, MultiPolygon, box, Point
from shapely.ops import unary_union, nearest_points

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

from mapgen.geo import Frame                                  # noqa: E402
from mapgen.features import (ROAD_STYLE, DRIVABLE, save_geojson, load_geojson)  # noqa: E402
from mapgen import elevation, source_overture, source_overpass  # noqa: E402
from mapgen.elevation import Grid                              # noqa: E402
from mapgen.terrain import Terrain, grid_mesh                  # noqa: E402
from mapgen.glb import MeshBuilder, write_glb                  # noqa: E402
from mapgen.roads import build_roads, build_lines, road_material  # noqa: E402
from mapgen.buildings import build_buildings                   # noqa: E402
from mapgen import bdtopo                                       # noqa: E402
from mapgen import roadgraph, connect, amenities                                    # noqa: E402
from mapgen.meshutil import triangulate                        # noqa: E402
from mapgen import landcover                                   # noqa: E402
from mapgen import ortho, lidar                                # noqa: E402
from mapgen.network import Network, SIDEWALK_W, CURB_H         # noqa: E402
from mapgen.water import Water                                 # noqa: E402
from mapgen.parcels import Parcels                             # noqa: E402
from mapgen.props import Props, N_TYPES                        # noqa: E402
from mapgen.solids import slab                                 # noqa: E402
from mapgen.pois import export as poi_export                   # noqa: E402

NO_COLOR = {"sidewalk", "paved", "parking", "water", "pool", "concrete", "rail", "track", "path",
            "hedge", "wall_low", "fence", "fence_high"}
LAYERS = ["terrain", "roads", "bridges", "sidewalks", "water", "fences", "props_solid", "buildings"]


def log(msg):
    print(msg, flush=True)


def write_map_shapes(path, data, rect):
    """Contours (batiments, eau, parcs) pour la grande carte du jeu, dessinee en vectoriel."""
    def flat(poly, tol):
        g = poly.simplify(tol, preserve_topology=True)
        if g.is_empty or not hasattr(g, "exterior"):
            return None
        c = list(g.exterior.coords)[:-1]
        if len(c) < 3:
            return None
        return [round(v, 1) for xz in c for v in xz]
    out = {"buildings": [], "water": [], "green": []}
    for b in data["buildings"]:
        if rect.intersects(b["xz"]):
            f = flat(b["xz"], 0.5)
            if f:
                out["buildings"].append(f)
    for w in data["water"]:
        for g in getattr(w["xz"], "geoms", [w["xz"]]):
            f = flat(g, 1.5)
            if f:
                out["water"].append(f)
    for lu in data["landuse"]:
        if lu.get("kind") in ("park", "pitch", "grass", "cemetery", "playground", "forest", "plaza"):
            f = flat(lu["xz"], 1.5)
            if f:
                out["green"].append([lu["kind"]] + f)
    json.dump(out, open(path, "w"), separators=(",", ":"))


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("towns", nargs="*", default=["mornant"], help="identifiants de config.json")
    ap.add_argument("--source", choices=["auto", "overpass", "overture"], default="auto",
                    help="donnees cartographiques (defaut : Overpass/OSM, sinon Overture)")
    ap.add_argument("--no-bdtopo", action="store_true", help="ne pas utiliser la BD TOPO de l'IGN")
    ap.add_argument("--dem", choices=["ign", "terrarium"], default="ign", help="source du relief")
    ap.add_argument("--out", default=os.path.join(HERE, "..", "game", "data", "world"))
    ap.add_argument("--cache", default=os.path.join(HERE, "cache"))
    args = ap.parse_args()

    cfg = json.load(open(os.path.join(HERE, "config.json"), encoding="utf-8"))
    frame = Frame(cfg["world_origin_lonlat"])
    C, S = cfg["chunk_size_m"], cfg["terrain_spacing_m"]
    towns = [dict(cfg["towns"][t], id=t) for t in args.towns]
    area_key = "_".join(sorted(args.towns))
    cache = os.path.join(args.cache, area_key)
    os.makedirs(cache, exist_ok=True)
    t0 = time.time()

    # ------------------------------------------------------------ limites
    log("1/8 Limites des communes")
    sources_used = set()
    for t in towns:
        tc = os.path.join(args.cache, t["id"])
        os.makedirs(tc, exist_ok=True)
        bfile = os.path.join(tc, "boundary.geojson")
        if os.path.exists(bfile):
            from shapely.geometry import shape
            t["boundary"] = shape(json.load(open(bfile)))
            continue
        g = None
        if args.source in ("auto", "overpass"):
            try:
                g = source_overpass.fetch_boundary(t, tc)
            except Exception as e:
                log(f"  Overpass indisponible ({e})")
                if args.source == "overpass":
                    raise
        if g is None:
            lon, lat = t["spawn_lonlat"]
            g = source_overture.fetch_boundary(t, (lon - 0.15, lat - 0.12, lon + 0.15, lat + 0.12), tc)
        if g is None:
            raise SystemExit(f"Limite de commune introuvable pour {t['name']}")
        if isinstance(g, MultiPolygon):
            g = max(g.geoms, key=lambda p: p.area)
        t["boundary"] = g
        from shapely.geometry import mapping
        json.dump(mapping(g), open(bfile, "w"))
        log(f"  {t['name']} : limite trouvee")

    union_xz = unary_union([frame.geom_to_xz(t["boundary"]) for t in towns])
    minx, minz, maxx, maxz = union_xz.bounds
    M = cfg["margin_m"]
    gx0, gz0 = np.floor((minx - M) / C) * C, np.floor((minz - M) / C) * C
    gx1, gz1 = np.ceil((maxx + M) / C) * C, np.ceil((maxz + M) / C) * C
    nx, nz = int((gx1 - gx0) / S) + 1, int((gz1 - gz0) / S) + 1
    grid = Grid(gx0, gz0, nx, nz, S)
    rect = box(gx0, gz0, gx1, gz1)
    log(f"  Zone de jeu : {(gx1 - gx0) / 1000:.1f} x {(gz1 - gz0) / 1000:.1f} km")
    corners = [frame.xz_to_lonlat(x, z) for x in (gx0, gx1) for z in (gz0, gz1)]
    bbox_ll = (min(c[0] for c in corners), min(c[1] for c in corners),
               max(c[0] for c in corners), max(c[1] for c in corners))

    # ------------------------------------------------------------ donnees
    log("2/8 Routes, batiments, eau, vegetation")
    ffile = os.path.join(cache, f"features_{args.source}.geojson")
    if os.path.exists(ffile):
        data = load_geojson(ffile)
        src_name = json.load(open(ffile + ".src"))["source"]
    else:
        data, src_name = None, None
        if args.source in ("auto", "overpass"):
            try:
                data = source_overpass.fetch(bbox_ll, cache)
                src_name = "OpenStreetMap (Overpass)"
            except Exception as e:
                log(f"  Overpass indisponible ({e}), passage a Overture Maps")
                if args.source == "overpass":
                    raise
        if data is None:
            data = source_overture.fetch(bbox_ll, cache)
            src_name = "Overture Maps (donnees OpenStreetMap)"
        save_geojson(data, ffile)
        json.dump({"source": src_name}, open(ffile + ".src", "w"))
    sources_used.add(src_name)
    log(f"  source : {src_name}")
    prepare(data, frame, rect)
    if not args.no_bdtopo:
        n = bdtopo.enrich(data["buildings"], bdtopo.fetch(bbox_ll, cache), frame)
        if n:
            sources_used.add("IGN BD TOPO")
            log(f"  IGN BD TOPO : hauteur, materiaux et usage pour {n} batiments")
    data["roads"] = connect.fix(data["roads"], data["buildings"], data["water"], log)
    log(f"  {len(data['roads'])} troncons de route, {len(data['buildings'])} batiments, "
        f"{len(data['landuse'])} zones, {len(data['water'])} plans d'eau")

    # ------------------------------------------------------------ relief
    log("3/8 Relief")
    H, dem_name = elevation.fetch(grid, frame, os.path.join(args.cache, "dem"), args.dem)
    terrain = Terrain(grid, H)
    log(f"  source : {dem_name}, altitude {H.min():.0f} a {H.max():.0f} m")
    FM, FS = cfg["far_margin_m"], cfg["far_spacing_m"]
    fgrid = Grid(gx0 - FM, gz0 - FM, int((gx1 - gx0 + 2 * FM) / FS) + 1, int((gz1 - gz0 + 2 * FM) / FS) + 1, FS)
    FH, _ = elevation.fetch(fgrid, frame, os.path.join(args.cache, "dem"), args.dem)

    log("4/9 Reseau routier, trottoirs, parcelles")
    net = Network(data["roads"], data["buildings"])
    for r in net.veh:
        if net.is_urban_road(r):
            r["flat_extra"] = SIDEWALK_W + 0.5
    water_union = unary_union([w["xz"] for w in data["water"]] +
                              [ww["xz"].buffer(max(ww["width"], 2.0) / 2) for ww in data["waterways"]])
    sidewalks = net.sidewalks(data["buildings"], [water_union])
    parcels = Parcels(net, data["buildings"], rect, sidewalks)
    log(f"  {len(net.junctions)} carrefours, {sidewalks.area / 1000:.0f} 000 m2 de trottoirs, "
        f"{len(parcels.lots)} parcelles, {len(parcels.fences)} clotures/haies/murets")

    log("5/9 Terrassement des routes et de l'eau")
    flat_roads = [r for r in data["roads"] if r["kind"] in DRIVABLE or r["kind"] in ("track", "pedestrian")]
    terrain.flatten_roads(flat_roads)
    water = Water(terrain, data, net)
    water.carve()
    # apres les plans d'eau : on recolle le terrain aux routes (pas de fosse sous un bord de route)
    terrain._seat_roads([r for r in flat_roads if not (r["bridge"] or r["tunnel"]) and "profile" in r])

    # ------------------------------------------------------------ tuiles
    chunks = {}

    def chunk_of(x, z):
        return int(np.floor(x / C)), int(np.floor(z / C))

    def add_to_chunk(x, z, layer, material, pos, nrm, uv, col, idx):
        key = chunk_of(x, z)
        L = chunks.setdefault(key, {}).setdefault(layer, {})
        if material not in L:
            L[material] = MeshBuilder(material, with_uv=True, with_color=material not in NO_COLOR)
        L[material].add(pos, nrm, idx, uv=uv, col=col)

    log("6/9 Maillages : terrain, routes, trottoirs, eau, clotures")
    N = terrain.normals()
    n = int(C / S)
    uv_rect = (gx0, gz0, gx1 - gx0, gz1 - gz0)
    # blocs de terrain alignes sur la grille des tuiles du jeu (sinon un bout de terrain d'une
    # tuile se retrouve dans la voisine, et il manque quand seule l'une des deux est chargee)
    kx0, kz0 = chunk_of(gx0, gz0)
    kx1, kz1 = chunk_of(gx1, gz1)
    for kz in range(kz0, kz1 + 1):
        for kx in range(kx0, kx1 + 1):
            i0 = int(np.clip(np.floor((kx * C - gx0) / S), 0, nx - 1))
            i1 = int(np.clip(np.ceil(((kx + 1) * C - gx0) / S), 0, nx - 1))
            j0 = int(np.clip(np.floor((kz * C - gz0) / S), 0, nz - 1))
            j1 = int(np.clip(np.ceil(((kz + 1) * C - gz0) / S), 0, nz - 1))
            if i1 - i0 < 1 or j1 - j0 < 1:
                continue
            sl = (slice(j0, j1 + 1), slice(i0, i1 + 1))
            mb = grid_mesh(terrain.H[sl], N[sl], gx0 + i0 * S, gz0 + j0 * S, S, uv_rect)
            chunks.setdefault((kx, kz), {})["terrain"] = {"terrain": mb}
    import mapgen.roads as _roads_mod
    _roads_mod.UV_RECT = uv_rect
    build_roads(net, data["roads"], terrain, add_to_chunk)
    build_lines(data["railways"], terrain, add_to_chunk, "rail", 3.2, 0.12)
    slab(add_to_chunk, sidewalks, terrain, 0.09 + CURB_H, "sidewalk", "sidewalks", (1, 1, 1, 0), chunk=C, seg=3.0)
    blds_union = parcels.all_blds
    for lu in data["landuse"]:
        if lu["kind"] == "plaza":
            # places et parvis : dallage pose sur le terrain (on peut y marcher et y rouler)
            area = lu["xz"].difference(net.carriage).difference(blds_union)
            slab(add_to_chunk, area, terrain, 0.1, "sidewalk", "sidewalks", (1, 1, 1, 0), chunk=C, seg=3.0, bottom=-0.15)
        if lu["kind"] == "parking" and args.dem != "ign":
            # avec les photos IGN, le sol montre le vrai parking (enrobe + vraies lignes) :
            # pas de dalle dessinee par-dessus (ses formes OSM se chevauchaient mal)
            slab(add_to_chunk, lu["xz"].difference(net.carriage), terrain, 0.07, "parking", "roads", (1, 1, 1, 0), chunk=C, bottom=-0.1)
    water.build(add_to_chunk, C)
    parcels.build(add_to_chunk, terrain)
    n_graves = amenities.cemeteries(add_to_chunk, data["landuse"], terrain, net.carriage, blds_union)
    parking_spots = amenities.parkings(add_to_chunk, data["landuse"], terrain, net.carriage, blds_union,
                                       lines=args.dem != "ign")
    log(f"  {n_graves} tombes dans les cimetieres, {len(parking_spots)} places de parking")

    log("7/9 Batiments et lieux")
    places = data.get("places", [])
    stats = build_buildings(data["buildings"], terrain, add_to_chunk, net, places)
    log(f"  hauteurs : {stats['data']} mesurees, {stats['levels']} d'apres les etages, {stats['guess']} estimees")
    pois = poi_export(places, terrain, data["buildings"], net, rect)
    log(f"  {len(pois)} lieux reels (commerces, services...)")

    # ------------------------------------------------------------ sortie
    log("8/9 Texture du sol, classes de sol, mini-carte, vegetation et mobilier")
    out = os.path.abspath(args.out)
    if os.path.isdir(out):
        shutil.rmtree(out)
    os.makedirs(os.path.join(out, "chunks"))
    # ".gdignore" : Godot n'importe pas ces fichiers (import tres long et gourmand en memoire
    # avec des centaines de .glb) ; le jeu les lit directement pendant la partie.
    open(os.path.join(out, "chunks", ".gdignore"), "w").close()
    R = landcover.Raster(gx0, gz0, gx1, gz1, cfg["landcover_px_m"])
    extra = {"lots": parcels.lots, "yards": parcels.yards, "driveways": parcels.driveways, "sidewalks": sidewalks}
    img, cls_img, tcls = landcover.paint(R, data, extra)
    img.save(os.path.join(out, "landcover.png"), optimize=True)
    cls_img.save(os.path.join(out, "classes.png"), optimize=True)
    landcover.minimap(img, terrain, R, data, extra).save(os.path.join(out, "minimap.png"), optimize=True)
    write_texture_import(os.path.join(out, "landcover.png"), mipmaps=True)
    write_texture_import(os.path.join(out, "minimap.png"), mipmaps=False)
    write_texture_import(os.path.join(out, "classes.png"), mipmaps=False)
    ortho_file = None
    if args.dem == "ign":
        try:
            oimg = ortho.fetch(R.x0, R.z0, R.x1, R.z1, frame, os.path.join(cache, "ortho"),
                               px=cfg.get("ortho_px_m", 1.0), log=log)
            oimg.save(os.path.join(out, "ortho.jpg"), quality=82)
            write_texture_import(os.path.join(out, "ortho.jpg"), mipmaps=True)
            ortho_file = "ortho.jpg"
            sources_used.add("IGN BD ORTHO")
        except Exception as e:
            log(f"  !! photos aeriennes IGN indisponibles ({e}) : sol dessine")
    props = Props(terrain)
    tree_rows = landcover.tree_points(R, tcls, data, frame)
    if args.dem == "ign":
        # vrais arbres mesures par le LiDAR HD de l'IGN (position + hauteur) ; on garde seulement
        # les vergers et les arbres OSM semes autrement (petits arbres que le LiDAR peut manquer)
        try:
            chm, ref = lidar.canopy(R.x0, R.z0, R.x1, R.z1, frame, os.path.join(cache, "lidar"), log=log)
            real = lidar.trees(chm, ref, data["buildings"], net.carriage)
            kept = [t for t in tree_rows if t[3] <= 0.5]
            log(f"  LiDAR HD : {len(real)} vrais arbres (au lieu de {len(tree_rows) - len(kept)} semes au hasard)")
            tree_rows = kept + real
            sources_used.add("IGN LiDAR HD")
            del chm
        except Exception as e:
            log(f"  !! LiDAR HD indisponible ({e}) : arbres semes")
    props.trees(tree_rows)
    props.street_furniture(net, sidewalks, parcels.all_blds, water_union)
    props.gardens(parcels)
    props.vineyards(data["landuse"])
    props.parks(data["landuse"], unary_union([net.carriage, parcels.all_blds.buffer(1.5)]))
    n_fountains = amenities.plazas(add_to_chunk, props, data["landuse"], terrain,
                                   unary_union([net.carriage.buffer(1.0), parcels.all_blds.buffer(1.5)]))
    log(f"  {n_fountains} fontaines sur les places")
    prop_chunks = props.write(chunk_of, add_to_chunk, C)
    log(f"  {len(props.items)} objets (arbres, lampadaires, poteaux, panneaux, bancs, arbustes, vigne)")

    log("9/9 Ecriture des fichiers Godot")
    chunk_list = []
    ortho_hi_ok = [True, 0]
    for key in sorted(set(chunks) | set(prop_chunks)):
        layers = chunks.get(key, {})
        name = f"c_{key[0]}_{key[1]}"
        nodes = [(layer, list(layers[layer].values())) for layer in LAYERS if layer in layers]
        has = write_glb(os.path.join(out, "chunks", name + ".glb"), nodes) if nodes else False
        entry = {"key": list(key), "glb": f"chunks/{name}.glb" if has else None, "props": None}
        if key in prop_chunks:
            arr = prop_chunks[key]
            fn = f"chunks/p_{key[0]}_{key[1]}.bin"
            counts = [int((arr[:, 0] == t).sum()) for t in range(N_TYPES)]
            with open(os.path.join(out, fn), "wb") as f:
                f.write(np.array([N_TYPES] + counts, np.int32).tobytes())
                rng = np.random.default_rng(abs(key[0] * 7919 + key[1] * 104729))
                for t in range(N_TYPES):
                    rows = arr[arr[:, 0] == t][:, 1:]
                    # ordre melange : le jeu peut n'afficher qu'une partie des arbres (qualite basse)
                    # en gardant une densite uniforme
                    rows = rows[rng.permutation(len(rows))]
                    f.write(rows.astype(np.float32).tobytes())
            entry["props"] = fn
        if ortho_file and ortho_hi_ok[0] and (entry["glb"] or entry["props"]):
            # photo aerienne a 50 cm pour cette tuile (le jeu la charge avec la tuile)
            try:
                kx0, kz0 = key[0] * C, key[1] * C
                if gx0 <= kx0 and kx0 + C <= gx1 and gz0 <= kz0 and kz0 + C <= gz1:
                    img = ortho.fetch(kx0, kz0, kx0 + C, kz0 + C, frame, os.path.join(cache, "ortho"),
                                      px=cfg.get("ortho_hi_px_m", 0.5), log=lambda *_: None)
                    fn = f"chunks/o_{key[0]}_{key[1]}.jpg"
                    img.save(os.path.join(out, fn), quality=80)
                    entry["ortho"] = fn
                    ortho_hi_ok[1] += 1
            except Exception as e:
                log(f"  !! photos 50 cm indisponibles ({e})")
                ortho_hi_ok[0] = False
        if entry["glb"] or entry["props"]:
            chunk_list.append(entry)
    fN = Terrain(fgrid, FH).normals()
    far = grid_mesh(FH, fN, fgrid.x0, fgrid.z0, FS, uv_rect, material="far_terrain", y_offset=-1.5)
    write_glb(os.path.join(out, "chunks", "far_terrain.glb"), [("far_terrain", [far])])
    json.dump({"pois": pois}, open(os.path.join(out, "pois.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)

    write_map_shapes(os.path.join(out, "map_shapes.json"), data, rect)
    json.dump({"spots": parking_spots}, open(os.path.join(out, "parkings.json"), "w"), separators=(",", ":"))

    spawn, cars = pick_spawns(towns[0], data, terrain, frame)
    streets = street_index(data)
    json.dump(streets, open(os.path.join(out, "streets.json"), "w", encoding="utf-8"), ensure_ascii=False)
    graph = roadgraph.build(net, terrain, data["roads"])
    roadgraph.write(os.path.join(out, "roads.json"), graph)
    hm = roadgraph.homes(data["buildings"], terrain, net, rect)
    roadgraph.write(os.path.join(out, "homes.json"), {"homes": hm})
    log(f"  graphe routier : {len(graph['nodes'])} noeuds, {len(graph['edges'])} troncons "
        f"({sum(e['oneway'] for e in graph['edges'])} sens uniques) ; {len(hm)} logements")
    meta = {
        "version": 3,
        "generated": time.strftime("%Y-%m-%d %H:%M"),
        "frame": frame.to_meta(),
        "chunk_size": C,
        "bounds": [gx0, gz0, gx1, gz1],
        "landcover_rect": list(uv_rect),
        "ortho": ortho_file,
        "towns": [{"id": t["id"], "name": t["name"],
                   "boundary": [[round(x, 1), round(z, 1)] for x, z in
                                frame.geom_to_xz(t["boundary"]).simplify(8).exterior.coords]} for t in towns],
        "spawn": spawn, "cars": cars,
        "chunks": chunk_list,
        "far_terrain": "chunks/far_terrain.glb",
        "sources": {"map": sorted(sources_used), "elevation": dem_name},
        "attribution": attribution(sources_used, dem_name),
    }
    json.dump(meta, open(os.path.join(out, "world.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=1)
    if ortho_hi_ok[1]:
        log(f"  photos aeriennes 50 cm : {ortho_hi_ok[1]} tuiles")
    log(f"Termine en {time.time() - t0:.0f} s : {len(chunk_list)} tuiles ecrites dans {out}")


def prepare(data, frame, rect):
    """Projette en metres, coupe a la zone de jeu, et complete les attributs."""
    def proj(items, clip=True):
        out = []
        for it in items:
            g = frame.geom_to_xz(it["geom"])
            if clip:
                g = g.intersection(rect)
            elif not rect.intersects(g):
                continue
            for p in getattr(g, "geoms", [g]):
                if p.is_empty:
                    continue
                out.append(dict(it, xz=p))
        return out
    data["roads"] = [r for r in proj(data["roads"]) if isinstance(r["xz"], LineString) and r["xz"].length > 0.5]
    for r in data["roads"]:
        r["w"] = r.get("width") or ROAD_STYLE[r["kind"]][0]
        r["w"] = float(np.clip(r["w"], 1.2, 16))
        r["material"] = road_material(r["kind"])
    data["railways"] = [r for r in proj(data["railways"]) if isinstance(r["xz"], LineString)]
    data["waterways"] = [r for r in proj(data["waterways"]) if isinstance(r["xz"], LineString)]
    data["landuse"] = [r for r in proj(data["landuse"]) if isinstance(r["xz"], Polygon)]
    data["water"] = [r for r in proj(data["water"]) if isinstance(r["xz"], Polygon) and r["xz"].area > 4]
    data["buildings"] = [r for r in proj(data["buildings"], clip=False) if isinstance(r["xz"], Polygon) and r["xz"].is_valid]
    data.setdefault("places", [])
    for p in data["places"]:
        p["xz"] = frame.lonlat_to_xz(p["geom"].x, p["geom"].y)


def pick_spawns(town, data, terrain, frame):
    sx, sz = frame.lonlat_to_xz(*town["spawn_lonlat"])
    p = Point(sx, sz)
    roads = [r for r in data["roads"] if r["kind"] in DRIVABLE and not r["bridge"] and not r["tunnel"]]
    rng = np.random.default_rng(3)

    def pose(r, dist_along, side):
        line = r["xz"]
        a = line.interpolate(dist_along)
        b = line.interpolate(min(dist_along + 2.0, line.length))
        t = np.array([b.x - a.x, b.y - a.y])
        t /= (np.linalg.norm(t) + 1e-9)
        right = np.array([-t[1], t[0]])
        off = side * max(r["w"] / 2 - 1.2, 0.8)
        x, z = a.x + right[0] * off, a.y + right[1] * off
        y = float(terrain.sample(x, z))
        yaw = float(np.arctan2(-t[0], -t[1]))
        return {"pos": [round(x, 2), round(y + 0.6, 2), round(z, 2)], "yaw": round(yaw, 4)}

    best = min(roads, key=lambda r: r["xz"].distance(p))
    d = best["xz"].project(p)
    q = best["xz"].interpolate(d)
    tx, tz = q.x, q.y
    spawn = {"pos": [round(tx, 2), round(float(terrain.sample(tx, tz)) + 1.2, 2), round(tz, 2)],
             "lonlat": list(frame.xz_to_lonlat(tx, tz))}
    cars = [pose(best, float(np.clip(d + 6, 0, best["xz"].length)), 1)]
    near = [r for r in roads if r["xz"].distance(p) < 450 and r["kind"] in
            ("residential", "unclassified", "living_street", "tertiary", "service") and r["xz"].length > 40]
    rng.shuffle(near)
    for r in near[:30]:
        L = r["xz"].length
        for s in np.arange(15, L - 15, 45):
            if len(cars) >= 18:
                break
            if rng.random() < 0.5:
                cars.append(pose(r, float(s), 1 if rng.random() < 0.7 else -1))
    return spawn, cars


def street_index(data):
    names, idx, segs = [], {}, []
    for r in data["roads"]:
        n = r.get("name")
        if not n or r["tunnel"]:
            continue
        if n not in idx:
            idx[n] = len(names)
            names.append(n)
        c = np.asarray(r["xz"].simplify(1.0).coords)
        for a, b in zip(c[:-1], c[1:]):
            segs.append([round(a[0], 1), round(a[1], 1), round(b[0], 1), round(b[1], 1), idx[n]])
    return {"names": names, "segments": segs}


def attribution(map_sources, dem):
    lines = ["Donnees cartographiques (c) les contributeurs d'OpenStreetMap, licence ODbL - openstreetmap.org/copyright"]
    if any("Overture" in s for s in map_sources):
        lines.append("Donnees reorganisees par Overture Maps Foundation (overturemaps.org), licence ODbL / CDLA")
    if any("BD TOPO" in s for s in map_sources):
        lines.append("Batiments : IGN BD TOPO, Licence Ouverte Etalab 2.0")
    if any("LiDAR" in s for s in map_sources):
        lines.append("Arbres : IGN LiDAR HD, Licence Ouverte Etalab 2.0")
    if any("BD ORTHO" in s for s in map_sources):
        lines.append("Photos aeriennes : IGN BD ORTHO, Licence Ouverte Etalab 2.0")
    if "IGN" in dem:
        lines.append("Relief : IGN RGE ALTI, Licence Ouverte Etalab 2.0")
    else:
        lines.append("Relief : AWS Terrain Tiles (Mapzen, sources : SRTM, EU-DEM, ...)")
    return lines


def write_texture_import(png, mipmaps):
    """Reglages d'import Godot (compression GPU + mipmaps pour le sol)."""
    rel = "res://data/world/" + os.path.basename(png)
    with open(png + ".import", "w") as f:
        f.write(f"""[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

source_file="{rel}"

[params]

compress/mode={2 if mipmaps else 0}
compress/high_quality=false
compress/lossy_quality=0.7
mipmaps/generate={'true' if mipmaps else 'false'}
mipmaps/limit=-1
roughness/mode=0
process/fix_alpha_border=true
process/size_limit=0
detect_3d/compress_to=0
""")


if __name__ == "__main__":
    main()

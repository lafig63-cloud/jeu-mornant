"""Photos aeriennes IGN (BD ORTHO, Licence Ouverte Etalab 2.0) pour la couleur du sol.

L'image couvre exactement le meme rectangle que landcover.png (memes UV dans le shader).
Le service WMS de la Geoplateforme travaille directement en Lambert-93, comme le repere du jeu :
pas de reprojection, une ligne d'image = une ligne de z constant (le nord en haut = z le plus petit).
Le service n'est joignable que depuis GitHub (ou le PC de Tom), pas depuis le cloud de Claude :
en cas d'echec on renvoie None et le jeu garde la texture dessinee (landcover.png).
"""
import io
import os

import requests
from PIL import Image

WMS = "https://data.geopf.fr/wms-r/wms"
LAYER = "ORTHOIMAGERY.ORTHOPHOTOS"
UA = {"User-Agent": "jeu-monde-ouvert-pipeline/1.0"}
TILE = 2000      # pixels par requete


def fetch(x0, z0, x1, z1, frame, cache_dir, px=1.0, log=print):
    os.makedirs(cache_dir, exist_ok=True)
    W = int(round((x1 - x0) / px))
    H = int(round((z1 - z0) / px))
    out = Image.new("RGB", (W, H), (110, 120, 90))
    n = 0
    for b in range(0, H, TILE):
        for a in range(0, W, TILE):
            w, h = min(TILE, W - a), min(TILE, H - b)
            e0 = frame.e0 + x0 + a * px
            n1 = frame.n0 - (z0 + b * px)          # bord nord de la tuile
            bbox = (e0, n1 - h * px, e0 + w * px, n1)
            cache = os.path.join(cache_dir, f"ortho_{px}_{bbox[0]:.0f}_{bbox[1]:.0f}_{w}x{h}.jpg")
            if not os.path.exists(cache):
                params = {"SERVICE": "WMS", "VERSION": "1.3.0", "REQUEST": "GetMap", "LAYERS": LAYER,
                          "STYLES": "", "CRS": "EPSG:2154", "BBOX": ",".join(f"{v:.2f}" for v in bbox),
                          "WIDTH": w, "HEIGHT": h, "FORMAT": "image/jpeg"}
                for attempt in range(3):
                    try:
                        r = requests.get(WMS, params=params, headers=UA, timeout=180)
                        r.raise_for_status()
                        if not r.headers.get("Content-Type", "").startswith("image"):
                            raise RuntimeError(r.text[:300])
                        break
                    except Exception:
                        if attempt == 2:
                            raise
                open(cache, "wb").write(r.content)
                n += 1
            tile = Image.open(cache).convert("RGB")
            if tile.size != (w, h):
                tile = tile.resize((w, h))
            out.paste(tile, (a, b))
    log(f"  photos aeriennes IGN : {W} x {H} px ({px:g} m/pixel), {n} tuiles telechargees")
    return out


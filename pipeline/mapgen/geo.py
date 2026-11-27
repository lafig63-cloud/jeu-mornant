"""Projection des coordonnees GPS vers le repere du jeu.

On utilise Lambert-93 (EPSG:2154), la projection officielle francaise, en metres.
Repere Godot :  x = Est (m),  y = altitude (m),  z = -Nord (m)  (dans Godot, -Z = "devant").
L'origine du monde est fixe (config.json) et commune a toutes les villes.
"""
from pyproj import Transformer
from shapely.ops import transform as shp_transform

_to_l93 = Transformer.from_crs("EPSG:4326", "EPSG:2154", always_xy=True)
_to_wgs = Transformer.from_crs("EPSG:2154", "EPSG:4326", always_xy=True)


class Frame:
    def __init__(self, origin_lonlat):
        self.lon0, self.lat0 = origin_lonlat
        self.e0, self.n0 = _to_l93.transform(self.lon0, self.lat0)

    # --- points -----------------------------------------------------------
    def lonlat_to_xz(self, lon, lat):
        e, n = _to_l93.transform(lon, lat)
        return e - self.e0, -(n - self.n0)

    def xz_to_lonlat(self, x, z):
        return _to_wgs.transform(x + self.e0, -z + self.n0)

    def xz_to_l93(self, x, z):
        return x + self.e0, -z + self.n0

    def l93_to_xz(self, e, n):
        return e - self.e0, -(n - self.n0)

    # --- geometries shapely ----------------------------------------------
    def geom_to_xz(self, geom):
        def f(lon, lat, *_):
            e, n = _to_l93.transform(lon, lat)
            return e - self.e0, -(n - self.n0)
        return shp_transform(f, geom)

    def to_meta(self):
        return {"origin_lonlat": [self.lon0, self.lat0],
                "origin_lambert93": [self.e0, self.n0],
                "axes": "x = Est, y = altitude, z = -Nord (metres)"}

"""Ecriture minimale de fichiers glTF binaires (.glb), lisibles par Godot, Blender, etc."""
import json
import struct

import numpy as np


class MeshBuilder:
    """Accumule des triangles pour un materiau donne."""
    def __init__(self, material, with_uv=True, with_color=True):
        self.material = material
        self.pos, self.nrm, self.uv, self.col, self.idx = [], [], [], [], []
        self.with_uv, self.with_color = with_uv, with_color
        self.count = 0

    def add(self, pos, nrm, idx, uv=None, col=None):
        pos = np.asarray(pos, np.float32).reshape(-1, 3)
        n = len(pos)
        if n == 0:
            return
        self.pos.append(pos)
        self.nrm.append(np.asarray(nrm, np.float32).reshape(-1, 3))
        if self.with_uv:
            self.uv.append(np.zeros((n, 2), np.float32) if uv is None else np.asarray(uv, np.float32).reshape(-1, 2))
        if self.with_color:
            self.col.append(np.ones((n, 4), np.float32) if col is None else np.asarray(col, np.float32).reshape(-1, 4))
        self.idx.append(np.asarray(idx, np.uint32).reshape(-1) + self.count)
        self.count += n

    def empty(self):
        return self.count == 0

    def arrays(self):
        out = {"POSITION": np.concatenate(self.pos), "NORMAL": np.concatenate(self.nrm)}
        if self.with_uv:
            out["TEXCOORD_0"] = np.concatenate(self.uv)
        if self.with_color:
            out["COLOR_0"] = np.concatenate(self.col)
        return out, np.concatenate(self.idx)


def write_glb(path, nodes):
    """nodes : liste de (nom_du_noeud, [MeshBuilder, ...])."""
    gltf = {"asset": {"version": "2.0", "generator": "jeu-mornant pipeline"},
            "scene": 0, "scenes": [{"nodes": []}], "nodes": [], "meshes": [],
            "materials": [], "buffers": [], "bufferViews": [], "accessors": []}
    mat_index = {}
    blob = bytearray()

    def add_view(data, target):
        nonlocal blob
        while len(blob) % 4:
            blob.append(0)
        off = len(blob)
        blob += data.tobytes()
        gltf["bufferViews"].append({"buffer": 0, "byteOffset": off, "byteLength": data.nbytes, "target": target})
        return len(gltf["bufferViews"]) - 1

    def add_accessor(arr, kind):
        if kind == "index":
            small = int(arr.max()) < 65535
            v = add_view(arr.astype(np.uint16 if small else np.uint32), 34963)
            acc = {"bufferView": v, "componentType": 5123 if small else 5125, "count": int(arr.size), "type": "SCALAR"}
        elif kind == "COLOR_0":
            # couleurs en octets normalises (4 octets au lieu de 16)
            arr8 = np.clip(np.round(np.asarray(arr) * 255), 0, 255).astype(np.uint8)
            v = add_view(np.ascontiguousarray(arr8), 34962)
            acc = {"bufferView": v, "componentType": 5121, "normalized": True,
                   "count": int(arr8.shape[0]), "type": "VEC4"}
        else:
            arr = np.ascontiguousarray(arr, np.float32)
            v = add_view(arr, 34962)
            t = {2: "VEC2", 3: "VEC3", 4: "VEC4"}[arr.shape[1]]
            acc = {"bufferView": v, "componentType": 5126, "count": int(arr.shape[0]), "type": t}
            if kind == "POSITION":
                acc["min"] = arr.min(axis=0).tolist()
                acc["max"] = arr.max(axis=0).tolist()
        gltf["accessors"].append(acc)
        return len(gltf["accessors"]) - 1

    for name, builders in nodes:
        prims = []
        for b in builders:
            if b.empty():
                continue
            if b.material not in mat_index:
                mat_index[b.material] = len(gltf["materials"])
                gltf["materials"].append({"name": b.material, "pbrMetallicRoughness": {
                    "baseColorFactor": [1, 1, 1, 1], "metallicFactor": 0.0, "roughnessFactor": 0.9}})
            arrays, idx = b.arrays()
            attrs = {k: add_accessor(v, k) for k, v in arrays.items()}
            prims.append({"attributes": attrs, "indices": add_accessor(idx, "index"),
                          "material": mat_index[b.material], "mode": 4})
        if not prims:
            continue
        gltf["meshes"].append({"name": name, "primitives": prims})
        gltf["nodes"].append({"name": name, "mesh": len(gltf["meshes"]) - 1})
        gltf["scenes"][0]["nodes"].append(len(gltf["nodes"]) - 1)

    if not gltf["nodes"]:
        return False
    while len(blob) % 4:
        blob.append(0)
    gltf["buffers"].append({"byteLength": len(blob)})
    js = json.dumps(gltf, separators=(",", ":")).encode("utf-8")
    while len(js) % 4:
        js += b" "
    with open(path, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(blob)))
        f.write(struct.pack("<II", len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack("<II", len(blob), 0x004E4942))
        f.write(blob)
    return True

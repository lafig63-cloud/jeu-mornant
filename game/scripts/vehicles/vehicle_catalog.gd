class_name VehicleCatalog
extends RefCounted
## Catalogue des vehicules (res://quests/vehicules.json) : motos, voitures, utilitaires, bus.
## Chaque modele a une gamme (1 a 5), une rarete, des performances et une forme 3D.

const FILE := "res://quests/vehicules.json"

static var _defs: Array = []
static var _by_id := {}


static func defs() -> Array:
	if _defs.is_empty():
		_load()
	return _defs


static func get_def(id: String) -> Dictionary:
	if _defs.is_empty():
		_load()
	return _by_id.get(id, _by_id.get("citadine", {}))


static func _load() -> void:
	var data: Variant = null
	if FileAccess.file_exists(FILE):
		data = JSON.parse_string(FileAccess.get_file_as_string(FILE))
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("vehicules.json illisible : vehicule par defaut")
		data = {"vehicules": [{"id": "citadine", "nom": "Citadine", "type": "voiture", "forme": "citadine",
			"gamme": 2, "rarete": 1, "vmax": 160, "masse": 1100, "moteur": 5000, "adherence": 1.05, "braquage": 34,
			"dims": [3.95, 1.72, 1.48], "empattement": 2.5, "voie": 1.45, "roue": 0.31, "couleurs": ["#b3202a"]}]}
	for d in data["vehicules"]:
		_defs.append(d)
		_by_id[d["id"]] = d


## Tire un modele au hasard selon la rarete. types : ["voiture"], ["moto"]... (vide = tous)
## max_gamme : gamme maximum (selon la richesse du proprietaire)
static func pick(rng: RandomNumberGenerator, types := [], max_gamme := 5, min_gamme := 1) -> Dictionary:
	var total := 0.0
	var cands: Array = []
	for d in defs():
		if not types.is_empty() and not types.has(d["type"]):
			continue
		var g := int(d["gamme"])
		if g > max_gamme or g < min_gamme or float(d["rarete"]) <= 0.0:
			continue
		cands.append(d)
		total += float(d["rarete"])
	if cands.is_empty():
		return get_def("citadine")
	var r := rng.randf() * total
	for d in cands:
		r -= float(d["rarete"])
		if r <= 0.0:
			return d
	return cands[-1]


static func pick_color(rng: RandomNumberGenerator, d: Dictionary) -> Color:
	var cols: Array = d.get("couleurs", ["#b3202a"])
	return Color(cols[rng.randi() % cols.size()])


static func label(d: Dictionary) -> String:
	var stars := ""
	for i in int(d.get("gamme", 1)):
		stars += "*"
	return "%s  %s  (%d km/h)" % [d.get("nom", "?"), stars, int(d.get("vmax", 0))]

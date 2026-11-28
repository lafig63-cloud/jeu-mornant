extends Node
## Singleton "Game" (autoload) : point d'acces global pour les quetes et les interactions.
##   Game.player, Game.world, Game.hud : references vers les objets principaux
##   Game.pois : lieux reels de la carte (commerces, mairie, ecoles...), charges depuis data/world/pois.json
##   Game.npcs : personnages non joueurs presents dans le monde
## Les signaux ci-dessous sont ecoutes par le gestionnaire de quetes (Quests).

signal poi_interacted(poi: Dictionary)
signal npc_talked(npc_id: String)
signal dialogue_finished(npc_id: String)
signal player_entered_zone(zone_id: String)
signal message(text: String)

var player: Node3D
var world: Node
var hud: Node
var pois: Array = []
var pois_by_id := {}
var npcs := {}          # id -> NPC
var money := 50.0       # porte-monnaie du joueur (euros)
var items := {}         # objets du joueur : nom -> quantite
var waypoint := Vector3.INF   # destination indiquee par un habitant ("demander le chemin")
# survie (voir scripts/life/survival.gd)
var health := 100.0
var max_health := 100.0
var stamina := 100.0
var max_stamina := 100.0      # augmente en courant et a la salle de sport (jusqu'a 200)
var hunger := 80.0            # 100 = rassasie, 0 = affame (on perd de la vie)
var strength := 1.0           # force des coups (salle de sport, jusqu'a 2.0)


func stats_dict() -> Dictionary:
	return {"health": health, "stamina": stamina, "max_stamina": max_stamina, "hunger": hunger, "strength": strength}


func load_stats(d: Dictionary) -> void:
	health = clampf(float(d.get("health", health)), 1.0, max_health)
	max_stamina = clampf(float(d.get("max_stamina", max_stamina)), 100.0, 200.0)
	stamina = clampf(float(d.get("stamina", stamina)), 0.0, max_stamina)
	hunger = clampf(float(d.get("hunger", hunger)), 0.0, 100.0)
	strength = clampf(float(d.get("strength", strength)), 1.0, 2.0)

signal item_added(item: String)


func add_item(item: String, n := 1) -> void:
	items[item] = int(items.get(item, 0)) + n
	item_added.emit(item)


func has_item(item: String) -> bool:
	return int(items.get(item, 0)) > 0


func load_pois(path: String) -> void:
	pois.clear()
	pois_by_id.clear()
	if not FileAccess.file_exists(path):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		return
	for p in data["pois"]:
		p["position"] = Vector3(p["pos"][0], p["pos"][1], p["pos"][2])
		pois.append(p)
		pois_by_id[p["id"]] = p


## Trouve un lieu. Selecteurs acceptes :
##   "id:mairie_de_mornant_1a2b"   identifiant exact
##   "name:Mairie de Mornant"       nom exact (sans tenir compte des majuscules)
##   "category:boulangerie"         le plus proche du joueur dans cette categorie
func find_poi(selector: String, near := Vector3.INF) -> Dictionary:
	var parts := selector.split(":", true, 1)
	if parts.size() < 2:
		return pois_by_id.get(selector, {})
	var kind := parts[0]
	var value := parts[1]
	if kind == "id":
		return pois_by_id.get(value, {})
	var origin := near
	if origin == Vector3.INF and player:
		origin = player.global_position
	var best := {}
	var best_d := INF
	for p in pois:
		var ok := false
		if kind == "name":
			ok = String(p["name"]).to_lower() == value.to_lower()
		elif kind == "category":
			ok = p["category"] == value
		if ok:
			var d: float = 0.0 if origin == Vector3.INF else origin.distance_to(p["position"])
			if d < best_d:
				best_d = d
				best = p
	return best


func pois_near(pos: Vector3, radius: float) -> Array:
	var out: Array = []
	for p in pois:
		if pos.distance_to(p["position"]) <= radius:
			out.append(p)
	return out


func say(text: String) -> void:
	message.emit(text)

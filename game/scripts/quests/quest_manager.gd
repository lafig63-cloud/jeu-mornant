extends Node
## Singleton "Quests" (autoload) : lit res://quests/quetes.json, suit l'avancement, sauvegarde.
## Format des quetes : voir quests/LISEZMOI-QUETES.md
##
## Types d'etapes :
##   talk      {"npc": "marie"}                          parler a un PNJ (touche E)
##   visit     {"target": "name:Mairie de Mornant"}      aller a un lieu (ou "pos": [x, z])
##   interact  {"target": "category:boulangerie"}        aller a un lieu ET appuyer sur E
##   drive     {}                                        monter dans une voiture
##   zone      {"zone": "id"}                            entrer dans une zone (Game.player_entered_zone)
##   talk      {"npc": "role:boulanger"}                 parler a n'importe quel habitant de ce metier
##   social    {"action": "complimenter", "role": "boulanger", "min_affinite": 20}
##             action : saluer, discuter, complimenter, provoquer, offrir, service, suivre, voler, heurter
##   buy       {"item": "baguette"}                      obtenir un objet (acheter au boulanger...)
##   time      {"hour": 20}                              attendre une heure de la journee (jeu)

signal quest_started(quest_id: String)
signal step_changed(quest_id: String, step: int)
signal quest_completed(quest_id: String)

const QUEST_FILE := "res://quests/quetes.json"
const SAVE_FILE := "user://sauvegarde_quetes.json"

var quests := {}            # id -> definition
var active_id := ""
var step := 0
var completed: Array = []
var _target := {}           # lieu vise par l'etape en cours (resolu au debut de l'etape)
var _timer := 0.0


func _ready() -> void:
	_load_definitions()
	Game.poi_interacted.connect(_on_poi)
	Game.dialogue_finished.connect(_on_dialogue_finished)
	Game.player_entered_zone.connect(_on_zone)
	Life.resident_interacted.connect(_on_resident)
	Game.item_added.connect(_on_item)


func _load_definitions() -> void:
	if not FileAccess.file_exists(QUEST_FILE):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(QUEST_FILE))
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("quetes.json illisible")
		return
	for q in data.get("quests", []):
		quests[q["id"]] = q


## A appeler quand le monde et les lieux sont charges.
func begin() -> void:
	_load_save()
	if active_id == "":
		for id in quests:
			if quests[id].get("auto_start", false) and not completed.has(id):
				start(id)
				break
	else:
		_enter_step()


func start(id: String) -> void:
	if not quests.has(id):
		push_warning("Quete inconnue : " + id)
		return
	active_id = id
	step = 0
	quest_started.emit(id)
	Game.say("Nouvelle quete : " + quests[id].get("title", id))
	_enter_step()


func current_step() -> Dictionary:
	if active_id == "" or not quests.has(active_id):
		return {}
	var steps: Array = quests[active_id]["steps"]
	return steps[step] if step < steps.size() else {}


## Cle utilisee pour choisir les repliques des PNJ : "<quete>:<etape>"
func dialogue_key() -> String:
	return "%s:%d" % [active_id, step] if active_id != "" else ""


func objective_text() -> String:
	var s := current_step()
	if s.is_empty():
		return ""
	var t: String = s.get("text", "")
	if not _target.is_empty() and t.find("{lieu}") >= 0:
		t = t.replace("{lieu}", _target["name"])
	return t


## Lieu vise par l'etape en cours ({} si aucun)
func target_poi() -> Dictionary:
	return _target


## Position du prochain objectif (pour la carte et la balise), ou Vector3.INF
func target_position() -> Vector3:
	var s := current_step()
	if s.is_empty():
		return Vector3.INF
	if not _target.is_empty():
		return _target["position"]
	if s.get("type") == "talk" and Game.npcs.has(s.get("npc", "")):
		return Game.npcs[s["npc"]].global_position
	var role := _role(s)
	if role != "" and Game.player and Life.ready_ok:
		var rid := Life.nearest_with_job(role, Game.player.global_position)
		if rid >= 0:
			var r: Dictionary = Life.residents[rid]
			return r["work_pos"] if r["work_pos"] != Vector3.INF else Life.state_at(r)["pos"]
	if s.has("pos"):
		var p: Array = s["pos"]
		return Vector3(p[0], Game.player.global_position.y if Game.player else 0.0, p[1])
	return Vector3.INF


func _enter_step() -> void:
	_target = {}
	var s := current_step()
	if s.is_empty():
		return
	if s.has("target"):
		_target = Game.find_poi(s["target"])
		if _target.is_empty():
			push_warning("Lieu introuvable pour la quete : " + str(s["target"]))
	step_changed.emit(active_id, step)
	_save()


func advance() -> void:
	var steps: Array = quests[active_id]["steps"]
	step += 1
	if step >= steps.size():
		var q: Dictionary = quests[active_id]
		var done_id := active_id
		completed.append(done_id)
		active_id = ""
		step = 0
		_target = {}
		var reward: Dictionary = q.get("reward", {})
		Game.say(reward.get("message", "Quete terminee : " + q.get("title", done_id)))
		quest_completed.emit(done_id)
		_save()
		if q.has("next"):
			start(q["next"])
		return
	_enter_step()


func _process(delta: float) -> void:
	_timer -= delta
	if _timer > 0.0 or active_id == "" or Game.player == null:
		return
	_timer = 0.25
	var s := current_step()
	match s.get("type", ""):
		"visit":
			var tp := target_position()
			if tp != Vector3.INF and Game.player.global_position.distance_to(tp) < float(s.get("radius", 8.0)):
				advance()
		"drive":
			if Game.world and Game.world.get_parent().get("current_car") != null:
				advance()
		"buy":
			if Game.has_item(s.get("item", "")):
				advance()
		"time":
			if absf(Life.hour() - float(s.get("hour", 12))) < 0.25:
				advance()


func _on_poi(poi: Dictionary) -> void:
	var s := current_step()
	if s.get("type") == "interact" and not _target.is_empty() and poi.get("id") == _target.get("id"):
		advance()


func _on_dialogue_finished(npc_id: String) -> void:
	var s := current_step()
	if s.get("type") == "talk" and s.get("npc") == npc_id:
		advance()


## "role:boulanger" -> "boulanger" (etapes talk et social)
func _role(s: Dictionary) -> String:
	var r: String = s.get("role", "")
	var n: String = s.get("npc", "")
	if r == "" and n.begins_with("role:"):
		r = n.substr(5)
	return r


func _on_resident(rid: int, action: String, info: Dictionary) -> void:
	var s := current_step()
	var t: String = s.get("type", "")
	var role := _role(s)
	if role != "" and info.get("job", "") != role:
		return
	if t == "talk" and role != "" and action in ["saluer", "discuter"]:
		advance()
	elif t == "social" and s.get("action", action) == action:
		if Life.affinity(rid) >= float(s.get("min_affinite", -1000.0)):
			advance()


func _on_item(item: String) -> void:
	var s := current_step()
	if s.get("type") == "buy" and s.get("item") == item:
		advance()


func _on_zone(zone_id: String) -> void:
	var s := current_step()
	if s.get("type") == "zone" and s.get("zone") == zone_id:
		advance()


# ------------------------------------------------------------------ sauvegarde
func _save() -> void:
	var f := FileAccess.open(SAVE_FILE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"active": active_id, "step": step, "completed": completed}))


func _load_save() -> void:
	if not FileAccess.file_exists(SAVE_FILE):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_FILE))
	if typeof(data) != TYPE_DICTIONARY:
		return
	completed = data.get("completed", [])
	var a: String = data.get("active", "")
	if quests.has(a):
		active_id = a
		step = int(data.get("step", 0))


func reset_progress() -> void:
	active_id = ""
	step = 0
	completed = []
	_save()

extends Node3D
## Point d'entree du jeu : cree le monde, le joueur, les voitures, la camera et l'interface,
## place les PNJ (quests/pnj.json) et gere les interactions (touche E) :
##   1. parler au PNJ le plus proche   2. monter / descendre de voiture   3. entrer dans un lieu
## Les quetes elles-memes sont gerees par le singleton Quests (scripts/quests/quest_manager.gd).

const NPC_FILE := "res://quests/pnj.json"
const POI_RADIUS := 3.5
const CAR_RADIUS := 4.0

@onready var actors: Node3D = $Actors
@onready var npc_root: Node3D = $PNJ

var world: WorldStreamer
var player: Player
var rig: CameraRig
var hud: HUD
var streets := StreetIndex.new()
var cars: Array[Car] = []
var current_car: Car = null
var _towns: Array = []
var _ui_timer := 0.0
var _street := ""
var _town := ""
var _started := false
var _npc_pending: Array = []     # PNJ pas encore poses au sol (tuile pas encore chargee)
var _dialogue_npc: NPC = null
var _dialogue_lines: Array = []
var _dialogue_i := 0
var _near_poi := {}
var _beacon: MeshInstance3D


func _ready() -> void:
	# Main continue de tourner en pause (pour pouvoir reprendre), le reste du jeu s'arrete
	process_mode = Node.PROCESS_MODE_ALWAYS
	_setup_inputs()
	_setup_environment()
	hud = HUD.new()
	add_child(hud)
	world = WorldStreamer.new()
	world.name = "World"
	world.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(world)
	Game.world = world
	Game.hud = hud
	if not world.load_world():
		hud.loading_label.text = "Aucune carte trouvee.\nLancez d'abord le pipeline : voir le fichier LISEZMOI.md"
		return
	var sp: Array = world.meta["spawn"]["pos"]
	world.focus = Vector3(sp[0], sp[1], sp[2])
	world.initial_load_done.connect(_on_world_ready)
	hud.loading_label.text = "Chargement de la carte...\nQualite graphique : %s (F2 pour changer en jeu)" % Settings.level_name()
	streets.load_file(WorldStreamer.DATA_DIR + "streets.json")
	Game.load_pois(WorldStreamer.DATA_DIR + "pois.json")
	for t in world.meta["towns"]:
		var poly := PackedVector2Array()
		for p in t["boundary"]:
			poly.append(Vector2(p[0], p[1]))
		_towns.append({"name": t["name"], "poly": poly})


func _on_world_ready() -> void:
	# on laisse le moteur physique prendre en compte les collisions qui viennent d'etre creees
	await get_tree().physics_frame
	await get_tree().physics_frame
	var sp: Array = world.meta["spawn"]["pos"]
	var spawn := Vector3(sp[0], sp[1], sp[2])
	var gh := world.ground_height(spawn.x, spawn.z)
	if not is_nan(gh):
		spawn.y = gh + 0.2
	player = Player.new()
	player.name = "Joueur"
	player.process_mode = Node.PROCESS_MODE_PAUSABLE
	actors.add_child(player)
	player.global_position = spawn
	Game.player = player

	var i := 0
	for c in world.meta["cars"]:
		var car := Car.new()
		car.body_color = Car.COLORS[i % Car.COLORS.size()]
		car.process_mode = Node.PROCESS_MODE_PAUSABLE
		actors.add_child(car)
		var p := Vector3(c["pos"][0], c["pos"][1], c["pos"][2])
		var h := world.ground_height(p.x, p.z)
		if not is_nan(h):
			p.y = h + 0.65
		car.place(p, float(c["yaw"]))
		cars.append(car)
		i += 1
	_freeze_far_cars(spawn)

	rig = CameraRig.new()
	rig.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(rig)
	rig.global_position = spawn
	rig.set_target(player, false)
	if not cars.is_empty():
		# on regarde vers la premiere voiture
		var to := cars[0].global_position - spawn
		rig.yaw = atan2(-to.x, -to.z)
	hud.setup(world.get_minimap_texture(), world.meta["landcover_rect"], world.meta["attribution"])
	hud.set_pois(Game.pois)
	_spawn_npcs()
	_make_signs()
	_make_beacon()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_started = true
	Quests.begin()
	if Settings.safe_mode_reason != "":
		Game.say(Settings.safe_mode_reason)
	# si le jeu tourne encore dans 20 s, le chargement s'est bien passe : pas de mode sans echec la prochaine fois
	get_tree().create_timer(20.0).timeout.connect(Settings.loading_ok)


# ------------------------------------------------------------------ PNJ
## Chaque PNJ de pnj.json a soit "pos": [x, z] (metres), soit "near": "<selecteur de lieu>"
## (ex. "name:Mairie de Mornant") avec un "offset": [dx, dz] facultatif.
func _spawn_npcs() -> void:
	if not FileAccess.file_exists(NPC_FILE):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(NPC_FILE))
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("pnj.json illisible")
		return
	for d in data.get("npcs", []):
		var pos := Vector3.INF
		if d.has("pos"):
			pos = Vector3(d["pos"][0], player.global_position.y, d["pos"][1])
		elif d.has("near"):
			var poi := Game.find_poi(d["near"])
			if poi.is_empty():
				push_warning("PNJ %s : lieu introuvable %s" % [d.get("id", "?"), d["near"]])
				continue
			pos = poi["position"]
		if pos == Vector3.INF:
			continue
		var off: Array = d.get("offset", [0.0, 0.0])
		pos += Vector3(off[0], 0.0, off[1])
		var npc := NPC.new()
		npc.setup(d)
		npc.name = npc.npc_id
		npc.process_mode = Node.PROCESS_MODE_PAUSABLE
		npc_root.add_child(npc)
		npc.global_position = pos
		Game.npcs[npc.npc_id] = npc
		_npc_pending.append(npc)
	_snap_npcs()


func _snap_npcs() -> void:
	for npc in _npc_pending.duplicate():
		var p: Vector3 = npc.global_position
		var h := world.ground_height(p.x, p.z)
		if not is_nan(h):
			npc.global_position.y = h
			_npc_pending.erase(npc)


# ------------------------------------------------------------------ enseignes
const SIGN_COLORS := {
	"pharmacie": Color(0.08, 0.45, 0.22), "tabac": Color(0.6, 0.08, 0.06), "boulangerie": Color(0.42, 0.2, 0.1),
	"boucherie": Color(0.5, 0.08, 0.1), "mairie": Color(0.12, 0.2, 0.42), "poste": Color(0.85, 0.65, 0.05),
	"banque": Color(0.1, 0.22, 0.38), "bar": Color(0.15, 0.12, 0.1), "restaurant": Color(0.2, 0.1, 0.08),
}


## Enseigne au nom reel de chaque commerce / service, au-dessus de sa porte (donnees de pois.json)
func _make_signs() -> void:
	var root := Node3D.new()
	root.name = "Enseignes"
	add_child(root)
	for poi in Game.pois:
		if not poi.has("sign"):
			continue
		var sg: Dictionary = poi["sign"]
		var text := String(poi["name"])
		var w := clampf(text.length() * 0.15 + 0.4, 1.2, 4.2)
		var sign := Node3D.new()
		sign.position = Vector3(sg["pos"][0], sg["pos"][1], sg["pos"][2])
		sign.rotation.y = float(sg["yaw"])
		var board := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(w, 0.46, 0.06)
		board.mesh = box
		var m := StandardMaterial3D.new()
		m.albedo_color = SIGN_COLORS.get(poi["category"], Color(0.13, 0.14, 0.16))
		m.roughness = 0.6
		board.material_override = m
		board.visibility_range_end = 90.0
		board.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		sign.add_child(board)
		var lbl := Label3D.new()
		lbl.text = text
		lbl.font_size = 64
		lbl.outline_size = 0
		lbl.modulate = Color(0.97, 0.95, 0.88) if poi["category"] != "poste" else Color(0.1, 0.15, 0.4)
		lbl.pixel_size = minf(0.0045, (w - 0.2) / maxf(text.length() * 64.0 * 0.55, 1.0))
		lbl.position = Vector3(0, 0, 0.035)
		lbl.double_sided = false
		lbl.visibility_range_end = 70.0
		sign.add_child(lbl)
		root.add_child(sign)


# ------------------------------------------------------------------ dialogues
func _start_dialogue(npc: NPC) -> void:
	_dialogue_npc = npc
	_dialogue_lines = npc.lines_for(Quests.dialogue_key())
	if _dialogue_lines.is_empty():
		_dialogue_lines = ["..."]
	_dialogue_i = 0
	player.set_active(false)
	player.visible = true
	Game.npc_talked.emit(npc.npc_id)
	hud.show_dialogue(npc.display_name, str(_dialogue_lines[0]))


func _next_line() -> void:
	_dialogue_i += 1
	if _dialogue_i < _dialogue_lines.size():
		hud.show_dialogue(_dialogue_npc.display_name, str(_dialogue_lines[_dialogue_i]))
		return
	var id := _dialogue_npc.npc_id
	_dialogue_npc = null
	hud.hide_dialogue()
	player.set_active(true)
	Game.dialogue_finished.emit(id)


# ------------------------------------------------------------------ balise de quete
func _make_beacon() -> void:
	_beacon = MeshInstance3D.new()
	_beacon.name = "BaliseQuete"
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.6
	cyl.bottom_radius = 0.6
	cyl.height = 60.0
	cyl.cap_top = false
	cyl.cap_bottom = false
	_beacon.mesh = cyl
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(1.0, 0.82, 0.1, 0.35)
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_beacon.material_override = m
	_beacon.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_beacon.visible = false
	add_child(_beacon)


func _update_quest_ui() -> void:
	var tp := Quests.target_position()
	hud.set_objective(Quests.objective_text(), tp)
	_beacon.visible = tp != Vector3.INF
	if _beacon.visible:
		_beacon.global_position = tp + Vector3.UP * 30.0


func _setup_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.52, 0.82)
	sky_mat.sky_horizon_color = Color(0.70, 0.78, 0.86)
	sky_mat.ground_horizon_color = Color(0.70, 0.78, 0.86)
	sky_mat.ground_bottom_color = Color(0.35, 0.4, 0.35)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 6.0
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.79, 0.86)
	env.fog_density = 0.00018
	env.fog_aerial_perspective = 0.6
	env.fog_sky_affect = 0.3
	env.glow_enabled = true
	env.glow_intensity = 0.4
	# effets tres couteux explicitement coupes (eclairage global, brouillard volumetrique...)
	env.sdfgi_enabled = false
	env.ssil_enabled = false
	env.ssao_enabled = false
	env.ssr_enabled = false
	env.volumetric_fog_enabled = false
	Settings.environment = env
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42, -35, 0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.97, 0.9)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 320.0
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	add_child(sun)
	Settings.sun = sun
	Settings.apply()


func _setup_inputs() -> void:
	# touches "physiques" : Z/Q/S/D en AZERTY correspondent a W/A/S/D en QWERTY
	_bind("move_forward", [KEY_W, KEY_UP], [], [JOY_AXIS_LEFT_Y, -1.0])
	_bind("move_back", [KEY_S, KEY_DOWN], [], [JOY_AXIS_LEFT_Y, 1.0])
	_bind("move_left", [KEY_A, KEY_LEFT], [], [JOY_AXIS_LEFT_X, -1.0])
	_bind("move_right", [KEY_D, KEY_RIGHT], [], [JOY_AXIS_LEFT_X, 1.0])
	_bind("look_left", [], [], [JOY_AXIS_RIGHT_X, -1.0])
	_bind("look_right", [], [], [JOY_AXIS_RIGHT_X, 1.0])
	_bind("look_up", [], [], [JOY_AXIS_RIGHT_Y, -1.0])
	_bind("look_down", [], [], [JOY_AXIS_RIGHT_Y, 1.0])
	_bind("sprint", [KEY_SHIFT], [JOY_BUTTON_LEFT_STICK])
	_bind("jump", [KEY_SPACE], [JOY_BUTTON_A])
	_bind("interact", [KEY_E, KEY_F], [JOY_BUTTON_Y])
	_bind("reset_car", [KEY_R], [JOY_BUTTON_BACK])
	_bind("toggle_map", [KEY_TAB], [JOY_BUTTON_X])
	_bind("toggle_help", [KEY_F1], [])
	_bind("quality", [KEY_F2], [])
	_bind("pause", [KEY_ESCAPE], [JOY_BUTTON_START])
	# gachettes de la manette pour accelerer / freiner
	_bind("move_forward", [], [], [JOY_AXIS_TRIGGER_RIGHT, 1.0])
	_bind("move_back", [], [], [JOY_AXIS_TRIGGER_LEFT, 1.0])


## Manette desactivee pour l'instant (une manette branchee faisait avancer le personnage tout seul).
## Pour la reactiver plus tard : passer GAMEPAD a true.
const GAMEPAD := false


func _bind(action: String, keys: Array, buttons: Array, axis := []) -> void:
	if not InputMap.has_action(action):
		InputMap.add_action(action, 0.3)
	if not GAMEPAD:
		buttons = []
		axis = []
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)
	for b in buttons:
		var jb := InputEventJoypadButton.new()
		jb.button_index = b
		InputMap.action_add_event(action, jb)
	if axis.size() == 2:
		var jm := InputEventJoypadMotion.new()
		jm.axis = axis[0]
		jm.axis_value = axis[1]
		InputMap.action_add_event(action, jm)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		_set_paused(not get_tree().paused)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and _started:
		_set_paused(false)
	elif event.is_action_pressed("toggle_map") and _started:
		hud.toggle_map()
	elif event.is_action_pressed("quality"):
		Settings.cycle()
		Game.say("Qualite graphique : " + Settings.level_name())
	elif event.is_action_pressed("toggle_help"):
		hud.toggle_help()
	elif event.is_action_pressed("interact") and _started and not get_tree().paused:
		_interact()


func _set_paused(on: bool) -> void:
	if not _started:
		return
	get_tree().paused = on
	hud.set_paused(on)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if on else Input.MOUSE_MODE_CAPTURED


## Touche E : dialogue en cours > sortir de voiture > PNJ proche > voiture proche > lieu proche
func _interact() -> void:
	if _dialogue_npc:
		_next_line()
		return
	if current_car:
		_toggle_car()
		return
	var npc := _nearest_npc()
	if npc:
		_start_dialogue(npc)
	elif _nearest_car():
		_toggle_car()
	elif not _near_poi.is_empty():
		Game.say("%s (%s)" % [_near_poi["name"], _near_poi["label"]])
		Game.poi_interacted.emit(_near_poi)


func _nearest_npc() -> NPC:
	for id in Game.npcs:
		var n: NPC = Game.npcs[id]
		if n.global_position.distance_to(player.global_position) < n.talk_radius:
			return n
	return null


func _nearest_car() -> Car:
	var best: Car = null
	var best_d := CAR_RADIUS
	for c in cars:
		var d := c.global_position.distance_to(player.global_position)
		if d < best_d:
			best_d = d
			best = c
	return best


func _nearest_poi(pos: Vector3) -> Dictionary:
	# plusieurs lieux peuvent partager la meme porte : le lieu vise par la quete passe en premier
	var qt := Quests.target_poi()
	if not qt.is_empty() and pos.distance_to(qt["position"]) < POI_RADIUS:
		return qt
	var best := {}
	var best_d := POI_RADIUS
	for p in Game.pois:
		var d := pos.distance_to(p["position"])
		if d < best_d:
			best_d = d
			best = p
	return best


func _toggle_car() -> void:
	if current_car:
		# sortir par la porte gauche
		var car := current_car
		var exit_pos := car.global_position - car.global_basis.x * 2.0 + Vector3.UP * 0.5
		var gh := world.ground_height(exit_pos.x, exit_pos.z)
		if not is_nan(gh) and gh > exit_pos.y - 3.0:
			exit_pos.y = gh + 0.1
		car.driven = false
		current_car = null
		player.global_position = exit_pos
		player.set_active(true)
		rig.set_target(player, false)
		return
	var best := _nearest_car()
	if best:
		current_car = best
		best.driven = true
		player.set_active(false)
		rig.set_target(best, true)
		rig.yaw = best.global_rotation.y


func _process(delta: float) -> void:
	if not _started or get_tree().paused:
		return
	var focus_node: Node3D = current_car if current_car else player
	var pos := focus_node.global_position
	world.focus = pos
	player.camera_yaw = rig.yaw
	# chute hors du monde : on revient sur la route la plus proche du depart
	if pos.y < -200.0 or not world.is_inside(pos):
		_respawn()
		return
	_ui_timer -= delta
	if _ui_timer <= 0.0:
		_ui_timer = 0.3
		_street = streets.nearest(pos)
		_town = _town_at(pos)
		_near_poi = {} if current_car else _nearest_poi(pos)
		if not _npc_pending.is_empty():
			_snap_npcs()
		_freeze_far_cars(pos)
		_update_quest_ui()
	var heading: float = focus_node.global_rotation.y
	if focus_node == player:
		heading = player.heading()
	var spd := current_car.speed_kmh if current_car else 0.0
	hud.update_state(pos, heading, _town, _street, spd, current_car != null)
	# indication "monter en voiture"
	var hint := ""
	if _dialogue_npc == null and current_car == null:
		var npc := _nearest_npc()
		if npc:
			hint = "E : parler a " + npc.display_name
		elif _nearest_car():
			hint = "E : monter dans la voiture"
		elif not _near_poi.is_empty():
			hint = "E : %s (%s)" % [_near_poi["name"], _near_poi["label"]]
	hud.hint_label.text = hint


## Les collisions n'existent que pres du joueur : les voitures plus loin sont figees
## (sinon elles tomberaient a travers le sol).
func _freeze_far_cars(pos: Vector3) -> void:
	var lim := world.collide_radius - 200.0
	for c in cars:
		if c == current_car:
			c.freeze = false
			continue
		var far := c.global_position.distance_to(pos) > lim
		if c.freeze and not far:
			var h := world.ground_height(c.global_position.x, c.global_position.z)
			if is_nan(h):
				continue
			c.global_position.y = h + 0.65
		c.freeze = far


func _town_at(p: Vector3) -> String:
	var q := Vector2(p.x, p.z)
	for t in _towns:
		if Geometry2D.is_point_in_polygon(q, t["poly"]):
			return t["name"]
	return ""


func _respawn() -> void:
	var sp: Array = world.meta["spawn"]["pos"]
	var p := Vector3(sp[0], sp[1] + 2.0, sp[2])
	if current_car:
		current_car.place(p + Vector3.UP, current_car.global_rotation.y)
	else:
		player.global_position = p
		player.velocity = Vector3.ZERO

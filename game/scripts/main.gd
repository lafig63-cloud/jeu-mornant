extends Node3D
## Point d'entree du jeu : cree le monde, le joueur, les vehicules, la camera et l'interface,
## place les PNJ (quests/pnj.json), les habitants (Life), la circulation, et gere les
## interactions (touche E) : discussion en cours > descendre du vehicule > PNJ > habitant >
## vehicule gare > voler un vehicule de la circulation > lieu.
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
var graph := RoadGraph.new()
var peds: PedestrianManager
var traffic: TrafficManager
var interaction: Conversation
var survival: Survival
var last_car: Car
var _parked := {}            # emplacement de stationnement -> Car
var _parked_t := 0.0
var _lot_spots: Array = []    # places de parking (pipeline : parkings.json)
const LOT_FILE := "res://data/world/parkings.json"
const LOT_MAX := 40
var _taken_slots := {}       # places dont la voiture a ete prise : elles restent vides
var _sky_mat: ProceduralSkyMaterial
var _sun: DirectionalLight3D
var _env: Environment
var _day_t := 0.0
var _crash_cd := 0.0

## vehicules gares au depart : un de chaque gamme pour essayer
const START_FLEET := ["scooter", "citadine", "trail", "compacte", "tacot", "suv", "coupe", "fourgon", "break",
	"vipere", "fusee", "berline", "pickup", "gti", "cabriolet", "muscle", "tout_terrain", "monospace",
	"voiturette", "roadster", "limousine", "camion", "taxi", "ambulance"]
const PARKED_BY_LEVEL := [8, 20, 32, 48]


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
	if graph.load_file(WorldStreamer.data_path("roads.json")):
		Life.setup(graph, WorldStreamer.data_path("homes.json"))
	else:
		push_warning("roads.json absent : pas d'habitants ni de circulation (relancez le pipeline)")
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
	var crng := RandomNumberGenerator.new()
	crng.seed = 77
	for c in world.meta["cars"]:
		var d := VehicleCatalog.get_def(START_FLEET[i % START_FLEET.size()])
		var car := Car.new()
		car.setup(d, VehicleCatalog.pick_color(crng, d))
		car.process_mode = Node.PROCESS_MODE_PAUSABLE
		actors.add_child(car)
		var p := Vector3(c["pos"][0], c["pos"][1], c["pos"][2])
		var h := world.ground_height(p.x, p.z)
		if not is_nan(h):
			p.y = h + car.ride_height() + 0.05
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
	if not graph.edges.is_empty():
		hud.minimap.set_graph(graph)
		hud.bigmap.set_graph(graph)
	_spawn_npcs()
	_make_signs()
	_make_storefronts()
	_make_beacon()
	survival = Survival.new(self)
	survival.name = "Survie"
	add_child(survival)
	interaction = Conversation.new(hud, self)
	interaction.name = "Discussion"
	add_child(interaction)
	if Life.ready_ok:
		peds = PedestrianManager.new()
		peds.name = "Habitants"
		peds.process_mode = Node.PROCESS_MODE_PAUSABLE
		add_child(peds)
		peds.setup(graph)
		traffic = TrafficManager.new()
		traffic.name = "Circulation"
		traffic.process_mode = Node.PROCESS_MODE_PAUSABLE
		add_child(traffic)
		traffic.setup(graph, peds)
		Life.resident_event.connect(func(t: String) -> void: Game.say(t))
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
	var to := npc.global_position - player.global_position
	player.model.rotation.y = atan2(-to.x, -to.z)
	hud.set_cinematic(true)
	rig.start_cine(player, npc)
	rig.set_shot(1)
	hud.show_subtitle(npc.display_name, str(_dialogue_lines[0]) + "  [color=#999999][font_size=15](E)[/font_size][/color]")


func _next_line() -> void:
	_dialogue_i += 1
	if _dialogue_i < _dialogue_lines.size():
		rig.set_shot([1, 3, 0][_dialogue_i % 3])
		hud.show_subtitle(_dialogue_npc.display_name, str(_dialogue_lines[_dialogue_i]) + "  [color=#999999][font_size=15](E)[/font_size][/color]")
		return
	var id := _dialogue_npc.npc_id
	_dialogue_npc = null
	hud.hide_dialogue()
	rig.stop_cine()
	hud.set_cinematic(false)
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
	var txt := Quests.objective_text()
	if tp == Vector3.INF and interaction and not interaction.side.is_empty():
		tp = interaction.side_target()
		txt = interaction.side_text()
	if tp == Vector3.INF and Game.waypoint != Vector3.INF:
		tp = Game.waypoint
		txt = "Aller au lieu indique"
		if player.global_position.distance_to(tp) < 12.0:
			Game.waypoint = Vector3.INF
	hud.set_objective(txt, tp)
	_beacon.visible = tp != Vector3.INF
	if _beacon.visible:
		_beacon.global_position = tp + Vector3.UP * 30.0


func _setup_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	_sky_mat = sky_mat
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
	_env = env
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
	_sun = sun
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
	_bind("attack", [KEY_C], [])
	_bind("eat", [KEY_G], [])
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_LEFT
	InputMap.action_add_event("attack", mb)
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
	if event.is_action_pressed("pause") and hud.bigmap.visible:
		hud.toggle_map()
		get_tree().paused = false
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("pause"):
		_set_paused(not get_tree().paused)
	elif event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and _started \
			and not hud.bigmap.visible:
		_set_paused(false)
	elif event.is_action_pressed("toggle_map") and _started and (not get_tree().paused or hud.bigmap.visible):
		# grande carte : le jeu se met en pause et la souris sert a deplacer / zoomer la carte
		hud.toggle_map()
		get_tree().paused = hud.bigmap.visible
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if hud.bigmap.visible else Input.MOUSE_MODE_CAPTURED
	elif event.is_action_pressed("quality"):
		Settings.cycle()
		Game.say("Qualite graphique : " + Settings.level_name())
	elif event.is_action_pressed("toggle_help"):
		hud.toggle_help()
	elif event.is_action_pressed("interact") and _started and not get_tree().paused:
		_interact()
	elif event is InputEventKey and event.pressed and not event.echo and interaction and interaction.active:
		var k: int = (event as InputEventKey).physical_keycode
		if k >= KEY_1 and k <= KEY_7:
			interaction.choose(k - KEY_1)
		elif k >= KEY_KP_1 and k <= KEY_KP_7:
			interaction.choose(k - KEY_KP_1)
		elif k == KEY_SPACE or k == KEY_ENTER:
			interaction.skip()


func _set_paused(on: bool) -> void:
	if not _started:
		return
	get_tree().paused = on
	hud.set_paused(on)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if on else Input.MOUSE_MODE_CAPTURED


## Touche E : discussion en cours > sortir du vehicule > PNJ proche > habitant proche >
## vehicule proche > voler un vehicule de la circulation > lieu proche
func _interact() -> void:
	if interaction and interaction.active:
		interaction.skip()
		return
	if _dialogue_npc:
		_next_line()
		return
	if current_car:
		_toggle_car()
		return
	var npc := _nearest_npc()
	if npc:
		_start_dialogue(npc)
		return
	var ped := _nearest_ped()
	if ped:
		player.set_active(false)
		player.visible = true
		interaction.open(ped)
		return
	if _nearest_car():
		_toggle_car()
		return
	var tv := _nearest_traffic()
	if tv:
		_steal(tv)
		return
	if not _near_poi.is_empty():
		Game.say("%s (%s)" % [_near_poi["name"], _near_poi["label"]])
		Game.poi_interacted.emit(_near_poi)


func _nearest_ped() -> Pedestrian:
	if peds == null:
		return null
	var p := peds.nearest(player.global_position, 2.6)
	return p


func _nearest_traffic() -> TrafficVehicle:
	if traffic == null:
		return null
	var t := traffic.nearest(player.global_position, 4.2)
	if t and t.v < 2.5:
		return t
	return null


## Vole un vehicule de la circulation : le conducteur sort, furieux.
func _steal(tv: TrafficVehicle) -> void:
	var rid := tv.driver
	var side := tv.global_basis.x
	var door := tv.global_position - side * (tv.width * 0.5 + 0.7)
	var car := traffic.to_physics(tv, actors)
	car.process_mode = Node.PROCESS_MODE_PAUSABLE
	car.stolen = true
	cars.append(car)
	if rid >= 0 and peds:
		var p := peds.spawn_at(rid, door)
		p.say(Life.line("vol_voiture"), Color(1, 0.4, 0.35), 4.0)
		var tr: Dictionary = Life.residents[rid]["traits"]
		if tr["colere"] > 0.6:
			p.get_angry(3.0)
		else:
			p.flee(4.0)
		Life.change_affinity(rid, -50.0)
		Life.resident_interacted.emit(rid, "voler", {"job": Life.residents[rid]["job"]})
	_witness("vol de vehicule", 90.0)
	current_car = car
	car.driven = true
	last_car = car
	player.set_active(false)
	rig.set_target(car, true)
	rig.yaw = car.global_rotation.y
	if car.is_moto:
		car.set_rider(player.model.look)


## Un gendarme a vu la scene : amende
func _witness(what: String, fine: float) -> void:
	if peds == null:
		return
	for rid in peds.peds:
		var p: Pedestrian = peds.peds[rid]
		if is_instance_valid(p) and Life.residents[rid]["job"] == "gendarme" and p.global_position.distance_to(player.global_position) < 60.0:
			var paid := minf(fine, Game.money)
			Game.money -= paid
			p.say("Gendarmerie ! Arretez-vous !", Color(0.6, 0.75, 1.0), 4.0)
			Game.say("Un gendarme t'a vu (%s) : amende de %d EUR" % [what, int(paid)])
			return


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
		car.set_rider({})
		current_car = null
		player.global_position = exit_pos
		player.set_active(true)
		rig.set_target(player, false)
		return
	var best := _nearest_car()
	if best:
		current_car = best
		last_car = best
		best.driven = true
		best.sleeping = false
		player.set_active(false)
		rig.set_target(best, true)
		rig.yaw = best.global_rotation.y
		if best.is_moto:
			best.set_rider(player.model.look)
		_free_parking_slot(best)
		Game.say(VehicleCatalog.label(best.def))


func _process(delta: float) -> void:
	if not _started or get_tree().paused:
		return
	var focus_node: Node3D = current_car if current_car else player
	var pos := focus_node.global_position
	world.focus = pos
	# chargement oriente vers l'avant : on prepare ce qui est devant (jusqu'a ~500 m en voiture)
	var vel := current_car.linear_velocity if current_car else player.velocity
	vel.y = 0.0
	world.ahead = world.ahead.lerp((vel * 7.0).limit_length(500.0), 0.05)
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
		if interaction and interaction.active and (interaction.ped == null or not is_instance_valid(interaction.ped)
				or interaction.ped.state in ["dead", "flee", "fight", "gone"]):
			interaction.close()
	_parked_t -= delta
	if _parked_t <= 0.0:
		_parked_t = 0.6
		_update_parked(pos)
	_day_t -= delta
	if _day_t <= 0.0:
		_day_t = 0.5
		_update_daylight()
	hud.set_clock(Life.clock_text(), Game.money)
	_check_crash(delta)
	var heading: float = focus_node.global_rotation.y
	if focus_node == player:
		heading = player.heading()
	var spd := current_car.speed_kmh if current_car else 0.0
	hud.minimap.cam_yaw = rig.yaw
	hud.update_state(pos, heading, _town, _street, spd, current_car != null)
	# indication "monter en voiture"
	var hint := ""
	if _dialogue_npc == null and current_car == null and not (interaction and interaction.active):
		var npc := _nearest_npc()
		var ped := _nearest_ped()
		if npc:
			hint = "E : parler a " + npc.display_name
		elif ped:
			if Life.mem(ped.rid)["met"]:
				hint = "E : parler a %s (%s)" % [Life.full_name(ped.rid), Life.job_label(ped.rid)]
			else:
				hint = "E : aborder cette personne"
		elif _nearest_car():
			var nc := _nearest_car()
			hint = "E : monter  -  " + VehicleCatalog.label(nc.def)
		elif _nearest_traffic():
			hint = "E : voler le vehicule  -  " + VehicleCatalog.label(_nearest_traffic().def)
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
			c.global_position.y = h + c.ride_height()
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


# ------------------------------------------------------------------ jour et nuit
func _update_daylight() -> void:
	if _sun == null:
		return
	var h := Life.hour()
	var e := sin((h - 6.6) / 13.2 * PI)          # hauteur du soleil (-1..1), lever ~6h40, coucher ~19h50
	var day := smoothstep(-0.12, 0.25, e)
	var night := 1.0 - smoothstep(-0.14, 0.12, e)
	_sun.rotation_degrees = Vector3(-maxf(e, 0.08) * 62.0 - 4.0, -90.0 + (h - 6.6) / 13.2 * 180.0, 0)
	if e < 0.0:
		# la nuit, la "lune" eclaire faiblement en bleu
		_sun.rotation_degrees = Vector3(-38.0, 30.0, 0)
	_sun.light_energy = lerpf(0.12, 1.25, day)
	_sun.light_color = Color(0.55, 0.62, 0.9).lerp(Color(1.0, 0.97, 0.9), day).lerp(Color(1.0, 0.7, 0.45), (1.0 - absf(e - 0.15) / 0.2) * 0.6 * float(e > -0.05 and e < 0.35))
	if _sky_mat:
		_sky_mat.sky_top_color = Color(0.02, 0.03, 0.08).lerp(Color(0.32, 0.52, 0.82), day)
		var hz := Color(0.05, 0.06, 0.12).lerp(Color(0.70, 0.78, 0.86), day)
		if e > -0.1 and e < 0.25:
			hz = hz.lerp(Color(0.95, 0.6, 0.38), 0.5 * (1.0 - absf(e - 0.07) / 0.18))
		_sky_mat.sky_horizon_color = hz
		_sky_mat.ground_horizon_color = hz
	if _env:
		_env.ambient_light_energy = lerpf(0.22, 1.0, day)
		_env.fog_light_color = Color(0.06, 0.07, 0.12).lerp(Color(0.72, 0.79, 0.86), day)
	RenderingServer.global_shader_parameter_set("night", night)
	PropLibrary.set_night(night)


# ------------------------------------------------------------------ voitures garees le long des trottoirs
func _slot_key(ei: int, k: int, side: int) -> String:
	return "%d:%d:%d" % [ei, k, side]


func _update_parked(focus: Vector3) -> void:
	if not Life.ready_ok:
		return
	var limit: int = PARKED_BY_LEVEL[clampi(Settings.level, 0, 3)]
	# on retire celles qui sont loin (si personne ne les a deplacees)
	for key in _parked.keys():
		var c: Car = _parked[key]
		if not is_instance_valid(c):
			_parked.erase(key)
			continue
		if c != current_car and c.global_position.distance_to(focus) > 175.0:
			_parked.erase(key)
			cars.erase(c)
			c.queue_free()
	_update_lots(focus)
	if _parked.size() >= limit + _lot_count():
		return
	var rng := RandomNumberGenerator.new()
	for ei in graph.car_edges_near(focus, 0.0, 150.0):
		var e: Dictionary = graph.edges[ei]
		if not e["urban"] or not (e["kind"] in ["residential", "unclassified", "tertiary", "living_street", "service", "secondary"]):
			continue
		var L: float = e["len"]
		var n := int((L - 16.0) / 13.0)
		for k in n:
			for side in [1, -1]:
				if side < 0 and e["oneway"] and float(e["w"]) < 7.0:
					continue
				var key := _slot_key(ei, k, side)
				if _parked.has(key) or _taken_slots.has(key):
					continue
				rng.seed = hash(key)
				if rng.randf() > 0.2:
					continue
				var s := 8.0 + k * 13.0 + rng.randf() * 4.0
				var smp: Array = graph.sample(ei, s if side > 0 else L - s, side, float(e["w"]) * 0.5 + 1.05)
				var p: Vector3 = smp[0]
				if p.distance_to(focus) > 140.0:
					continue
				var gh := world.ground_height(p.x, p.z)
				if is_nan(gh) or absf(gh - p.y) > 1.5:
					continue
				var d := VehicleCatalog.pick(rng, ["voiture", "moto"])
				var car := Car.new()
				car.setup(d, VehicleCatalog.pick_color(rng, d))
				car.process_mode = Node.PROCESS_MODE_PAUSABLE
				car.set_meta("slot", key)
				actors.add_child(car)
				var tan: Vector3 = smp[1]
				car.place(Vector3(p.x, gh + car.ride_height() + 0.03, p.z), atan2(-tan.x, -tan.z))
				cars.append(car)
				_parked[key] = car
				if _parked.size() >= limit + _lot_count():
					return


func _lot_count() -> int:
	var n := 0
	for key: String in _parked:
		if key.begins_with("lot:"):
			n += 1
	return n


## Voitures garees sur les places peintes des parkings (environ 45 % des places occupees)
func _update_lots(focus: Vector3) -> void:
	if _lot_spots.is_empty():
		if not FileAccess.file_exists(LOT_FILE):
			_lot_spots = [null]
			return
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(LOT_FILE))
		_lot_spots = data.get("spots", []) if typeof(data) == TYPE_DICTIONARY else []
		if _lot_spots.is_empty():
			_lot_spots = [null]
	var n := _lot_count()
	if n >= LOT_MAX:
		return
	var rng := RandomNumberGenerator.new()
	for i in _lot_spots.size():
		var sp: Variant = _lot_spots[i]
		if sp == null:
			continue
		var a: Array = sp
		var p := Vector3(float(a[0]), float(a[1]), float(a[2]))
		if p.distance_to(focus) > 140.0:
			continue
		var key := "lot:%d" % i
		if _parked.has(key) or _taken_slots.has(key):
			continue
		rng.seed = hash(key)
		if rng.randf() > 0.45:
			continue
		var gh := world.ground_height(p.x, p.z)
		if is_nan(gh):
			continue
		var d := VehicleCatalog.pick(rng, ["voiture"])
		var car := Car.new()
		car.setup(d, VehicleCatalog.pick_color(rng, d))
		car.process_mode = Node.PROCESS_MODE_PAUSABLE
		car.set_meta("slot", key)
		actors.add_child(car)
		var yaw := float(a[3]) + (PI if rng.randf() < 0.3 else 0.0)
		car.place(Vector3(p.x, maxf(gh, p.y - 0.07) + car.ride_height() + 0.03, p.z), yaw)
		cars.append(car)
		_parked[key] = car
		n += 1
		if n >= LOT_MAX:
			return


func _free_parking_slot(c: Car) -> void:
	if c.has_meta("slot"):
		_parked.erase(c.get_meta("slot"))
		# sinon la meme voiture (meme graine) reapparait a sa place : la "copie" du vehicule vole
		_taken_slots[c.get_meta("slot")] = true
		c.remove_meta("slot")


## Collision du joueur avec un vehicule de la circulation : il devient physique (il est percute)
func _check_crash(delta: float) -> void:
	_crash_cd -= delta
	if traffic == null or current_car == null or _crash_cd > 0.0:
		return
	var cc := current_car
	var t := traffic.nearest(cc.global_position, 9.0)
	if t == null:
		return
	var dims: Array = cc.def.get("dims", [4.2, 1.8, 1.5])
	var reach := (t.length + float(dims[0])) * 0.5 * 0.8
	var tv := -t.global_basis.z * t.v
	var rel := (cc.linear_velocity - tv).length()
	var d := cc.global_position.distance_to(t.global_position)
	if d < reach and rel > 4.0:
		_crash_cd = 0.5
		var rid := t.driver
		var car := traffic.to_physics(t, actors)
		car.process_mode = Node.PROCESS_MODE_PAUSABLE
		cars.append(car)
		Game.say("Accident !")
		if rid >= 0 and peds:
			get_tree().create_timer(1.8).timeout.connect(func() -> void:
				if not is_instance_valid(car):
					return
				var p := peds.spawn_at(rid, car.global_position - car.global_basis.x * 2.0)
				p.say(Life.line("heurte"), Color(1, 0.4, 0.35), 4.0)
				Life.change_affinity(rid, -30.0)
				if Life.residents[rid]["traits"]["colere"] > 0.6:
					p.get_angry(4.0))


# ------------------------------------------------------------------ devantures caricaturees
## Chaque type de commerce / service est reconnaissable de loin : store de boulangerie, croix verte
## de pharmacie, carotte rouge du tabac, drapeau de la mairie, terrasse de bar, enseigne bleue de
## la gendarmerie, enseigne rouge des pompiers, enseigne jaune de la poste, enseigne de coiffeur...
func _make_storefronts() -> void:
	var root := Node3D.new()
	root.name = "Devantures"
	add_child(root)
	for poi in Game.pois:
		if not poi.has("sign"):
			continue
		var sg: Dictionary = poi["sign"]
		var f := Node3D.new()
		f.position = Vector3(sg["pos"][0], sg["pos"][1], sg["pos"][2])
		f.rotation.y = float(sg["yaw"])
		var built := true
		match String(poi["category"]):
			"boulangerie":
				_awning(f, Color(0.93, 0.86, 0.7), Color(0.55, 0.28, 0.12), 3.4)
				_baguette(f)
			"boucherie":
				_awning(f, Color(0.95, 0.95, 0.95), Color(0.7, 0.08, 0.1), 3.2)
			"pharmacie":
				_pharma_cross(f)
			"tabac":
				_tabac_carrot(f)
			"mairie":
				_flag(f, Vector3(-1.6, 0.6, 0.05))
				_flag(f, Vector3(1.6, 0.6, 0.05), true)
				_text(f, "Liberte  Egalite  Fraternite", Vector3(0, 0.62, 0.08), 0.0035, Color(0.95, 0.92, 0.8))
			"ecole":
				_flag(f, Vector3(-1.4, 0.4, 0.05))
				_text(f, "ECOLE PUBLIQUE", Vector3(0, -0.45, 0.08), 0.004, Color(0.95, 0.92, 0.8))
			"gendarmerie":
				_panel(f, Color(0.07, 0.17, 0.42), Vector3(4.2, 0.7, 0.08), Vector3(0, 0.55, 0.02))
				_text(f, "GENDARMERIE NATIONALE", Vector3(0, 0.55, 0.08), 0.0055, Color(1, 1, 1))
				_flag(f, Vector3(2.4, 0.3, 0.05), true)
				var lamp := _box_mi(f, Vector3(0.35, 0.25, 0.25), Vector3(-2.3, 0.2, 0.2), _emit_mat(Color(0.2, 0.4, 1.0), 2.5))
				lamp.name = "Lanterne"
			"pompiers":
				_panel(f, Color(0.72, 0.05, 0.06), Vector3(3.6, 0.7, 0.08), Vector3(0, 0.55, 0.02))
				_text(f, "SAPEURS-POMPIERS", Vector3(0, 0.55, 0.08), 0.0055, Color(1, 1, 1))
			"poste":
				_panel(f, Color(0.98, 0.78, 0.0), Vector3(2.8, 0.6, 0.08), Vector3(0, 0.55, 0.02))
				_text(f, "POSTE", Vector3(0, 0.55, 0.08), 0.007, Color(0.1, 0.15, 0.45))
			"bar":
				_awning(f, Color(0.12, 0.3, 0.18), Color(0.12, 0.3, 0.18), 3.6)
				_terrace(f, 3)
			"restaurant":
				_awning(f, Color(0.5, 0.08, 0.1), Color(0.95, 0.9, 0.8), 3.6)
				_terrace(f, 2)
			"coiffeur":
				_barber_pole(f)
			"banque":
				_panel(f, Color(0.1, 0.22, 0.4), Vector3(0.9, 0.5, 0.25), Vector3(-1.6, -1.2, 0.1))
				_text(f, "DAB", Vector3(-1.6, -1.2, 0.24), 0.005, Color(1, 1, 1))
			_:
				built = false
		if built:
			root.add_child(f)
			for c in f.find_children("*", "GeometryInstance3D", true, false):
				(c as GeometryInstance3D).visibility_range_end = 220.0
		else:
			f.free()


func _emit_mat(c: Color, e: float) -> StandardMaterial3D:
	return VehicleModel.mat(c, 0.0, 0.6, e)


func _box_mi(parent: Node3D, size: Vector3, pos: Vector3, m: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = m
	mi.position = pos
	parent.add_child(mi)
	return mi


func _panel(f: Node3D, c: Color, size: Vector3, pos: Vector3) -> void:
	_box_mi(f, size, pos, VehicleModel.mat(c, 0.1, 0.5))


func _text(f: Node3D, t: String, pos: Vector3, px: float, c: Color) -> void:
	var l := Label3D.new()
	l.text = t
	l.font_size = 64
	l.pixel_size = px
	l.outline_size = 0
	l.modulate = c
	l.position = pos
	l.double_sided = false
	l.visibility_range_end = 80.0
	f.add_child(l)


## Store banne a rayures (au-dessus de la vitrine)
func _awning(f: Node3D, c1: Color, c2: Color, w: float) -> void:
	var piv := Node3D.new()
	piv.position = Vector3(0, -0.45, 0.05)
	piv.rotation.x = 0.42
	f.add_child(piv)
	var n := 8
	for i in n:
		var m := VehicleModel.mat(c1 if i % 2 == 0 else c2, 0.0, 0.9)
		_box_mi(piv, Vector3(w / n, 0.04, 1.3), Vector3(-w * 0.5 + (i + 0.5) * w / n, 0, 0.65), m)
	# lambrequin (bande qui pend devant)
	for i in n:
		var m := VehicleModel.mat(c1 if i % 2 == 0 else c2, 0.0, 0.9)
		var mi := _box_mi(piv, Vector3(w / n, 0.22, 0.03), Vector3(-w * 0.5 + (i + 0.5) * w / n, -0.1, 1.3), m)
		mi.rotation.x = -0.42


func _baguette(f: Node3D) -> void:
	var m := VehicleModel.mat(Color(0.82, 0.58, 0.28), 0.0, 0.7)
	var mi := MeshInstance3D.new()
	var cap := CapsuleMesh.new()
	cap.radius = 0.12
	cap.height = 1.7
	mi.mesh = cap
	mi.material_override = m
	mi.position = Vector3(0, 0.55, 0.18)
	mi.rotation = Vector3(0, 0, PI / 2 - 0.2)
	f.add_child(mi)
	for k in 4:
		_box_mi(mi, Vector3(0.03, 0.05, 0.2), Vector3(0, -0.5 + k * 0.33, 0.1), VehicleModel.mat(Color(0.95, 0.82, 0.55), 0.0, 0.8))


## Croix de pharmacie lumineuse, perpendiculaire a la facade (visible des deux cotes de la rue)
func _pharma_cross(f: Node3D, c := Color(0.1, 0.85, 0.3)) -> void:
	var piv := Node3D.new()
	piv.position = Vector3(1.9, 0.5, 0.75)
	f.add_child(piv)
	_box_mi(piv, Vector3(0.06, 0.06, 0.75), Vector3(0, 0.0, -0.4), VehicleModel.mat(Color(0.3, 0.3, 0.32), 0.8, 0.4))
	var m := _emit_mat(c, 3.0)
	_box_mi(piv, Vector3(0.1, 0.85, 0.3), Vector3(0, 0, 0), m)
	_box_mi(piv, Vector3(0.1, 0.3, 0.85), Vector3(0, 0, 0), m)


## "Carotte" rouge des bureaux de tabac
func _tabac_carrot(f: Node3D) -> void:
	var piv := Node3D.new()
	piv.position = Vector3(1.8, 0.6, 0.7)
	f.add_child(piv)
	_box_mi(piv, Vector3(0.05, 0.05, 0.7), Vector3(0, 0.55, -0.35), VehicleModel.mat(Color(0.3, 0.3, 0.32), 0.8, 0.4))
	var red := _emit_mat(Color(0.85, 0.08, 0.06), 1.2)
	for sy in [1.0, -1.0]:
		var mi := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.0 if sy > 0 else 0.32
		cyl.bottom_radius = 0.32 if sy > 0 else 0.0
		cyl.height = 0.55
		cyl.radial_segments = 4
		mi.mesh = cyl
		mi.material_override = red
		mi.position = Vector3(0, sy * 0.275, 0)
		piv.add_child(mi)
	var l := Label3D.new()
	l.text = "TABAC"
	l.font_size = 48
	l.pixel_size = 0.0035
	l.outline_size = 0
	l.modulate = Color(1, 1, 1)
	l.position = Vector3(0.3, 0, 0)
	l.rotation.y = PI / 2
	l.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	l.double_sided = true
	piv.add_child(l)


## Drapeau tricolore sur un mat incline
func _flag(f: Node3D, pos: Vector3, mirror := false) -> void:
	var piv := Node3D.new()
	piv.position = pos
	piv.rotation.x = 0.55
	piv.rotation.z = -0.25 if mirror else 0.25
	f.add_child(piv)
	_box_mi(piv, Vector3(0.04, 0.04, 1.6), Vector3(0, 0, 0.8), VehicleModel.mat(Color(0.8, 0.8, 0.8), 0.8, 0.3))
	var cols := [Color(0.0, 0.14, 0.58), Color(0.96, 0.96, 0.96), Color(0.86, 0.08, 0.15)]
	for i in 3:
		_box_mi(piv, Vector3(0.02, 0.7, 0.33), Vector3(0, -0.38, 0.5 + i * 0.33), VehicleModel.mat(cols[i], 0.0, 0.9))


func _terrace(f: Node3D, n: int) -> void:
	var table_m := VehicleModel.mat(Color(0.75, 0.75, 0.72), 0.6, 0.4)
	var chair_m := VehicleModel.mat(Color(0.35, 0.22, 0.12), 0.0, 0.8)
	var para_m := VehicleModel.mat(Color(0.92, 0.9, 0.82), 0.0, 0.9)
	for i in n:
		var x := (i - (n - 1) * 0.5) * 1.9
		var t := Node3D.new()
		t.position = Vector3(x, -2.8, 2.2)
		f.add_child(t)
		_box_mi(t, Vector3(0.06, 0.72, 0.06), Vector3(0, 0.36, 0), table_m)
		_box_mi(t, Vector3(0.7, 0.04, 0.7), Vector3(0, 0.74, 0), table_m)
		for sx in [-1.0, 1.0]:
			_box_mi(t, Vector3(0.42, 0.05, 0.42), Vector3(sx * 0.65, 0.45, 0), chair_m)
			_box_mi(t, Vector3(0.05, 0.45, 0.42), Vector3(sx * 0.86, 0.7, 0), chair_m)
		_box_mi(t, Vector3(0.04, 2.3, 0.04), Vector3(0, 1.15, 0), table_m)
		var mi := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.05
		cyl.bottom_radius = 1.1
		cyl.height = 0.4
		cyl.radial_segments = 8
		mi.mesh = cyl
		mi.material_override = para_m
		mi.position = Vector3(0, 2.35, 0)
		t.add_child(mi)


## Enseigne de coiffeur (cylindre a spirale bleu-blanc-rouge)
func _barber_pole(f: Node3D) -> void:
	var piv := Node3D.new()
	piv.position = Vector3(1.7, -0.6, 0.25)
	f.add_child(piv)
	var cols := [Color(0.85, 0.08, 0.1), Color(0.96, 0.96, 0.96), Color(0.1, 0.2, 0.7)]
	for i in 9:
		var mi := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.1
		cyl.bottom_radius = 0.1
		cyl.height = 0.1
		cyl.radial_segments = 10
		mi.mesh = cyl
		mi.material_override = _emit_mat(cols[i % 3], 0.6)
		mi.position = Vector3(0, i * 0.1, 0)
		piv.add_child(mi)

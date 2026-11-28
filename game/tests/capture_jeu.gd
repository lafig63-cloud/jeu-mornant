extends Node
## Captures d'ecran du vrai jeu (devantures, habitants, circulation, nuit).
## Usage : xvfb-run godot --rendering-driver opengl3 res://tests/capture_jeu.tscn -- <dossier>

var main: Node
var out_dir := "user://"
var step := 0
var t := 0
var shots: Array = []


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	get_tree().root.size = Vector2i(1600, 900)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)


func _plan() -> void:
	for cat in ["boulangerie", "pharmacie", "tabac", "mairie", "restaurant", "bar", "coiffeur"]:
		var p := Game.find_poi("category:" + cat, main.player.global_position)
		if not p.is_empty() and p.has("sign"):
			shots.append([cat, p])


func _process(_d: float) -> void:
	if not main.get("_started"):
		return
	t += 1
	if step == 0:
		Life.time_min = floor(Life.time_min / 1440.0) * 1440.0 + 10.5 * 60.0
		_plan()
		step = 1
		t = 0
		return
	var i := (step - 1)
	if i < shots.size():
		var poi: Dictionary = shots[i][1]
		var sg: Dictionary = poi["sign"]
		var sp := Vector3(sg["pos"][0], sg["pos"][1], sg["pos"][2])
		var n := Basis(Vector3.UP, float(sg["yaw"])) * Vector3(0, 0, 1)
		if t == 1:
			main.player.global_position = sp + n * 9.0 + Vector3(0, -2.0, 0)
			main.world.focus = main.player.global_position
		if t == 2:
			main.rig.yaw = atan2(n.x, n.z)
			main.rig.pitch = -0.12 if main.rig.get("pitch") != null else 0.0
		if t == 150:
			_save("devanture_%s.png" % shots[i][0])
			step += 1
			t = 0
		return
	if i == shots.size():
		if t == 1:
			# vue d'ensemble d'une rue avec habitants et circulation
			var best: Vector3 = main.player.global_position
			main.player.global_position = best
		if t == 200:
			_save("rue_jour.png")
		if t == 210:
			Life.time_min = floor(Life.time_min / 1440.0) * 1440.0 + 22.0 * 60.0
			main._update_daylight()
		if t == 400:
			_save("rue_nuit.png")
			get_tree().quit()


func _save(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name))
	print("capture ", name, "  habitants=", main.peds.peds.size(), " voitures=", main.traffic.cars.size())

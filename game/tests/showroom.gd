extends Node3D
## Rendu de controle : tous les vehicules et un echantillon d'habitants, captures en PNG.
## Usage : xvfb-run godot --rendering-driver opengl3 -s res://tests/showroom.gd -- <dossier>

var out_dir := "user://"
var frame := 0
var cam: Camera3D
var shots: Array = []


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	var root := get_tree().root
	var w := Node3D.new()
	add_child(w)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.62, 0.72, 0.85)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.72, 0.78)
	env.ambient_light_energy = 0.7
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	w.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-40, -30, 0)
	sun.shadow_enabled = true
	w.add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(200, 200)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.35, 0.36, 0.38)
	ground.material_override = gm
	w.add_child(ground)
	# vehicules
	var x := 0.0
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	for d in VehicleCatalog.defs():
		var L: float = d["dims"][0]
		var m := VehicleModel.new(d, VehicleCatalog.pick_color(rng, d))
		w.add_child(m)
		m.position = Vector3(x + L * 0.5, 0, 0)
		m.rotation.y = deg_to_rad(-90)
		var lbl := Label3D.new()
		lbl.text = String(d["nom"])
		lbl.font_size = 40
		lbl.pixel_size = 0.006
		lbl.position = Vector3(x + L * 0.5, 0.2, 2.2)
		lbl.rotation.x = -0.6
		w.add_child(lbl)
		x += L + 1.2
	# habitants
	var styles := ["", "boulanger", "boucher", "blouse", "serveur", "cuisinier", "magasin", "costume", "maire", "bleu_travail",
		"sport", "gendarme", "facteur", "agriculteur", "cure", "jeune", "senior", "chic", "", "", ""]
	var px := 0.0
	for i in styles.size():
		var r := {"seed": 1000 + i * 37, "sex": "f" if i % 3 == 1 else "h", "age": [34, 22, 45, 70, 28, 52, 19, 61, 40, 30, 25, 38, 44, 58, 66, 17, 80, 36, 24, 48, 33][i],
			"styles": ["sportif"] if i == 10 else ["flaneur"]}
		var look: Dictionary = Life._make_look(rng, r, styles[i])
		var h := Humanoid.new(look)
		w.add_child(h)
		h.position = Vector3(px, 0, 14)
		h.rotation.y = deg_to_rad(-15)
		if i == 4:
			h.gesture = "parler"
		px += 1.1
	cam = Camera3D.new()
	w.add_child(cam)
	shots = [
		["vehicules_1.png", Vector3(14, 4.5, 13), Vector3(14, 0.8, 0)],
		["vehicules_2.png", Vector3(44, 4.5, 13), Vector3(44, 0.8, 0)],
		["vehicules_3.png", Vector3(66, 5.5, 16), Vector3(66, 1.0, 0)],
		["habitants.png", Vector3(11, 1.8, 6.5), Vector3(11, 1.0, 14)],
		["habitants_proche.png", Vector3(4, 1.6, 10.5), Vector3(4, 1.1, 14)],
		["habitants_dos.png", Vector3(16, 1.7, 19.5), Vector3(16, 1.0, 14)],
	]
	get_tree().root.size = Vector2i(1600, 900)


func _process(_d: float) -> void:
	var root := get_tree().root
	frame += 1
	var k := frame / 20
	if k >= shots.size():
		get_tree().quit()
		return
	var s: Array = shots[k]
	cam.position = s[1]
	cam.look_at(s[2], Vector3.UP)
	cam.fov = 50
	for c in root.find_children("*", "Humanoid", true, false):
		(c as Humanoid).animate(0.016, 0.0)
	if frame % 20 == 19:
		var img := root.get_texture().get_image()
		img.save_png(out_dir.path_join(s[0]))
		print("capture ", s[0])

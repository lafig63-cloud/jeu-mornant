extends Node
## Vues aeriennes de lieux precis (cimetiere, parking, place...).
## Usage : xvfb-run godot --rendering-driver opengl3 res://tests/capture_lieux.tscn -- <dossier>

var main: Node
var out_dir := "user://"
var cam: Camera3D
var views := [
	["cimetiere", Vector3(280, 0, -140), Vector3(-30, 28, 30)],
	["tombes", Vector3(280, 0, -140), Vector3(6, 4, 6)],
	["parking", Vector3(-160, 0, 33), Vector3(-22, 18, -10)],
	["place", Vector3(-34, 0, -93), Vector3(18, 14, 18)],
	["jardins", Vector3(-325, 0, -120), Vector3(30, 30, 25)],
	["vieux_bourg", Vector3(-90, 0, 60), Vector3(25, 35, 25)],
	["rue", Vector3(-90, 0, 60), Vector3(6, 2.5, 3)],
	["parking_sol", Vector3(-160, 0, 33), Vector3(-9, 2.5, -4)],
]
var i := 0
var t := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	get_tree().root.size = Vector2i(1600, 900)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)


func _process(_d: float) -> void:
	if not main.get("_started"):
		return
	if cam == null:
		cam = Camera3D.new()
		cam.fov = 60.0
		add_child(cam)
		main.player.set_active(false)
	if i >= views.size():
		get_tree().quit()
		return
	var v: Array = views[i]
	var p: Vector3 = v[1]
	main.world.focus = p
	main.player.global_position = p + Vector3.UP * 400.0
	main.hud.visible = false
	t += 1
	if t < 240:
		return
	var gh: float = main.world.ground_height(p.x, p.z)
	if is_nan(gh):
		gh = 350.0
	p.y = gh
	cam.global_position = p + v[2]
	cam.look_at(p, Vector3.UP)
	cam.current = true
	if t < 260:
		return
	get_viewport().get_texture().get_image().save_png(out_dir.path_join("%s.png" % v[0]))
	t = 0
	i += 1

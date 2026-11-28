extends Node
## Captures de la mini-carte et de la grande carte (Tab) a plusieurs zooms.

var main: Node
var out_dir := "user://"
var t := 0
var step := 0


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
	t += 1
	if t == 150:
		_save("carte_mini.png")
		main.hud.toggle_map()
		main.hud.bigmap.full_zoom_m = 700.0
	elif t == 170:
		_save("carte_tab_700m.png")
		main.hud.bigmap.full_zoom_m = 2200.0
		main.hud.bigmap.queue_redraw()
	elif t == 190:
		_save("carte_tab_2200m.png")
		main.hud.bigmap.full_zoom_m = 300.0
		main.hud.bigmap.queue_redraw()
	elif t == 210:
		_save("carte_tab_300m.png")
		get_tree().quit()


func _save(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name))
	print("capture ", name)

extends Node
## Sonde le sol (collisions) en travers d'une route : cherche les fentes / marches.
## Usage : godot --headless res://tests/sonde_sol.tscn -- x z [rayon]
var main: Node
var t := 0
var cx := 0.0
var cz := 0.0
var r := 14.0

func _ready() -> void:
	var a := OS.get_cmdline_user_args()
	cx = float(a[0]); cz = float(a[1])
	if a.size() > 2: r = float(a[2])
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)

func _process(_d: float) -> void:
	if not main.get("_started"):
		return
	t += 1
	if t == 2:
		main.player.global_position = Vector3(cx, 500, cz)
		main.world.focus = Vector3(cx, 0, cz)
	if t < 400:
		return
	var sp: PhysicsDirectSpaceState3D = main.get_world_3d().direct_space_state
	var g: RoadGraph = main.graph
	var worst := []
	var names := {}
	for key in main.world._loaded:
		var c0: Dictionary = main.world._loaded[key]
		var fn: Array = c0.get("fnames", [])
		for i in mini(fn.size(), c0["col_nodes"].size()):
			names[c0["col_nodes"][i].get_instance_id()] = fn[i]
	for ei in g.car_edges_near(Vector3(cx, 0, cz), 0.0, r):
		var L: float = g.edges[ei]["len"]
		var hw: float = float(g.edges[ei]["w"]) * 0.5
		var s2 := 0.0
		while s2 < L:
			var smp: Array = g.sample(ei, s2, 1, 0.0)
			var c: Vector3 = smp[0]
			var tan: Vector3 = smp[1]
			var side := tan.cross(Vector3.UP).normalized()
			var prev := NAN
			var prev_n := ""
			var o := -hw - 2.5
			while o <= hw + 2.5:
				var pp := c + side * o
				var q := PhysicsRayQueryParameters3D.create(pp + Vector3.UP * 6.0, pp - Vector3.UP * 20.0, 1)
				var h := sp.intersect_ray(q)
				var y: float = NAN if h.is_empty() else h["position"].y
				var nm: String = "?" if h.is_empty() else String(names.get((h["collider"] as Object).get_instance_id(), "objet"))
				if is_nan(y):
					worst.append([99.0, pp, "TROU", ei, o])
				elif not is_nan(prev) and absf(y - prev) > 0.12 and not ("buildings" in nm or "buildings" in prev_n):
					worst.append([absf(y - prev), Vector3(pp.x, y, pp.z), "%s %s->%s %+.2f" % ["marche", prev_n, nm, y - prev], ei, o])
				prev = y
				prev_n = nm
				o += 0.25
			s2 += 1.0
	worst.sort_custom(func(a, b): return a[0] > b[0])
	print("defauts : ", worst.size())
	for w in worst.slice(0, 30):
		print("  %s %.2f m a %s (troncon %d, decalage %.2f)" % [w[2], w[0], w[1].snappedf(0.1), w[3], w[4]])
	get_tree().quit()

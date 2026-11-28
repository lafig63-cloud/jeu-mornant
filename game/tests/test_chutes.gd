extends Node
## Conduite automatique longue (en temps physique) : la voiture enchaine les routes a vitesse
## reelle et on note chaque endroit ou elle passe sous la route.
## Usage : godot --headless res://tests/test_chutes.tscn [-- secondes vitesse_kmh]

var main: Node
var car: Car
var g: RoadGraph
var ei := -1
var dir := 1
var falls := 0
var drove := 0.0
var time := 0.0
var duration := 240.0
var target_kmh := 80.0
var warm := 0.0
var stuck := 0.0
var last_pos := Vector3.ZERO
var rng := RandomNumberGenerator.new()
var max_kmh := 0.0
var fall_log: Array = []
var why := {}


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() >= 1:
		duration = float(args[0])
	if args.size() >= 2:
		target_kmh = float(args[1])
	rng.seed = 7
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)


func _physics_process(delta: float) -> void:
	if not main.get("_started"):
		return
	g = main.graph
	if car == null:
		car = Car.new()
		car.setup(VehicleCatalog.get_def("compacte"), Color.RED)
		main.actors.add_child(car)
		main.cars.append(car)
		main.current_car = car
		car.driven = true
		main.player.set_active(false)
		main.rig.set_target(car, true)
		_teleport()
		return
	if warm > 0.0:
		warm -= delta
		car.linear_velocity = Vector3.ZERO
		return
	time += delta
	if time > duration:
		print("RESULTAT : %d chutes, %.1f km parcourus en %.0f s (max %.0f km/h)" % [falls, drove / 1000.0, time, max_kmh])
		print(why)
		for l in fall_log:
			print(l)
		get_tree().quit()
		return
	var pos := car.global_position
	if OS.get_cmdline_user_args().size() >= 3 and fmod(time, 1.0) < delta:
		print("t=%.0f pos=%s v=%.1f km/h fwd=%.2f back=%.2f sleeping=%s frozen=%s mode=%s" % [time, pos.snappedf(0.1), car.speed_kmh,
			Input.get_action_strength("move_forward"), Input.get_action_strength("move_back"), car.sleeping, car.freeze, car.process_mode])
	drove += Vector2(pos.x - last_pos.x, pos.z - last_pos.z).length()
	last_pos = pos
	max_kmh = maxf(max_kmh, car.speed_kmh)
	# position sur le troncon courant
	var L: float = g.edges[ei]["len"]
	var lat := g.lane_offset(ei)
	var best_s := 0.0
	var best_d := INF
	var ss := 0.0
	while ss <= L:
		var q: Vector3 = g.sample(ei, ss if dir > 0 else L - ss, dir, lat)[0]
		var d := Vector2(q.x - pos.x, q.z - pos.z).length()
		if d < best_d:
			best_d = d
			best_s = ss
		ss += 2.0
	var ref: Vector3 = g.sample(ei, best_s if dir > 0 else L - best_s, dir, lat)[0]
	if pos.y < ref.y - 2.0 and best_d < 5.0:
		falls += 1
		var gh: float = main.world.ground_height(pos.x, pos.z)
		fall_log.append("CHUTE %s (%s) voiture y=%.1f route y=%.1f sol=%.1f %.0f km/h" % [
			pos.snappedf(0.1), g.edges[ei]["kind"], pos.y, ref.y, gh, car.speed_kmh])
		_teleport()
		return
	if best_d > 25.0:
		why["loin"] = why.get("loin", 0) + 1
		_teleport()
		return
	# visee : 10 m + vitesse devant
	var look := 8.0 + car.speed_kmh / 3.6 * 0.6
	var aim_s := best_s + look
	var aim: Vector3
	if aim_s <= L:
		aim = g.sample(ei, aim_s if dir > 0 else L - aim_s, dir, lat)[0]
	else:
		aim = g.sample(ei, L if dir > 0 else 0.0, dir, lat)[0]
	if best_s > L - 6.0:
		if not _next_edge():
			why["impasse"] = why.get("impasse", 0) + 1
			_teleport()
			return
	var to := car.global_transform.affine_inverse() * aim
	var ang := atan2(-to.x, -to.z)   # positif = a gauche
	Input.action_release("move_left")
	Input.action_release("move_right")
	if ang > 0.02:
		Input.action_press("move_left", clampf(ang * 2.5, 0.0, 1.0))
	elif ang < -0.02:
		Input.action_press("move_right", clampf(-ang * 2.5, 0.0, 1.0))
	# vitesse : moins vite dans les virages serres
	var want := target_kmh * clampf(1.2 - absf(ang) * 1.5, 0.35, 1.0)
	Input.action_release("move_forward")
	Input.action_release("move_back")
	if car.speed_kmh < want:
		Input.action_press("move_forward", 1.0)
	elif car.speed_kmh > want + 8.0:
		Input.action_press("move_back", 0.6)
	if car.speed_kmh < 3.0:
		stuck += delta
		if stuck > 6.0:
			why["bloque"] = why.get("bloque", 0) + 1
			var sp := car.get_world_3d().direct_space_state
			var o := car.global_position + Vector3.UP * 0.5
			var hq := PhysicsRayQueryParameters3D.create(o, o - car.global_basis.z * 6.0, 1 | 2)
			hq.exclude = [car.get_rid()]
			var hit := sp.intersect_ray(hq)
			var what := "rien"
			if not hit.is_empty():
				var col: Object = hit["collider"]
				what = "%s %s a %.1f m" % [col.get_class(), (col as Node).name if col is Node else "", o.distance_to(hit["position"])]
			var sq := PhysicsShapeQueryParameters3D.new()
			var bs := BoxShape3D.new()
			bs.size = Vector3(2.4, 1.6, 5.0)
			sq.shape = bs
			sq.transform = car.global_transform.translated_local(Vector3(0, 0.6, 0))
			sq.collision_mask = 0xFFFF
			sq.exclude = [car.get_rid()]
			for r in sp.intersect_shape(sq, 8):
				var co: Object = r["collider"]
				var nm := ""
				if co is Node:
					var nd := co as Node
					nm = "%s/%s L%d" % [nd.get_parent().name if nd.get_parent() else "", nd.name, (co as CollisionObject3D).collision_layer]
					if nd.get_parent() and nd.get_parent().get_parent():
						nm = nd.get_parent().get_parent().name + "/" + nm
				what += " | " + nm
			what += _walls_near(car.global_position, ref.y)
			fall_log.append("BLOQUE %s route y=%.1f sol=%.1f haut=%.2f devant: %s, temps %.0f s" % [car.global_position.snappedf(0.1), ref.y,
				main.world.ground_height(car.global_position.x, car.global_position.z), car.global_basis.y.y, what, time])
			_teleport()
	else:
		stuck = 0.0


func _next_edge() -> bool:
	var n := g.end_node(ei, dir)
	var opts: Array = []
	for e2 in g.node_edges[n]:
		if e2 == ei or not (e2 in g.car_edges):
			continue
		var d2 := g.car_dir_from(e2, n)
		if d2 == 0:
			continue
		opts.append([e2, d2])
	if opts.is_empty():
		return false
	var o: Array = opts[rng.randi() % opts.size()]
	ei = o[0]
	dir = o[1]
	return true


func _teleport() -> void:
	var near := g.car_edges_near(main.player.global_position if car == null else car.global_position, 0.0, 1500.0)
	if near.is_empty():
		near = g.car_edges
	for tries in 50:
		ei = near[rng.randi() % near.size()]
		if g.edges[ei]["len"] > 60.0:
			break
	dir = 1
	var s: Array = g.sample(ei, 4.0, 1, g.lane_offset(ei))
	var pos: Vector3 = s[0]
	car.linear_velocity = Vector3.ZERO
	car.angular_velocity = Vector3.ZERO
	car.global_transform = Transform3D(Basis.looking_at(s[1], Vector3.UP), pos + Vector3.UP * (car.ride_height() + 0.3))
	main.world.focus = pos
	last_pos = car.global_position
	warm = 2.0
	stuck = 0.0


func _walls_near(p: Vector3, ry: float) -> String:
	var cnt := {}
	var ex := {}
	for key in main.world._loaded:
		var c: Dictionary = main.world._loaded[key]
		var names: Array = c.get("fnames", [])
		for fi in c["faces"].size():
			var f: PackedVector3Array = c["faces"][fi]
			var nm: String = names[fi] if fi < names.size() else "?"
			var i := 0
			while i + 2 < f.size():
				var a := f[i]
				var b := f[i + 1]
				var d := f[i + 2]
				i += 3
				var ce := (a + b + d) / 3.0
				if absf(ce.x - p.x) > 4.0 or absf(ce.z - p.z) > 4.0:
					continue
				var top := maxf(a.y, maxf(b.y, d.y))
				if top < ry + 0.3 or minf(a.y, minf(b.y, d.y)) > ry + 1.5:
					continue
				var n := (b - a).cross(d - a).normalized()
				cnt[nm] = cnt.get(nm, 0) + 1
				if not ex.has(nm):
					ex[nm] = "%s..%s n=%s" % [a.snappedf(0.1), top, n.snappedf(0.1)]
	return " MURS:" + str(cnt) + " " + str(ex)

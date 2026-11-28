extends Node
## Test des routes : vues au ras de la chaussee + conduite automatique (mesure des secousses).
## Usage : xvfb-run godot --rendering-driver opengl3 res://tests/capture_route.tscn -- <dossier>

var main: Node
var out_dir := "user://"
var step := 0
var t := 0
var views: Array = []
var car: Car
var log_y: Array = []
var max_jerk := 0.0
var max_ang := 0.0
var start_pos := Vector3.ZERO


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	get_tree().root.size = Vector2i(1600, 900)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)


func _plan() -> void:
	var g: RoadGraph = main.graph
	var p: Vector3 = main.player.global_position
	var near := g.car_edges_near(p, 0.0, 700.0)
	near.sort_custom(func(a: int, b: int) -> bool: return g.edges[a]["len"] > g.edges[b]["len"])
	var kinds := {}
	for ei in near:
		var k: String = g.edges[ei]["kind"]
		if kinds.get(k, 0) >= 2:
			continue
		kinds[k] = kinds.get(k, 0) + 1
		views.append(ei)
		if views.size() >= 6:
			break


func _process(_d: float) -> void:
	if not main.get("_started"):
		return
	t += 1
	var g: RoadGraph = main.graph
	if step == 0:
		Life.time_min = floor(Life.time_min / 1440.0) * 1440.0 + 11.0 * 60.0
		_plan()
		step = 1
		t = 0
		return
	var i := step - 1
	if i < views.size():
		var ei: int = views[i]
		var L: float = g.edges[ei]["len"]
		var s: Array = g.sample(ei, L * 0.3, 1, g.edges[ei]["w"] * 0.5 + 1.2)
		var pos: Vector3 = s[0]
		var tan: Vector3 = s[1]
		if t == 1:
			main.player.global_position = pos + Vector3.UP * 1.0
			main.world.focus = pos
		if t == 3:
			main.rig.yaw = atan2(tan.x, tan.z) + PI
		if t == 160:
			_save("route_%d_%s.png" % [i, g.edges[ei]["kind"]])
			step += 1
			t = 0
		return
	if i == views.size():
		# conduite : une voiture sur la route la plus longue, accelerateur enfonce
		var ei: int = views[0]
		if t == 1:
			var s: Array = g.sample(ei, 5.0, 1, g.lane_offset(ei))
			car = Car.new()
			car.setup(VehicleCatalog.get_def("compacte"), Color(0.8, 0.1, 0.1))
			main.add_child(car)
			main.cars.append(car)
			var pos: Vector3 = s[0]
			var tan: Vector3 = s[1]
			car.global_position = pos + Vector3.UP * 1.0
			car.look_at(car.global_position + tan, Vector3.UP)
			start_pos = car.global_position
			main.current_car = car
			car.driven = true
			main.player.set_active(false)
			main.rig.set_target(car, true)
			main.world.focus = car.global_position
		if t > 40 and t < 520:
			Input.action_press("move_forward", 0.7)
			# suit la route : braque vers le point du troncon 12 m devant
			var best_s := 0.0
			var best_d := INF
			var L: float = g.edges[ei]["len"]
			var ss := 0.0
			while ss < L:
				var q: Vector3 = g.sample(ei, ss, 1, g.lane_offset(ei))[0]
				var d := q.distance_to(car.global_position)
				if d < best_d:
					best_d = d
					best_s = ss
				ss += 2.0
			var aim: Vector3 = g.sample(ei, minf(best_s + 12.0, L), 1, g.lane_offset(ei))[0]
			var to := car.global_transform.affine_inverse() * aim
			Input.action_release("move_left")
			Input.action_release("move_right")
			if to.x < -0.4:
				Input.action_press("move_left", clampf(-to.x / 4.0, 0.0, 1.0))
			elif to.x > 0.4:
				Input.action_press("move_right", clampf(to.x / 4.0, 0.0, 1.0))
			if t > 80:
				max_ang = maxf(max_ang, Vector2(car.angular_velocity.x, car.angular_velocity.z).length())
				log_y.append(car.linear_velocity.y)
				if log_y.size() > 2:
					max_jerk = maxf(max_jerk, absf(log_y[-1] - log_y[-2]) * 60.0)
			if t == 300:
				_save("conduite.png")
		if t == 521:
			Input.action_release("move_forward")
			print("conduite : %.0f m parcourus, vitesse %.0f km/h, acceleration verticale max %.1f m/s2, roulis/tangage max %.2f rad/s" % [
				car.global_position.distance_to(start_pos), car.speed_kmh, max_jerk, max_ang])
			get_tree().quit()


func _save(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name))
	print("capture ", name)

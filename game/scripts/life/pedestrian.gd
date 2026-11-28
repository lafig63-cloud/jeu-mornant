class_name Pedestrian
extends AnimatableBody3D
## Un habitant affiche en 3D (pres du joueur). Il suit son emploi du temps (Life) :
## marche sur les trottoirs jusqu'a sa destination, attend devant sa boutique, se promene,
## discute avec les autres, reagit au joueur (fuite, colere, suivre), tombe si on le renverse.

signal arrived_inside(ped: Pedestrian)

var rid := -1
var res: Dictionary
var model: Humanoid
var state := "idle"          # walk, idle, wander, talk, flee, follow, fallen, angry, player_talk
var path := PackedVector3Array()
var path_i := 0
var speed := 1.35
var dest := Vector3.INF
var dest_inside := false
var act_idx := -1
var act_kind := ""
var wander_center := Vector3.INF
var wander_radius := 0.0
var talk_partner: Pedestrian
var cooldown := 0.0
var follow_until := 0.0
var _timer := 0.0
var _bubble: Label3D
var _bubble_t := 0.0
var _yaw := 0.0
var _ground_t := 0.0
var _y := 0.0
var _vel := Vector3.ZERO
var _rng := RandomNumberGenerator.new()
var _work_look := false
var _graph: RoadGraph


func setup(id: int, g: RoadGraph, work_look: bool) -> void:
	rid = id
	res = Life.residents[id]
	_graph = g
	_rng.seed = int(res["seed"]) + Time.get_ticks_msec()
	_work_look = work_look
	var age: int = res["age"]
	speed = 1.35 * (0.75 if age > 72 else 1.0) * (0.9 + _rng.randf() * 0.25)


func _ready() -> void:
	collision_layer = 8
	collision_mask = 0
	sync_to_physics = false
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.28
	cap.height = 1.75
	cs.shape = cap
	cs.position.y = 0.88
	add_child(cs)
	model = Humanoid.new(res["look_work"] if _work_look else res["look_civil"])
	add_child(model)
	_bubble = Label3D.new()
	_bubble.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bubble.font_size = 40
	_bubble.pixel_size = 0.0055
	_bubble.outline_size = 10
	_bubble.position.y = 2.25
	_bubble.visible = false
	_bubble.no_depth_test = false
	_bubble.width = 420.0
	_bubble.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(_bubble)
	_y = global_position.y


func display_name() -> String:
	return String(res["first"])


func say(text: String, color := Color(1, 1, 1), t := 3.2) -> void:
	_bubble.text = text
	_bubble.modulate = color
	_bubble.visible = true
	_bubble_t = t


## Aller a pos ; inside = rentrer dans le batiment a l'arrivee (disparait)
func go_to(pos: Vector3, inside: bool) -> void:
	dest = pos
	dest_inside = inside
	if _graph:
		path = _graph.walk_path(global_position, pos)
	else:
		path = PackedVector3Array([global_position, pos])
	path_i = 0
	state = "walk"


func wander(center: Vector3, radius: float) -> void:
	wander_center = center
	wander_radius = radius
	state = "wander"
	_timer = _rng.randf_range(2.0, 8.0)
	path = PackedVector3Array()


func stand(t := 0.0) -> void:
	state = "idle"
	_timer = t
	path = PackedVector3Array()


func busy() -> bool:
	return state in ["talk", "fallen", "player_talk", "angry", "flee", "angry_run", "follow"]


func _physics_process(delta: float) -> void:
	cooldown = maxf(cooldown - delta, 0.0)
	if _bubble_t > 0.0:
		_bubble_t -= delta
		if _bubble_t <= 0.0:
			_bubble.visible = false
	var move := Vector3.ZERO
	var spd := 0.0
	match state:
		"walk":
			move = _follow_path(delta)
			spd = speed
			if move == Vector3.ZERO:
				if dest_inside:
					state = "gone"
					arrived_inside.emit(self)
				else:
					stand()
		"wander":
			if path.is_empty() or path_i >= path.size():
				_timer -= delta
				if _timer <= 0.0 and _graph:
					var p := _graph.random_point_near(wander_center, wander_radius, _rng)
					p += Vector3(_rng.randf_range(-4, 4), 0, _rng.randf_range(-4, 4))
					path = _graph.walk_path(global_position, p)
					path_i = 0
					_timer = _rng.randf_range(3.0, 12.0)
			else:
				move = _follow_path(delta)
				spd = speed * 0.8
		"flee", "angry_run":
			_timer -= delta
			var away := global_position - (Game.player.global_position if Game.player else global_position)
			away.y = 0.0
			if state == "angry_run":
				away = -away
			if away.length() > 0.1:
				move = away.normalized()
			spd = speed * 2.6
			if _timer <= 0.0 or (state == "angry_run" and away.length() < 1.2):
				if state == "angry_run" and Game.player and away.length() < 1.6:
					_push_player()
				stand(2.0)
		"follow":
			if Game.player and is_instance_valid(Game.player):
				var to := Game.player.global_position - global_position
				to.y = 0.0
				if to.length() > 2.4:
					move = to.normalized()
					spd = clampf(to.length() * 0.9, speed, 6.5)
				if to.length() > 60.0:
					global_position = Game.player.global_position - to.normalized() * 2.0
			if Life.time_min > follow_until:
				say(Life.line("suivre_fin"))
				stand(1.0)
		"fallen":
			_timer -= delta
			if _timer <= 0.0:
				model.fallen = false
				state = "flee"
				_timer = 4.0
				model.gesture = ""
		"idle", "talk", "player_talk", "angry":
			if _timer > 0.0:
				_timer -= delta
				if _timer <= 0.0 and state in ["angry", "talk"]:
					state = "idle"
					model.gesture = ""
	if move != Vector3.ZERO:
		move.y = 0.0
		var step := move.normalized() * spd * delta
		_vel = step / maxf(delta, 0.0001)
		global_position += step
		_yaw = atan2(-move.x, -move.z)
	else:
		_vel = Vector3.ZERO
	model.rotation.y = lerp_angle(model.rotation.y, _yaw, 1.0 - exp(-delta * 8.0))
	_update_ground(delta)
	model.animate(delta, _vel.length())


func _follow_path(_delta: float) -> Vector3:
	while path_i < path.size():
		var tgt := path[path_i]
		var d := Vector2(tgt.x - global_position.x, tgt.z - global_position.z)
		if d.length() < 0.7:
			path_i += 1
			continue
		return Vector3(d.x, 0, d.y)
	return Vector3.ZERO


func _update_ground(delta: float) -> void:
	_ground_t -= delta
	if _ground_t <= 0.0:
		_ground_t = 0.25
		var p := global_position
		var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, p.y + 1.6, p.z), Vector3(p.x, p.y - 8.0, p.z), 1)
		var hit := get_world_3d().direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			_y = hit["position"].y
		elif path_i < path.size():
			_y = path[path_i].y
	global_position.y = lerpf(global_position.y, _y, 1.0 - exp(-delta * 10.0))


func face(p: Vector3) -> void:
	var to := p - global_position
	_yaw = atan2(-to.x, -to.z)


## Renverse par un vehicule
func knock(from: Vector3) -> void:
	if state == "fallen":
		return
	state = "fallen"
	_timer = 4.5
	model.fallen = true
	face(from)
	say(Life.line("heurte"), Color(1, 0.4, 0.3))
	global_position += (global_position - from).normalized() * 1.2 * Vector3(1, 0, 1)


func dodge(car_pos: Vector3, car_fwd: Vector3) -> void:
	if state == "fallen" or cooldown > 0.0:
		return
	var side := car_fwd.cross(Vector3.UP).normalized()
	if side.dot(global_position - car_pos) < 0.0:
		side = -side
	global_position += side * 1.8
	say(Life.line("esquive"), Color(1, 0.8, 0.4), 2.0)
	model.gesture = "peur"
	cooldown = 3.0
	stand(1.5)


func flee(t := 5.0) -> void:
	state = "flee"
	_timer = t


func get_angry(t := 4.0) -> void:
	state = "angry_run"
	_timer = t
	model.gesture = "dispute"


func _push_player() -> void:
	var p := Game.player
	if p is Player:
		var dir: Vector3 = (p.global_position - global_position)
		dir.y = 0.0
		(p as Player).velocity += dir.normalized() * 7.0 + Vector3.UP * 2.5
		Game.say("%s t'a bouscule !" % display_name())
	model.gesture = "dispute"

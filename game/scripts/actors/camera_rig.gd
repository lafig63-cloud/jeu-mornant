class_name CameraRig
extends Node3D
## Camera a la troisieme personne : souris pour tourner, molette pour zoomer.
## En voiture, elle revient doucement derriere le vehicule.

@export var mouse_sensitivity := 0.0025
var target: Node3D
var car_mode := false
var yaw := 0.0
var pitch := -0.25

var _arm: SpringArm3D
var _cam: Camera3D
var _distance := 4.5
var _idle_mouse := 10.0
# plans cinematiques (discussions) : camera libre qui cadre deux personnages
var _cine: Camera3D
var cine_on := false
var _cine_a: Node3D       # le joueur
var _cine_b: Node3D       # son interlocuteur
var _shot := 0            # 0 plan large, 1 champ (sur b, par-dessus l'epaule de a), 2 contrechamp, 3 gros plan b
var _shot_t := 0.0
var _side := 1.0


func _ready() -> void:
	_arm = SpringArm3D.new()
	_arm.collision_mask = 1
	_arm.margin = 0.3
	add_child(_arm)
	_cam = Camera3D.new()
	_cam.near = 0.1
	_cam.far = 14000.0
	_cam.fov = 70.0
	_arm.add_child(_cam)
	_cam.current = true
	_cine = Camera3D.new()
	_cine.near = 0.05
	_cine.far = 14000.0
	_cine.fov = 42.0
	add_child(_cine)
	_cine.top_level = true


func set_target(t: Node3D, is_car: bool) -> void:
	target = t
	car_mode = is_car
	_distance = 7.5 if is_car else 4.5
	_arm.clear_excluded_objects()
	if t is CollisionObject3D:
		_arm.add_excluded_object((t as CollisionObject3D).get_rid())


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * mouse_sensitivity
		pitch = clampf(pitch - event.relative.y * mouse_sensitivity, -1.3, 0.5)
		_idle_mouse = 0.0
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_distance = maxf(_distance - 0.6, 2.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_distance = minf(_distance + 0.6, 25.0)


## Debut d'une discussion : a = joueur, b = interlocuteur. Les plans changent a chaque replique.
func start_cine(a: Node3D, b: Node3D) -> void:
	_cine_a = a
	_cine_b = b
	cine_on = true
	_side = 1.0 if randf() < 0.5 else -1.0
	# cote de la camera : celui ou il y a de la place (rue plutot que facade)
	var free_r := _shot_free(1.0)
	var free_l := _shot_free(-1.0)
	_side = 1.0 if free_r >= free_l else -1.0
	set_shot(0, true)
	_cine.current = true


func _shot_free(side: float) -> float:
	var a := _cine_a.global_position
	var b := _cine_b.global_position
	var mid := (a + b) * 0.5 + Vector3.UP * 1.4
	var ab := b - a
	ab.y = 0.0
	var right := ab.normalized().cross(Vector3.UP) * side if ab.length() > 0.1 else Vector3.RIGHT * side
	var q := PhysicsRayQueryParameters3D.create(mid, mid + right * 4.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(q)
	return 4.0 if hit.is_empty() else mid.distance_to(hit["position"])


func stop_cine() -> void:
	cine_on = false
	_cam.current = true


## kind : 0 plan large, 1 sur l'interlocuteur (il parle), 2 sur le joueur (il parle), 3 gros plan
func set_shot(kind: int, cut := true) -> void:
	_shot = kind
	_shot_t = 0.0
	if not (_cine_a and _cine_b and is_inside_tree()):
		return
	# on cherche une variante du plan ou rien ne bouche la vue (mur, voiture, arbre)
	_cfg = Vector3(_side, 1.0, 0.0)
	var found := false
	for sd in [_side, -_side]:
		for sc in [1.0, 0.7, 0.45]:
			for up in [0.0, 0.9]:
				var c := Vector3(sd, sc, up)
				var pl := _shot_pos_look(c, 0.0)
				if _clear(pl[1], pl[0]):
					_cfg = c
					found = true
					break
			if found:
				break
		if found:
			break
	if not found and _shot != 0:
		# le plan demande est bouche : plan de profil sur les deux personnages
		_shot = 0
		for sd in [_side, -_side]:
			for sc in [1.0, 0.7, 0.45]:
				var c := Vector3(sd, sc, 0.0)
				var pl := _shot_pos_look(c, 0.0)
				if _clear(pl[1], pl[0]):
					_cfg = c
					found = true
					break
			if found:
				break
	if not found:
		# plan en plongee, au-dessus des deux personnages
		_shot = 4
	if cut:
		_cine.global_transform = _shot_xf(0.0)


var _cfg := Vector3(1, 1, 0)   # cote, distance, rehausse du plan choisi


func _shot_pos_look(c: Vector3, t: float) -> Array:
	var a := _cine_a.global_position
	var b := _cine_b.global_position
	var ab := b - a
	ab.y = 0.0
	if ab.length() < 0.2:
		ab = Vector3(0, 0, -1)
	var fwd := ab.normalized()
	var right := fwd.cross(Vector3.UP).normalized() * c.x
	var k := c.y
	var lift := Vector3.UP * c.z
	var head_a := a + Vector3.UP * 1.6
	var head_b := b + Vector3.UP * 1.6
	var drift := t * 0.06        # lent travelling, comme au cinema
	var pos: Vector3
	var look: Vector3
	match _shot:
		0:
			var mid := (a + b) * 0.5
			pos = mid + right * (3.4 * k + drift) + Vector3.UP * 1.55 - fwd * 0.4 + lift
			look = mid + Vector3.UP * 1.35
		1:
			pos = a - fwd * (1.25 * k + drift * 0.5) + right * 0.8 + Vector3.UP * 1.78 + lift * 0.5
			look = head_b - Vector3.UP * 0.08
		2:
			pos = b + fwd * (1.25 * k + drift * 0.5) + right * 0.8 + Vector3.UP * 1.78 + lift * 0.5
			look = head_a - Vector3.UP * 0.08
		3:
			pos = b - fwd * (1.15 * k - drift * 0.3) + right * 0.35 + Vector3.UP * 1.62 + lift * 0.5
			look = head_b - Vector3.UP * 0.05
		_:
			var mid := (a + b) * 0.5
			pos = mid + right * 1.2 - fwd * 0.3 + Vector3.UP * (4.2 + drift)
			look = mid + Vector3.UP * 1.0
	return [pos, look]


func _shot_xf(t: float) -> Transform3D:
	var pl := _shot_pos_look(_cfg, t)
	var xf := Transform3D(Basis.IDENTITY, pl[0])
	return xf.looking_at(pl[1], Vector3.UP)


## Rien entre la camera et le sujet (batiments, terrain, vehicules), et pas de camera dans un mur
func _clear(look: Vector3, pos: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(look, pos + (pos - look).normalized() * 0.3, 1 | 2)
	if not space.intersect_ray(q).is_empty():
		return false
	return true


func _process(delta: float) -> void:
	if cine_on and is_instance_valid(_cine_a) and is_instance_valid(_cine_b):
		_shot_t += delta
		var goal := _shot_xf(_shot_t)
		_cine.global_transform = _cine.global_transform.interpolate_with(goal, 1.0 - exp(-delta * 3.0))
	if target == null:
		return
	_idle_mouse += delta
	# manette : stick droit
	var look := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if look.length() > 0.1:
		yaw -= look.x * delta * 2.5
		pitch = clampf(pitch - look.y * delta * 1.8, -1.3, 0.5)
		_idle_mouse = 0.0
	# en voiture, camera un peu plus haute : on voit par-dessus les talus (moins l'impression d'etre "sous terre")
	var height := 2.15 if car_mode else 1.55
	var goal := target.global_position + Vector3.UP * height
	global_position = global_position.lerp(goal, 1.0 - exp(-delta * (14.0 if car_mode else 20.0)))
	if car_mode and target is RigidBody3D:
		var body := target as RigidBody3D
		var spd := body.linear_velocity.length()
		if _idle_mouse > 1.2 and spd > 2.0:
			var car_yaw := body.global_rotation.y
			# en marche arriere on garde la camera derriere quand meme
			yaw = lerp_angle(yaw, car_yaw, 1.0 - exp(-delta * 2.5))
			pitch = lerpf(pitch, -0.27, 1.0 - exp(-delta * 1.5))
		_cam.fov = lerpf(_cam.fov, 70.0 + clampf(spd * 0.5, 0.0, 18.0), 1.0 - exp(-delta * 3.0))
	else:
		_cam.fov = lerpf(_cam.fov, 70.0, 1.0 - exp(-delta * 3.0))
	rotation = Vector3(pitch, yaw, 0.0)
	_arm.spring_length = lerpf(_arm.spring_length, _distance, 1.0 - exp(-delta * 6.0))


func get_camera() -> Camera3D:
	return _cam

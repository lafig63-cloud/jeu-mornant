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


func _process(delta: float) -> void:
	if target == null:
		return
	_idle_mouse += delta
	# manette : stick droit
	var look := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	if look.length() > 0.1:
		yaw -= look.x * delta * 2.5
		pitch = clampf(pitch - look.y * delta * 1.8, -1.3, 0.5)
		_idle_mouse = 0.0
	var height := 1.7 if car_mode else 1.55
	var goal := target.global_position + Vector3.UP * height
	global_position = global_position.lerp(goal, 1.0 - exp(-delta * (14.0 if car_mode else 20.0)))
	if car_mode and target is RigidBody3D:
		var body := target as RigidBody3D
		var spd := body.linear_velocity.length()
		if _idle_mouse > 1.2 and spd > 2.0:
			var car_yaw := body.global_rotation.y
			# en marche arriere on garde la camera derriere quand meme
			yaw = lerp_angle(yaw, car_yaw, 1.0 - exp(-delta * 2.5))
			pitch = lerpf(pitch, -0.22, 1.0 - exp(-delta * 1.5))
		_cam.fov = lerpf(_cam.fov, 70.0 + clampf(spd * 0.5, 0.0, 18.0), 1.0 - exp(-delta * 3.0))
	else:
		_cam.fov = lerpf(_cam.fov, 70.0, 1.0 - exp(-delta * 3.0))
	rotation = Vector3(pitch, yaw, 0.0)
	_arm.spring_length = lerpf(_arm.spring_length, _distance, 1.0 - exp(-delta * 6.0))


func get_camera() -> Camera3D:
	return _cam

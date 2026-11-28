class_name Player
extends CharacterBody3D
## Personnage a pied, vue a la troisieme personne.

@export var walk_speed := 4.0
@export var run_speed := 8.5
@export var jump_velocity := 5.0

var camera_yaw := 0.0     # fourni par la camera, pour se deplacer "vers l'avant de l'ecran"
var active := true
var can_sprint := true    # faux quand on est a bout de souffle (voir survival.gd)
var model: Humanoid

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
var _shape: CollisionShape3D


func _ready() -> void:
	collision_layer = 4
	collision_mask = 1 | 2
	floor_max_angle = deg_to_rad(60)
	floor_snap_length = 0.45
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.32
	cap.height = 1.8
	cs.shape = cap
	cs.position.y = 0.9
	add_child(cs)
	_shape = cs
	model = Humanoid.new({"sex": "h", "age": 28, "top": "tshirt", "top_col": Color(0.15, 0.35, 0.8), "bottom": "jean", "bottom_col": Color(0.1, 0.12, 0.25)})
	add_child(model)


func _physics_process(delta: float) -> void:
	if not active:
		return
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var dir := Basis(Vector3.UP, camera_yaw) * Vector3(input.x, 0, input.y)
	var speed := run_speed if Input.is_action_pressed("sprint") and can_sprint else walk_speed
	var target := dir * speed
	var accel := 12.0 if is_on_floor() else 3.0
	velocity.x = move_toward(velocity.x, target.x, accel * speed * delta)
	velocity.z = move_toward(velocity.z, target.z, accel * speed * delta)
	if is_on_floor():
		if Input.is_action_just_pressed("jump"):
			velocity.y = jump_velocity
	else:
		velocity.y -= _gravity * delta
	move_and_slide()

	var flat := Vector2(velocity.x, velocity.z)
	if flat.length() > 0.3:
		var target_yaw := atan2(-velocity.x, -velocity.z)
		model.rotation.y = lerp_angle(model.rotation.y, target_yaw, 1.0 - exp(-delta * 12.0))
	model.animate(delta, flat.length(), not is_on_floor())


func heading() -> float:
	return model.rotation.y


func set_active(on: bool) -> void:
	active = on
	visible = on
	velocity = Vector3.ZERO
	_shape.disabled = not on
	process_mode = Node.PROCESS_MODE_PAUSABLE if on else Node.PROCESS_MODE_DISABLED

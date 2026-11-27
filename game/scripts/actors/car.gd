class_name Car
extends RigidBody3D
## Voiture "arcade" a suspension par rayons : 4 rayons verticaux font office de roues.
## Plus simple a regler et plus stable que VehicleBody3D, et facile a modifier.

const WHEEL_POS := [
	Vector3(-0.80, -0.05, -1.32),  # avant gauche
	Vector3(0.80, -0.05, -1.32),   # avant droite
	Vector3(-0.80, -0.05, 1.30),   # arriere gauche
	Vector3(0.80, -0.05, 1.30),    # arriere droite
]
const COLORS := [Color(0.75, 0.1, 0.1), Color(0.1, 0.25, 0.6), Color(0.9, 0.9, 0.88),
	Color(0.1, 0.1, 0.12), Color(0.55, 0.57, 0.6), Color(0.9, 0.65, 0.1), Color(0.2, 0.45, 0.25)]

@export var body_color := Color(0.75, 0.1, 0.1)
@export var engine_force := 7200.0       # N
@export var brake_force := 12000.0       # N
@export var max_speed := 45.0            # m/s (~160 km/h)
@export var max_reverse := 9.0           # m/s
@export var grip := 1.15                 # coefficient d'adherence
@export var max_steer_deg := 34.0

var driven := false
var steer := 0.0
var speed_kmh := 0.0

var _rest := 0.28          # longueur de suspension
var _radius := 0.34        # rayon de roue
var _k := 36000.0          # raideur (N/m)
var _c := 3600.0           # amortissement (N.s/m)
var _last_comp := [0.0, 0.0, 0.0, 0.0]
var _wheel_nodes: Array[Node3D] = []
var _wheel_spin := 0.0
var _lights: Array[MeshInstance3D] = []
var _exclude: Array[RID] = []


func _ready() -> void:
	mass = 1250.0
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -0.35, 0.05)
	angular_damp = 0.8
	linear_damp = 0.02
	collision_layer = 2
	collision_mask = 1 | 2
	continuous_cd = true
	_exclude = [get_rid()]
	_build_visuals()


func _build_visuals() -> void:
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.78, 0.62, 4.2)
	col.shape = box
	col.position = Vector3(0, 0.02, 0)
	add_child(col)
	var cabin_col := CollisionShape3D.new()
	var cbox := BoxShape3D.new()
	cbox.size = Vector3(1.55, 0.5, 2.1)
	cabin_col.shape = cbox
	cabin_col.position = Vector3(0, 0.58, 0.25)
	add_child(cabin_col)

	var paint := StandardMaterial3D.new()
	paint.albedo_color = body_color
	paint.metallic = 0.4
	paint.roughness = 0.35
	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.12, 0.16, 0.2)
	glass.metallic = 0.6
	glass.roughness = 0.1
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.08, 0.08, 0.08)
	dark.roughness = 0.8

	_add_box(Vector3(1.8, 0.6, 4.25), Vector3(0, 0.02, 0), paint)
	_add_box(Vector3(1.56, 0.5, 2.1), Vector3(0, 0.57, 0.25), glass)
	_add_box(Vector3(1.6, 0.06, 2.0), Vector3(0, 0.84, 0.25), paint)
	_add_box(Vector3(1.82, 0.2, 0.15), Vector3(0, -0.12, -2.12), dark)
	_add_box(Vector3(1.82, 0.2, 0.15), Vector3(0, -0.12, 2.12), dark)
	var head := StandardMaterial3D.new()
	head.albedo_color = Color(1, 1, 0.9)
	head.emission_enabled = true
	head.emission = Color(1, 1, 0.85)
	head.emission_energy_multiplier = 0.5
	var tail := StandardMaterial3D.new()
	tail.albedo_color = Color(0.6, 0.05, 0.05)
	tail.emission_enabled = true
	tail.emission = Color(1, 0.05, 0.05)
	tail.emission_energy_multiplier = 0.3
	for sx in [-0.62, 0.62]:
		_add_box(Vector3(0.36, 0.14, 0.05), Vector3(sx, 0.12, -2.13), head)
		_lights.append(_add_box(Vector3(0.36, 0.12, 0.05), Vector3(sx, 0.14, 2.13), tail))

	var tire := CylinderMesh.new()
	tire.top_radius = _radius
	tire.bottom_radius = _radius
	tire.height = 0.24
	tire.radial_segments = 14
	var rim := StandardMaterial3D.new()
	rim.albedo_color = Color(0.1, 0.1, 0.1)
	rim.roughness = 0.9
	for p in WHEEL_POS:
		var pivot := Node3D.new()
		pivot.position = p
		add_child(pivot)
		var spin := Node3D.new()
		pivot.add_child(spin)
		var w := MeshInstance3D.new()
		w.mesh = tire
		w.material_override = rim
		w.rotation_degrees = Vector3(0, 0, 90)
		spin.add_child(w)
		var cap := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 0.2
		cm.bottom_radius = 0.2
		cm.height = 0.25
		cap.mesh = cm
		var capm := StandardMaterial3D.new()
		capm.albedo_color = Color(0.7, 0.7, 0.72)
		capm.metallic = 0.8
		cap.material_override = capm
		cap.rotation_degrees = Vector3(0, 0, 90)
		spin.add_child(cap)
		_wheel_nodes.append(pivot)


func _add_box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	return mi


func _physics_process(delta: float) -> void:
	var throttle := 0.0
	var brake := 0.0
	var steer_in := 0.0
	var handbrake := not driven
	if driven:
		throttle = Input.get_action_strength("move_forward")
		brake = Input.get_action_strength("move_back")
		steer_in = Input.get_axis("move_right", "move_left")
		handbrake = Input.is_action_pressed("jump")
		if Input.is_action_just_pressed("reset_car"):
			reset_upright()

	var fwd := -global_basis.z
	var up := global_basis.y
	var v_long := linear_velocity.dot(fwd)
	speed_kmh = absf(v_long) * 3.6
	var speed_factor := clampf(absf(v_long) / 30.0, 0.0, 1.0)
	var max_steer := deg_to_rad(lerpf(max_steer_deg, 9.0, speed_factor))
	steer = move_toward(steer, steer_in * max_steer, delta * 2.8)

	# moteur / frein demandes (total pour la voiture)
	var drive := 0.0
	var braking := false
	if throttle > 0.01:
		if v_long < -1.0:
			braking = true
		else:
			drive = engine_force * throttle * clampf(1.0 - v_long / max_speed, 0.0, 1.0)
	if brake > 0.01:
		if v_long > 1.0:
			braking = true
		elif throttle < 0.01:
			drive = -engine_force * 0.55 * brake * clampf(1.0 + v_long / max_reverse, 0.0, 1.0)

	var space := get_world_3d().direct_space_state
	var grounded := 0
	for i in 4:
		var anchor: Vector3 = global_transform * WHEEL_POS[i]
		var to := anchor - up * (_rest + _radius)
		var q := PhysicsRayQueryParameters3D.create(anchor, to, 1, _exclude)
		var hit := space.intersect_ray(q)
		var wheel: Node3D = _wheel_nodes[i]
		if hit.is_empty():
			_last_comp[i] = 0.0
			wheel.position.y = WHEEL_POS[i].y - _rest
			continue
		grounded += 1
		var hit_pos: Vector3 = hit["position"]
		var dist := anchor.distance_to(hit_pos)
		var comp := clampf(_rest + _radius - dist, 0.0, _rest)
		var comp_vel: float = (comp - _last_comp[i]) / delta
		_last_comp[i] = comp
		var fs := maxf(_k * comp + _c * comp_vel, 0.0)
		wheel.position.y = WHEEL_POS[i].y - (dist - _radius)

		# axes de la roue (les roues avant tournent)
		var wf := fwd
		if i < 2:
			wf = fwd.rotated(up, steer)
			wheel.rotation.y = steer
		var wr := wf.cross(up)
		var contact := hit_pos + up * _radius * 0.5
		var offset := contact - global_position
		var pv := linear_velocity + angular_velocity.cross(offset)
		var v_lat := pv.dot(wr)
		var v_f := pv.dot(wf)

		var lat_grip := grip
		if handbrake and i >= 2 and driven:
			lat_grip *= 0.45
		var f_lat := -v_lat * 9000.0
		var f_long := 0.0
		# transmission integrale 40 % avant / 60 % arriere
		f_long += drive * (0.2 if i < 2 else 0.3)
		if braking:
			f_long -= signf(v_f) * minf(brake_force * 0.25, absf(v_f) * mass * 0.25 / delta)
		if handbrake and (i >= 2 or not driven):
			f_long -= signf(v_f) * minf(4000.0, absf(v_f) * mass * 0.25 / delta)
		if absf(drive) < 1.0 and not braking:
			f_long -= v_f * 60.0  # frein moteur + roulement
			if absf(v_f) < 0.6:   # maintien a l'arret dans les pentes
				f_long -= v_f * mass * 0.25 / delta * 0.5
		var limit := lat_grip * fs * 1.25
		var f := Vector2(f_long, f_lat)
		if f.length() > limit:
			f = f.normalized() * limit
		apply_force(up * fs, hit_pos - global_position)
		apply_force(wf * f.x + wr * f.y, offset)

	# resistance de l'air
	apply_central_force(-linear_velocity * linear_velocity.length() * 0.75)
	# aide a rester stable en l'air
	if grounded == 0:
		angular_velocity = angular_velocity.lerp(Vector3.ZERO, delta * 0.5)

	_wheel_spin += v_long / _radius * delta
	for w in _wheel_nodes:
		(w.get_child(0) as Node3D).rotation.x = -_wheel_spin
	var tail_on := braking or (brake > 0.01 and v_long > 0.0)
	for l in _lights:
		(l.material_override as StandardMaterial3D).emission_energy_multiplier = 3.0 if tail_on else 0.3


func reset_upright() -> void:
	var yaw := global_rotation.y
	global_transform = Transform3D(Basis(Vector3.UP, yaw), global_position + Vector3.UP * 1.5)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


func place(pos: Vector3, yaw: float) -> void:
	global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO

class_name Car
extends RigidBody3D
## Vehicule conduit par le joueur (voiture, moto, utilitaire, bus), physique "arcade" :
## 4 rayons verticaux font office de roues (suspension). Les performances (masse, moteur,
## vitesse max, adherence) viennent de la fiche du modele dans quests/vehicules.json.
## Un vehicule gare (pas conduit) s'endort et ne coute presque rien tant qu'on ne le touche pas.

const COLORS := [Color(0.75, 0.1, 0.1), Color(0.1, 0.25, 0.6), Color(0.9, 0.9, 0.88),
	Color(0.1, 0.1, 0.12), Color(0.55, 0.57, 0.6), Color(0.9, 0.65, 0.1), Color(0.2, 0.45, 0.25)]

var def := {}
var body_color := Color(0.75, 0.1, 0.1)
var engine_force := 6200.0       # N
var brake_force := 12000.0       # N
var max_speed := 50.0            # m/s
var max_reverse := 9.0           # m/s
var grip := 1.1                  # coefficient d'adherence
var max_steer_deg := 34.0
var is_moto := false
var is_bus := false

var driven := false
var steer := 0.0
var _steer_cmd := 0.0
var speed_kmh := 0.0
var model: VehicleModel
var owner_id := -1               # habitant proprietaire (-1 : personne)
var stolen := false
var rider: Humanoid

var _wheel_pos: Array[Vector3] = []
var _rest := 0.28                # longueur de suspension
var _radius := 0.34              # rayon de roue
var _k := 36000.0                # raideur (N/m)
var _c := 3600.0                 # amortissement (N.s/m)
var _lat := 9000.0
var _ride := 0.55                # hauteur du centre au-dessus du sol a l'arret
var _last_comp := [0.0, 0.0, 0.0, 0.0]
var _exclude: Array[RID] = []


## A appeler avant add_child. d : fiche de vehicules.json ({} = citadine)
func setup(d: Dictionary, col: Color) -> void:
	def = d if not d.is_empty() else VehicleCatalog.get_def("citadine")
	body_color = col


func _ready() -> void:
	if def.is_empty():
		def = VehicleCatalog.get_def("citadine")
	is_moto = def.get("type") == "moto"
	is_bus = def.get("type") == "bus"
	var dims: Array = def.get("dims", [4.2, 1.8, 1.5])
	var L := float(dims[0])
	var W := float(dims[1])
	var H := float(dims[2])
	mass = float(def.get("masse", 1250.0))
	if is_moto:
		mass += 80.0   # le pilote
	engine_force = float(def.get("moteur", 6200.0))
	max_speed = float(def.get("vmax", 160.0)) / 3.6
	grip = float(def.get("adherence", 1.1))
	max_steer_deg = float(def.get("braquage", 34.0))
	brake_force = mass * 9.0
	_radius = float(def.get("roue", 0.33))
	_rest = 0.28 if not is_bus else 0.35
	var comp0 := 0.09
	_k = mass * 9.8 / 4.0 / comp0
	_c = 2.0 * sqrt(_k * mass / 4.0) * 0.32
	_lat = 9000.0 * mass / 1250.0
	_ride = _rest + _radius - comp0
	var wb := float(def.get("empattement", L * 0.6))
	var tr := float(def.get("voie", W * 0.85))
	if is_moto:
		tr = 0.44   # rayons ecartes pour la stabilite (une seule roue visible)
	_wheel_pos = [Vector3(-tr * 0.5, 0, -wb * 0.5), Vector3(tr * 0.5, 0, -wb * 0.5),
		Vector3(-tr * 0.5, 0, wb * 0.5), Vector3(tr * 0.5, 0, wb * 0.5)]
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = Vector3(0, -_ride * 0.45, 0.05)
	angular_damp = 0.8 if not is_moto else 3.0
	linear_damp = 0.02
	collision_layer = 2
	collision_mask = 1 | 2
	continuous_cd = true
	can_sleep = true
	_exclude = [get_rid()]
	# collisions : bas de caisse + habitacle
	var g := -_ride
	var clear := _radius * 0.9   # bas de caisse haut : on peut monter sur un trottoir
	var belt := H * 0.62
	_add_shape(Vector3(W * 0.95 if not is_moto else 0.5, belt - clear, L * 0.98), Vector3(0, g + (clear + belt) * 0.5, 0))
	if not is_moto:
		_add_shape(Vector3(W * 0.82, H - belt, L * 0.5), Vector3(0, g + (belt + H) * 0.5, L * 0.05))
	model = VehicleModel.new(def, body_color)
	model.position.y = -_ride
	add_child(model)


func _add_shape(size: Vector3, pos: Vector3) -> void:
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	col.shape = box
	col.position = pos
	add_child(col)


## Hauteur du centre du vehicule au-dessus du sol a l'arret (pour le poser au sol)
func ride_height() -> float:
	if _wheel_pos.is_empty():
		var d := def if not def.is_empty() else VehicleCatalog.get_def("citadine")
		var r := float(d.get("roue", 0.33))
		return (0.35 if d.get("type") == "bus" else 0.28) + r - 0.09
	return _ride


func _physics_process(delta: float) -> void:
	if not driven and sleeping:
		return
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
	var max_steer := deg_to_rad(lerpf(max_steer_deg, 9.0 if not is_bus else 14.0, speed_factor))
	# volant progressif (2e ordre) : on tourne le volant petit a petit, puis les roues suivent en
	# douceur -> trajectoire arrondie meme au clavier ; plus lent a haute vitesse, retour au centre
	# un peu plus rapide
	var want := steer_in * max_steer
	var rate := lerpf(2.6, 0.9, speed_factor)
	if absf(want) < absf(_steer_cmd) or signf(want) != signf(_steer_cmd):
		rate *= 1.8
	_steer_cmd = move_toward(_steer_cmd, want, delta * rate)
	steer = lerpf(steer, _steer_cmd, 1.0 - exp(-delta * 9.0))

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
	var ray_len := _rest + _radius
	for i in 4:
		var anchor: Vector3 = global_transform * _wheel_pos[i]
		var to := anchor - up * ray_len
		var q := PhysicsRayQueryParameters3D.create(anchor, to, 1, _exclude)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			_last_comp[i] = 0.0
			continue
		grounded += 1
		var hit_pos: Vector3 = hit["position"]
		var dist := anchor.distance_to(hit_pos)
		var comp := clampf(ray_len - dist, 0.0, _rest)
		var comp_vel: float = (comp - _last_comp[i]) / delta
		_last_comp[i] = comp
		var fs := maxf(_k * comp + _c * comp_vel, 0.0)

		var wf := fwd
		if i < 2:
			wf = fwd.rotated(up, steer)
		var wr := wf.cross(up)
		var contact := hit_pos + up * _radius * 0.5
		var offset := contact - global_position
		var pv := linear_velocity + angular_velocity.cross(offset)
		var v_lat := pv.dot(wr)
		var v_f := pv.dot(wf)

		var lat_grip := grip
		if handbrake and i >= 2 and driven:
			lat_grip *= 0.45
		var f_lat := -v_lat * _lat
		var f_long := 0.0
		f_long += drive * (0.2 if i < 2 else 0.3)
		var m4 := mass * 0.25
		if braking:
			f_long -= signf(v_f) * minf(brake_force * 0.25, absf(v_f) * m4 / delta)
		if handbrake and (i >= 2 or not driven):
			f_long -= signf(v_f) * minf(mass * 3.2, absf(v_f) * m4 / delta)
		if absf(drive) < 1.0 and not braking:
			f_long -= v_f * mass * 0.05
			if absf(v_f) < 0.6:
				f_long -= v_f * m4 / delta * 0.5
		var limit := lat_grip * fs * 1.25
		var f := Vector2(f_long, f_lat)
		if f.length() > limit:
			f = f.normalized() * limit
		apply_force(up * fs, hit_pos - global_position)
		apply_force(wf * f.x + wr * f.y, offset)

	var drag := 0.75
	if is_bus:
		drag = 3.0
	elif is_moto:
		drag = 0.28
	apply_central_force(-linear_velocity * linear_velocity.length() * drag)
	if grounded == 0:
		angular_velocity = angular_velocity.lerp(Vector3.ZERO, delta * 0.5)
	if is_moto:
		# un deux-roues se tient droit tout seul (aide a la stabilite)
		var err := up.cross(Vector3.UP)
		apply_torque(err * mass * 60.0 - angular_velocity.project(fwd) * mass * 6.0)

	var tail_on := braking or (brake > 0.01 and v_long > 0.0)
	var lean := 0.0
	if is_moto:
		lean = -steer * clampf(absf(v_long) / 12.0, 0.0, 1.0) * 1.1
	if model:
		model.update_visual(delta, steer, v_long, tail_on, lean)


func reset_upright() -> void:
	var yaw := global_rotation.y
	global_transform = Transform3D(Basis(Vector3.UP, yaw), global_position + Vector3.UP * 1.5)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


func place(pos: Vector3, yaw: float) -> void:
	global_transform = Transform3D(Basis(Vector3.UP, yaw), pos)
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO


## Pilote visible sur les deux-roues
func set_rider(look: Dictionary) -> void:
	if rider:
		rider.queue_free()
		rider = null
	if look.is_empty() or not is_moto:
		return
	rider = Humanoid.new(look)
	rider.pose = "moto"
	rider.position = Vector3(0, -_ride + _radius + 0.05, 0.15)
	model.lean_node.add_child(rider)


func display_name() -> String:
	return String(def.get("nom", "Vehicule"))

class_name Humanoid
extends Node3D
## Personnage 3D simple et varie (joueur, PNJ, habitants) construit a partir d'une "apparence" :
##   sex "h"/"f", age, height (m), build (corpulence 0.85..1.3), skin, hair (couleurs),
##   hair_style : court, long, chignon, queue, chauve, boucle, rase
##   top : tshirt, chemise, pull, sweat, veste, blouse (blouse blanche), robe ; top_col
##   bottom : pantalon, jean, short, jupe ; bottom_col ; shoes
##   hat : "", casquette, kepi, bonnet, chapeau, toque ; hat_col
##   glasses, beard (bool) ; apron (couleur du tablier) ; vest (gilet fluo) ; sash (echarpe tricolore)
## Les couleurs peuvent etre des Color ou des textes "#rrggbb" (pnj.json).
## Animations : marche, gestes (parler, se disputer, saluer), chute, poses assis / moto.

var look := {}
var pose := "stand"          # stand, moto, assis
var gesture := ""            # "", parler, dispute, salut, peur
var fallen := false

var _body: Node3D
var _torso: Node3D
var _legs: Array[Node3D] = []
var _knees: Array[Node3D] = []
var _arms: Array[Node3D] = []
var _head: Node3D
var _phase := 0.0
var _g_phase := 0.0
var _fall := 0.0
var _scale := 1.0
var _punch_t := 0.0          # coup de poing en cours (s restantes)
var _punch_side := 0
var _hit_t := 0.0            # recoit un coup (s restantes)
var _torso_x := 0.0
const PUNCH_TIME := 0.38
const HIT_TIME := 0.45

static var _mats := {}
static var _meshes := {}


func _init(l := {}) -> void:
	look = l


static func _col(v: Variant, def: Color) -> Color:
	if v is Color:
		return v
	if v is String and v != "":
		return Color(v)
	return def


static func _mat(c: Color) -> StandardMaterial3D:
	var key := c.to_html()
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.88
	_mats[key] = m
	return m


static func _box_mesh(s: Vector3) -> BoxMesh:
	var key := "b%.3f,%.3f,%.3f" % [s.x, s.y, s.z]
	if not _meshes.has(key):
		var b := BoxMesh.new()
		b.size = s
		_meshes[key] = b
	return _meshes[key]


static func _sphere_mesh(r: float, h: float) -> SphereMesh:
	var key := "s%.3f,%.3f" % [r, h]
	if not _meshes.has(key):
		var m := SphereMesh.new()
		m.radius = r
		m.height = h
		m.radial_segments = 12
		m.rings = 6
		_meshes[key] = m
	return _meshes[key]


static func _cyl_mesh(rt: float, rb: float, h: float) -> CylinderMesh:
	var key := "c%.3f,%.3f,%.3f" % [rt, rb, h]
	if not _meshes.has(key):
		var m := CylinderMesh.new()
		m.top_radius = rt
		m.bottom_radius = rb
		m.height = h
		m.radial_segments = 10
		m.rings = 1
		_meshes[key] = m
	return _meshes[key]


static func _caps_mesh(r: float, h: float) -> CapsuleMesh:
	var key := "k%.3f,%.3f" % [r, h]
	if not _meshes.has(key):
		var m := CapsuleMesh.new()
		m.radius = r
		m.height = h
		m.radial_segments = 12
		m.rings = 4
		_meshes[key] = m
	return _meshes[key]


func _ready() -> void:
	var female: bool = look.get("sex", "h") == "f"
	var age := int(look.get("age", 35))
	var b := float(look.get("build", 1.0))
	var skin := _col(look.get("skin"), Color(0.93, 0.76, 0.62))
	var hair := _col(look.get("hair"), Color(0.2, 0.13, 0.08))
	var top: String = look.get("top", "tshirt")
	var top_col := _col(look.get("top_col", look.get("shirt")), Color(0.15, 0.35, 0.65))
	var bottom: String = look.get("bottom", "pantalon")
	var bot_col := _col(look.get("bottom_col", look.get("pants")), Color(0.15, 0.17, 0.25))
	var shoes := _col(look.get("shoes"), Color(0.1, 0.1, 0.1))
	_scale = float(look.get("height", 1.75 if not female else 1.64)) / 1.8
	var m_skin := _mat(skin)
	var m_top := _mat(top_col)
	var m_bot := _mat(bot_col)
	var m_shoes := _mat(shoes)
	var m_hair := _mat(hair)

	_body = Node3D.new()
	_body.scale = Vector3(_scale * lerpf(1.0, b, 0.6), _scale, _scale * lerpf(1.0, b, 0.8))
	add_child(_body)
	var sh := 0.28 if not female else 0.25     # demi-largeur des epaules
	# ---- jambes
	for side in [-1.0, 1.0]:
		var hip := Node3D.new()
		hip.position = Vector3(0.105 * side, 0.92, 0)
		_body.add_child(hip)
		var knee := Node3D.new()
		knee.position = Vector3(0, -0.44, 0)
		hip.add_child(knee)
		var upper_m := m_bot
		var lower_m := m_bot
		if bottom == "short":
			lower_m = m_skin
		elif bottom == "jupe" or top == "robe":
			upper_m = m_skin
			lower_m = m_skin
		_part(_box_mesh(Vector3(0.15, 0.46, 0.17)), Vector3(0, -0.22, 0), upper_m, hip)
		_part(_box_mesh(Vector3(0.13, 0.44, 0.15)), Vector3(0, -0.2, 0), lower_m, knee)
		_part(_box_mesh(Vector3(0.14, 0.08, 0.27)), Vector3(0, -0.43, -0.05), m_shoes, knee)
		_legs.append(hip)
		_knees.append(knee)
	if bottom == "jupe" or top == "robe":
		var skirt_m := m_top if top == "robe" else m_bot
		_part(_cyl_mesh(0.2, 0.27, 0.5), Vector3(0, 0.7, 0), skirt_m, _body)
	# ---- buste (pivot aux hanches, pour se pencher)
	_torso = Node3D.new()
	_torso.position = Vector3(0, 0.92, 0)
	if age >= 72:
		_torso.rotation.x = -0.14
		_torso_x = -0.14
	_body.add_child(_torso)
	var chest := _part(_caps_mesh(0.2 + (b - 1.0) * 0.05, 0.76), Vector3(0, 0.34, 0), m_top, _torso)
	chest.scale = Vector3((sh + 0.02) / 0.22, 1.0, 0.72)
	if female:
		_part(_box_mesh(Vector3(0.3, 0.12, 0.1)), Vector3(0, 0.44, -0.16), m_top, _torso)
	var depth := 0.34
	if b > 1.12:
		var belly := _part(_sphere_mesh(0.2, 0.34), Vector3(0, 0.2, -0.05), m_top, _torso)
		belly.scale = Vector3(1.1, 1.0, 0.7)
		depth = 0.4
	if top == "blouse":
		_part(_box_mesh(Vector3(sh * 2.0 + 0.02, 1.1, depth)), Vector3(0, 0.12, 0), _mat(Color(0.95, 0.95, 0.94)), _torso)
	elif top == "veste":
		_part(_box_mesh(Vector3(sh * 2.0, 0.66, depth)), Vector3(0, 0.33, 0), m_top, _torso)
		_part(_box_mesh(Vector3(0.12, 0.5, 0.02)), Vector3(0, 0.36, -depth * 0.5 - 0.005), _mat(_col(look.get("shirt2"), Color(0.92, 0.92, 0.9))), _torso)
	elif top == "chemise":
		_part(_box_mesh(Vector3(0.16, 0.06, 0.04)), Vector3(0, 0.66, -0.15), m_top, _torso)
	if look.has("apron"):
		_part(_box_mesh(Vector3(0.4, 0.72, 0.03)), Vector3(0, 0.08, -0.17 - (0.05 if b > 1.12 else 0.0)), _mat(_col(look["apron"], Color.WHITE)), _torso)
	if look.get("vest", false):
		var fluo := _mat(Color(0.85, 1.0, 0.1))
		_part(_box_mesh(Vector3(0.5, 0.5, 0.36)), Vector3(0, 0.36, 0), fluo, _torso)
		_part(_box_mesh(Vector3(0.52, 0.05, 0.38)), Vector3(0, 0.26, 0), _mat(Color(0.8, 0.8, 0.82)), _torso)
	if look.get("sash", false):
		# echarpe tricolore du maire
		var cols := [Color(0.0, 0.14, 0.58), Color(0.95, 0.95, 0.95), Color(0.85, 0.08, 0.15)]
		for i in 3:
			var s := _part(_box_mesh(Vector3(0.06, 0.75, 0.36)), Vector3(-0.08 + i * 0.06, 0.36, 0), _mat(cols[i]), _torso)
			s.rotation.z = 0.6
	# ---- bras
	for side in [-1.0, 1.0]:
		var shoulder := Node3D.new()
		shoulder.position = Vector3((sh + 0.03 + (b - 1.0) * 0.06) * side, 0.6, 0)
		_torso.add_child(shoulder)
		var sleeve := m_top
		if top == "tshirt" or top == "robe":
			_part(_box_mesh(Vector3(0.11, 0.24, 0.12)), Vector3(0, -0.12, 0), m_top, shoulder)
			_part(_box_mesh(Vector3(0.09, 0.4, 0.1)), Vector3(0, -0.42, 0), m_skin, shoulder)
		else:
			if top == "blouse":
				sleeve = _mat(Color(0.95, 0.95, 0.94))
			_part(_box_mesh(Vector3(0.11, 0.62, 0.12)), Vector3(0, -0.3, 0), sleeve, shoulder)
		_part(_sphere_mesh(0.06, 0.12), Vector3(0, -0.65, 0), m_skin, shoulder)
		_arms.append(shoulder)
	# ---- tete
	_head = Node3D.new()
	_head.position = Vector3(0, 0.83, 0)
	_torso.add_child(_head)
	_part(_box_mesh(Vector3(0.1, 0.1, 0.1)), Vector3(0, -0.06, 0), m_skin, _head)   # cou
	_part(_sphere_mesh(0.14, 0.3), Vector3(0, 0.08, 0), m_skin, _head)
	_part(_box_mesh(Vector3(0.04, 0.05, 0.04)), Vector3(0, 0.06, -0.14), m_skin, _head)   # nez
	var eye := _mat(Color(0.08, 0.06, 0.05))
	for sx in [-0.05, 0.05]:
		_part(_box_mesh(Vector3(0.025, 0.025, 0.01)), Vector3(sx, 0.11, -0.132), eye, _head)
	_part(_box_mesh(Vector3(0.05, 0.012, 0.01)), Vector3(0, 0.0, -0.135), _mat(Color(0.45, 0.2, 0.18)), _head)   # bouche
	_make_hair(look.get("hair_style", "court"), m_hair, female)
	if look.get("beard", false):
		_part(_box_mesh(Vector3(0.2, 0.1, 0.12)), Vector3(0, -0.01, -0.07), m_hair, _head)
	if look.get("glasses", false):
		var gm := _mat(Color(0.08, 0.08, 0.09))
		_part(_box_mesh(Vector3(0.21, 0.012, 0.012)), Vector3(0, 0.13, -0.142), gm, _head)
		for gx in [-0.05, 0.05]:
			_part(_box_mesh(Vector3(0.065, 0.01, 0.012)), Vector3(gx, 0.09, -0.142), gm, _head)
			_part(_box_mesh(Vector3(0.01, 0.045, 0.012)), Vector3(gx - 0.032, 0.11, -0.142), gm, _head)
			_part(_box_mesh(Vector3(0.01, 0.045, 0.012)), Vector3(gx + 0.032, 0.11, -0.142), gm, _head)
	_make_hat(look.get("hat", ""), _col(look.get("hat_col"), Color(0.15, 0.15, 0.2)))
	_apply_pose()
	# ombres seulement pour le buste (moins couteux)
	for c in find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		mi.visibility_range_end = 160.0
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for c in _torso.get_children():
		if c is MeshInstance3D:
			(c as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			break


func _make_hair(style: String, m: Material, female: bool) -> void:
	match style:
		"chauve":
			_part(_box_mesh(Vector3(0.3, 0.07, 0.18)), Vector3(0, 0.06, 0.05), m, _head)
		"rase":
			_part(_sphere_mesh(0.143, 0.16), Vector3(0, 0.15, 0.01), m, _head)
		"boucle":
			_part(_sphere_mesh(0.18, 0.26), Vector3(0, 0.17, 0.02), m, _head)
		"long":
			_part(_sphere_mesh(0.15, 0.2), Vector3(0, 0.16, 0.015), m, _head)
			_part(_box_mesh(Vector3(0.3, 0.34, 0.1)), Vector3(0, -0.02, 0.1), m, _head)
		"chignon":
			_part(_sphere_mesh(0.148, 0.19), Vector3(0, 0.16, 0.015), m, _head)
			_part(_sphere_mesh(0.07, 0.13), Vector3(0, 0.2, 0.14), m, _head)
		"queue":
			_part(_sphere_mesh(0.148, 0.19), Vector3(0, 0.16, 0.015), m, _head)
			_part(_box_mesh(Vector3(0.07, 0.25, 0.06)), Vector3(0, 0.0, 0.16), m, _head)
		_:
			_part(_sphere_mesh(0.147, 0.19 if not female else 0.21), Vector3(0, 0.16, 0.02), m, _head)
	# arriere de la tete (sauf crane rase ou chauve)
	if style != "chauve" and style != "rase":
		var back := _part(_sphere_mesh(0.145, 0.26), Vector3(0, 0.1, 0.035), m, _head)
		back.scale = Vector3(1.0, 1.0, 0.95)


func _make_hat(hat: String, c: Color) -> void:
	var m := _mat(c)
	match hat:
		"casquette":
			_part(_cyl_mesh(0.15, 0.155, 0.1), Vector3(0, 0.22, 0.0), m, _head)
			_part(_box_mesh(Vector3(0.2, 0.02, 0.14)), Vector3(0, 0.18, -0.17), m, _head)
		"kepi":
			_part(_cyl_mesh(0.15, 0.15, 0.13), Vector3(0, 0.24, 0.0), m, _head)
			_part(_box_mesh(Vector3(0.2, 0.02, 0.1)), Vector3(0, 0.18, -0.16), _mat(Color(0.05, 0.05, 0.05)), _head)
			_part(_box_mesh(Vector3(0.31, 0.03, 0.31)), Vector3(0, 0.3, 0.0), _mat(Color(0.75, 0.6, 0.2)), _head)
		"bonnet":
			_part(_sphere_mesh(0.155, 0.22), Vector3(0, 0.2, 0.01), m, _head)
		"chapeau":
			_part(_cyl_mesh(0.13, 0.14, 0.14), Vector3(0, 0.27, 0.0), m, _head)
			_part(_cyl_mesh(0.25, 0.25, 0.02), Vector3(0, 0.2, 0.0), m, _head)
		"toque":
			_part(_cyl_mesh(0.17, 0.14, 0.26), Vector3(0, 0.33, 0.0), _mat(Color(0.97, 0.97, 0.97)), _head)


func _part(mesh: Mesh, pos: Vector3, mat: Material, parent: Node3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi


func _apply_pose() -> void:
	if _legs.is_empty():
		return
	match pose:
		"moto", "assis":
			for i in 2:
				_legs[i].rotation.x = 1.35 if pose == "assis" else 1.1
				_legs[i].rotation.z = 0.0 if pose == "assis" else (-0.25 if i == 0 else 0.25)
				_knees[i].rotation.x = -1.35 if pose == "assis" else -1.5
			if pose == "moto":
				_torso.rotation.x = -0.45
				for a in _arms:
					a.rotation.x = 1.2
			_body.position.y = -0.45 * _scale if pose == "assis" else -0.6 * _scale


## Coup de poing : le bras part vers l'avant, le buste tourne avec (alterne gauche / droite)
func punch() -> void:
	_punch_t = PUNCH_TIME
	_punch_side = 1 - _punch_side


## Recoit un coup : la tete et le buste partent en arriere
func hit_react() -> void:
	_hit_t = HIT_TIME


## speed en m/s ; airborne = en l'air
func animate(delta: float, speed: float, airborne := false) -> void:
	if _legs.is_empty() or pose != "stand":
		return
	if fallen or _fall > 0.0:
		_fall = move_toward(_fall, 1.0 if fallen else 0.0, delta * (4.0 if fallen else 1.5))
		rotation.x = -_fall * PI * 0.48
		position.y = _fall * 0.15
		if fallen:
			return
	var old := int(look.get("age", 35)) >= 72
	_phase += speed * delta * (2.2 if not old else 2.6)
	var swing := sin(_phase) * clampf(speed / 4.0, 0.0, 1.0) * (0.7 if not old else 0.4)
	if airborne:
		swing = 0.35
	_legs[0].rotation.x = swing
	_legs[1].rotation.x = -swing
	_knees[0].rotation.x = -maxf(0.0, -sin(_phase)) * clampf(speed / 4.0, 0.0, 1.0) * 0.8
	_knees[1].rotation.x = -maxf(0.0, sin(_phase)) * clampf(speed / 4.0, 0.0, 1.0) * 0.8
	var a0 := -swing * 0.8
	var a1 := swing * 0.8
	var z0 := 0.0
	var z1 := 0.0
	if gesture != "" and speed < 0.5 and _punch_t <= 0.0:
		_g_phase += delta
		match gesture:
			"parler":
				a1 = 0.5 + 0.35 * absf(sin(_g_phase * 2.3))
				a0 = 0.15 * absf(sin(_g_phase * 1.7 + 1.0))
			"dispute":
				a0 = 0.9 + 0.6 * absf(sin(_g_phase * 5.0))
				a1 = 0.9 + 0.6 * absf(sin(_g_phase * 5.0 + 1.5))
				z0 = -0.3
				z1 = 0.3
			"salut":
				a1 = 2.6
				z1 = 0.3 + 0.35 * sin(_g_phase * 9.0)
			"peur":
				a0 = 2.4
				a1 = 2.4
	var twist := 0.0
	var lean := 0.0
	var arm_rate := 12.0
	if _punch_t > 0.0:
		_punch_t = maxf(_punch_t - delta, 0.0)
		# 0 -> 1 : armer (bras plie), frapper (bras tendu a l'horizontale), revenir
		var u := 1.0 - _punch_t / PUNCH_TIME
		var ext := sin(clampf((u - 0.15) / 0.55, 0.0, 1.0) * PI)
		var guard := 1.1
		var hit_a := guard + ext * 0.55
		if _punch_side == 0:
			a0 = hit_a
			a1 = guard
			twist = ext * 0.45
		else:
			a1 = hit_a
			a0 = guard
			twist = -ext * 0.45
		z0 = -0.15
		z1 = 0.15
		lean = ext * 0.12
		arm_rate = 30.0
	if _hit_t > 0.0:
		_hit_t = maxf(_hit_t - delta, 0.0)
		var h := sin(_hit_t / HIT_TIME * PI)
		lean = -h * 0.35
		twist += h * 0.25
		a0 = maxf(a0, 0.6 * h)
		a1 = maxf(a1, 0.6 * h)
	if _torso:
		_torso.rotation.y = lerpf(_torso.rotation.y, twist, 1.0 - exp(-delta * 25.0))
		_torso.rotation.x = lerpf(_torso.rotation.x, _torso_x + lean, 1.0 - exp(-delta * 20.0))
	_arms[0].rotation.x = lerpf(_arms[0].rotation.x, a0, 1.0 - exp(-delta * arm_rate))
	_arms[1].rotation.x = lerpf(_arms[1].rotation.x, a1, 1.0 - exp(-delta * arm_rate))
	_arms[0].rotation.z = lerpf(_arms[0].rotation.z, z0, 1.0 - exp(-delta * 10.0))
	_arms[1].rotation.z = lerpf(_arms[1].rotation.z, z1, 1.0 - exp(-delta * 10.0))

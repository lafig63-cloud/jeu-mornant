class_name VehicleModel
extends Node3D
## Modele 3D d'un vehicule, construit a partir de sa fiche (vehicules.json) :
## silhouette selon la "forme" (citadine, berline, SUV, fourgon, coupe, supercar, bus, motos...),
## roues, phares, feux stop, livree (gendarmerie, bus).
## Repere : sol a y = 0, avant vers -z (comme les voitures du jeu).

## silhouettes de profil : points (u, v), u = 0 a l'avant -> 1 a l'arriere, v = fraction de la hauteur
## "bas" = carrosserie (peinte), "cab" = habitacle (vitre), "caisse" = partie haute peinte (fourgon)
const SHAPES := {
	"citadine": {"bas": [[0, .2], [0, .5], [.05, .6], [.3, .64], [.97, .66], [1, .58], [1, .2]],
		"cab": [[.31, .64], [.5, .98], [.86, 1], [.97, .66]], "haut": 0.76},
	"compacte": {"bas": [[0, .2], [0, .48], [.06, .58], [.33, .63], [.97, .65], [1, .56], [1, .2]],
		"cab": [[.34, .63], [.53, .97], [.84, 1], [.96, .65]], "haut": 0.76},
	"berline": {"bas": [[0, .2], [0, .48], [.06, .57], [.3, .62], [.75, .64], [.98, .66], [1, .58], [1, .2]],
		"cab": [[.31, .62], [.47, .97], [.68, 1], [.85, .645]], "haut": 0.76},
	"break": {"bas": [[0, .2], [0, .48], [.06, .57], [.3, .62], [.98, .64], [1, .56], [1, .2]],
		"cab": [[.31, .62], [.48, .97], [.93, .99], [.985, .64]], "haut": 0.78},
	"suv": {"bas": [[0, .24], [0, .52], [.05, .6], [.27, .64], [.98, .66], [1, .58], [1, .24]],
		"cab": [[.28, .64], [.44, .98], [.93, 1], [.98, .66]], "haut": 0.8},
	"fourgon": {"bas": [[0, .17], [0, .42], [.06, .5], [.2, .53], [1, .53], [1, .17]],
		"cab": [[.2, .53], [.31, .93], [.36, .96], [.36, .53]],
		"caisse": [[.355, .53], [.355, .97], [.38, 1], [1, 1], [1, .53]], "haut": 0.86},
	"pickup": {"bas": [[0, .22], [0, .5], [.05, .58], [.25, .62], [1, .62], [1, .22]],
		"cab": [[.26, .62], [.38, .97], [.58, 1], [.6, .62]], "haut": 0.8, "benne": true},
	"coupe": {"bas": [[0, .2], [0, .46], [.05, .55], [.38, .62], [.98, .66], [1, .58], [1, .2]],
		"cab": [[.39, .62], [.58, .98], [.72, 1], [.95, .665]], "haut": 0.7},
	"supercar": {"bas": [[0, .2], [0, .38], [.06, .47], [.35, .58], [.95, .66], [1, .6], [1, .2]],
		"cab": [[.32, .58], [.5, .97], [.62, 1], [.9, .665]], "haut": 0.64},
	"monospace": {"bas": [[0, .2], [0, .5], [.07, .6], [.2, .64], [.98, .64], [1, .56], [1, .2]],
		"cab": [[.2, .64], [.36, .97], [.9, 1], [.985, .64]], "haut": 0.82},
	"microcar": {"bas": [[0, .22], [0, .5], [.05, .58], [.22, .6], [.97, .62], [1, .56], [1, .22]],
		"cab": [[.23, .6], [.36, .98], [.88, 1], [.96, .62]], "haut": 0.84},
	"4x4": {"bas": [[0, .3], [0, .56], [.03, .6], [.22, .62], [.99, .62], [1, .58], [1, .3]],
		"cab": [[.23, .62], [.3, .98], [.97, 1], [.99, .62]], "haut": 0.86, "roue_secours": true},
	"cabriolet": {"bas": [[0, .22], [0, .5], [.05, .62], [.36, .68], [.97, .7], [1, .62], [1, .22]],
		"cab": [[.37, .68], [.47, .98], [.5, .98], [.45, .68]], "haut": 0.75, "cabrio": true},
	"compacte_sport": {"bas": [[0, .18], [0, .45], [.06, .56], [.33, .62], [.97, .64], [1, .55], [1, .18]],
		"cab": [[.34, .62], [.54, .96], [.84, 1], [.96, .64]], "haut": 0.74, "aileron": true},
	"muscle": {"bas": [[0, .2], [0, .5], [.04, .6], [.42, .64], [.97, .66], [1, .58], [1, .2]],
		"cab": [[.43, .64], [.58, .97], [.76, 1], [.97, .665]], "haut": 0.72, "aileron": true},
	"camion": {"bas": [[0, .14], [0, .34], [.04, .4], [1, .4], [1, .14]],
		"cab": [[.02, .4], [.06, .78], [.2, .8], [.21, .4]],
		"caisse": [[.22, .38], [.22, 1], [1, 1], [1, .38]], "haut": 0.92},
	"bus": {"bas": [[0, .1], [0, .36], [1, .36], [1, .1]],
		"cab": [[0, .36], [.004, .86], [1, .86], [1, .36]],
		"caisse": [[0, .86], [.012, 1], [.99, 1], [1, .86]], "haut": 0.99},
}

static var _mats := {}

var wheels: Array[Node3D] = []      # pivots des roues (rotation y = braquage)
var wheel_radius := 0.33
var lean_node: Node3D               # partie qui s'incline (motos)
var tail_mat: StandardMaterial3D
var head_mat: StandardMaterial3D
var beacon_mats: Array[StandardMaterial3D] = []
var def := {}
var color := Color.WHITE
var _spin := 0.0
var _blink := 0.0
var beacons_on := false


static func mat(c: Color, metal := 0.0, rough := 0.8, emit := 0.0) -> StandardMaterial3D:
	var key := "%s|%.2f|%.2f|%.2f" % [c.to_html(), metal, rough, emit]
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.metallic = metal
	m.roughness = rough
	if emit > 0.0:
		m.emission_enabled = true
		m.emission = c
		m.emission_energy_multiplier = emit
	_mats[key] = m
	return m


func _init(d := {}, col := Color.WHITE) -> void:
	def = d
	color = col
	lean_node = Node3D.new()
	lean_node.name = "Carrosserie"
	add_child(lean_node)
	if d.get("type", "voiture") == "moto":
		_build_moto()
	else:
		_build_car()


# ------------------------------------------------------------------ voitures et bus
func _build_car() -> void:
	var dims: Array = def.get("dims", [4.2, 1.8, 1.5])
	var L := float(dims[0])
	var W := float(dims[1])
	var H := float(dims[2])
	var r := float(def.get("roue", 0.33))
	wheel_radius = r
	var shp: Dictionary = SHAPES.get(def.get("forme", "compacte"), SHAPES["compacte"])
	var livery: String = def.get("livree", "")
	var paint := mat(color, 0.45, 0.32)
	var glass := mat(Color(0.1, 0.13, 0.17), 0.6, 0.08)
	var dark := mat(Color(0.07, 0.07, 0.08), 0.0, 0.85)
	var chrome := mat(Color(0.72, 0.73, 0.75), 0.9, 0.25)
	var top: float = shp["haut"]
	_add_mesh(_prism(_profile(shp["bas"], L, H), W * 0.5, W * 0.49), paint)
	_add_mesh(_prism(_profile(shp["cab"], L, H), W * 0.47, W * 0.5 * top), glass)
	if shp.has("caisse"):
		_add_mesh(_prism(_profile(shp["caisse"], L, H), W * 0.495, W * 0.5 * top), paint if livery != "pompiers" else mat(Color(0.75, 0.05, 0.05), 0.3, 0.4))
	elif shp.get("cabrio", false):
		pass   # decapotable : pas de toit
	else:
		# toit peint par-dessus la vitre
		var cab: Array = shp["cab"]
		var roof_pts: Array = []
		for p in cab:
			if float(p[1]) > 0.93:
				roof_pts.append(p)
		if roof_pts.size() >= 2:
			var u0 := float(roof_pts[0][0]) + 0.01
			var u1 := float(roof_pts[-1][0]) - 0.01
			_box(Vector3(W * top * 0.98, 0.05, (u1 - u0) * L), Vector3(0, H * 0.995, -L * 0.5 + (u0 + u1) * 0.5 * L), paint)
	if shp.get("aileron", false):
		_box(Vector3(W * 0.86, 0.04, 0.3), Vector3(0, float(shp["bas"][-2][1]) * H + 0.14, L * 0.5 - 0.2), dark)
		for sx in [-1.0, 1.0]:
			_box(Vector3(0.04, 0.12, 0.08), Vector3(sx * W * 0.36, float(shp["bas"][-2][1]) * H + 0.07, L * 0.5 - 0.2), dark)
	if shp.get("cabrio", false):
		# interieur visible : sieges et tableau de bord
		var seat := mat(Color(0.35, 0.18, 0.1), 0.0, 0.7)
		for sx in [-1.0, 1.0]:
			_box(Vector3(W * 0.3, 0.5, 0.12), Vector3(sx * W * 0.2, 0.7 * H + 0.2, -L * 0.5 + 0.62 * L), seat)
	if shp.get("roue_secours", false):
		var sp := CylinderMesh.new()
		sp.top_radius = r * 0.95
		sp.bottom_radius = r * 0.95
		sp.height = 0.22
		_mi(sp, dark, lean_node).transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0, H * 0.55, L * 0.5 + 0.12))
	if shp.get("benne", false):
		var z0 := -L * 0.5 + 0.61 * L
		var bl := 0.39 * L
		var yb := 0.62 * H
		for sx in [-1.0, 1.0]:
			_box(Vector3(0.06, 0.2, bl), Vector3(sx * (W * 0.5 - 0.03), yb + 0.1, z0 + bl * 0.5), paint)
		_box(Vector3(W, 0.2, 0.06), Vector3(0, yb + 0.1, L * 0.5 - 0.03), paint)
	# pare-chocs, calandre
	var bump_y := H * 0.26
	_box(Vector3(W * 1.01, 0.22, 0.12), Vector3(0, bump_y, -L * 0.5 + 0.03), dark)
	_box(Vector3(W * 1.01, 0.22, 0.12), Vector3(0, bump_y, L * 0.5 - 0.03), dark)
	_box(Vector3(W * 0.42, 0.12, 0.03), Vector3(0, H * 0.42, -L * 0.5 - 0.005), dark)
	# plaques
	var plate := mat(Color(0.95, 0.95, 0.95), 0.0, 0.5)
	_box(Vector3(0.52, 0.11, 0.02), Vector3(0, bump_y, -L * 0.5 - 0.035), plate)
	_box(Vector3(0.52, 0.11, 0.02), Vector3(0, bump_y + 0.18, L * 0.5 + 0.005), plate)
	# retroviseurs
	if livery != "bus":
		var my := float(shp["cab"][0][1]) * H + 0.08
		var mz := -L * 0.5 + float(shp["cab"][0][0]) * L + 0.25
		for sx in [-1.0, 1.0]:
			_box(Vector3(0.16, 0.1, 0.08), Vector3(sx * (W * 0.5 + 0.06), my, mz), paint)
	# phares et feux
	head_mat = StandardMaterial3D.new()
	head_mat.albedo_color = Color(1, 1, 0.92)
	head_mat.emission_enabled = true
	head_mat.emission = Color(1, 0.97, 0.85)
	head_mat.emission_energy_multiplier = 0.4
	tail_mat = StandardMaterial3D.new()
	tail_mat.albedo_color = Color(0.55, 0.04, 0.04)
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(1, 0.05, 0.04)
	tail_mat.emission_energy_multiplier = 0.3
	var ly := float(shp["bas"][1][1]) * H - 0.06
	for sx in [-1.0, 1.0]:
		_box(Vector3(W * 0.2, 0.12, 0.05), Vector3(sx * W * 0.33, ly, -L * 0.5 - 0.01), head_mat)
		_box(Vector3(W * 0.18, 0.12, 0.05), Vector3(sx * W * 0.36, ly + 0.05, L * 0.5 + 0.01), tail_mat)
	# roues
	var wb := float(def.get("empattement", L * 0.6))
	var tr := float(def.get("voie", W * 0.85))
	var tire := CylinderMesh.new()
	tire.top_radius = r
	tire.bottom_radius = r
	tire.height = 0.24 if livery != "bus" else 0.32
	tire.radial_segments = 14
	tire.rings = 1
	var rim := CylinderMesh.new()
	rim.top_radius = r * 0.6
	rim.bottom_radius = r * 0.6
	rim.height = tire.height + 0.02
	rim.radial_segments = 10
	rim.rings = 1
	var axles: Array = [-wb * 0.5, wb * 0.5]
	if livery == "bus":
		axles = [-L * 0.5 + 2.4, L * 0.5 - 3.0]
	for z in axles:
		for sx in [-1.0, 1.0]:
			var pivot := Node3D.new()
			pivot.position = Vector3(sx * minf(tr * 0.5 + 0.04, W * 0.5 - tire.height * 0.4), r, z)
			add_child(pivot)
			var spin := Node3D.new()
			pivot.add_child(spin)
			_mi(tire, dark, spin).rotation_degrees = Vector3(0, 0, 90)
			_mi(rim, chrome, spin).rotation_degrees = Vector3(0, 0, 90)
			# passage de roue sombre
			_box(Vector3(0.05, r * 0.9, r * 2.3), Vector3(sx * (W * 0.5 + 0.005), r * 1.35, z), dark)
			wheels.append(pivot)
	if livery == "taxi":
		_box(Vector3(0.6, 0.16, 0.22), Vector3(0, H + 0.1, -L * 0.5 + 0.55 * L), mat(Color(0.95, 0.95, 0.9), 0.0, 0.5, 0.6))
		var tl := Label3D.new()
		tl.text = "TAXI"
		tl.font_size = 40
		tl.pixel_size = 0.004
		tl.modulate = Color(0.1, 0.1, 0.1)
		tl.outline_size = 0
		tl.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		tl.position = Vector3(0, H + 0.1, -L * 0.5 + 0.55 * L)
		tl.visibility_range_end = 50.0
		lean_node.add_child(tl)
	if livery in ["gendarmerie", "ambulance", "pompiers"]:
		var white := mat(Color(0.95, 0.95, 0.95), 0.2, 0.4)
		var band_col := {"gendarmerie": Color(0.95, 0.95, 0.95), "ambulance": Color(0.95, 0.35, 0.05),
			"pompiers": Color(0.95, 0.95, 0.95)}[livery] as Color
		white = mat(band_col, 0.2, 0.4)
		for sx in [-1.0, 1.0]:
			_box(Vector3(0.02, 0.11 if livery == "gendarmerie" else 0.2, L * 0.72), Vector3(sx * (W * 0.5 + 0.01), H * 0.46, 0.05), white)
			var lbl := Label3D.new()
			lbl.text = {"gendarmerie": "GENDARMERIE", "ambulance": "AMBULANCE", "pompiers": "SAPEURS-POMPIERS"}[livery]
			lbl.font_size = 64
			lbl.pixel_size = 0.0045
			lbl.modulate = Color(0.96, 0.96, 0.96) if livery != "ambulance" else Color(0.1, 0.25, 0.7)
			lbl.outline_size = 0
			lbl.position = Vector3(sx * (W * 0.5 + 0.03), H * 0.36 if livery == "gendarmerie" else H * 0.62, 0.1)
			lbl.rotation.y = sx * PI * 0.5
			lbl.visibility_range_end = 45.0
			lean_node.add_child(lbl)
		_box(Vector3(W * 0.55, 0.08, 0.26), Vector3(0, H + 0.06, -L * 0.5 + 0.58 * L), dark)
		for sx in [-1.0, 1.0]:
			var bm := StandardMaterial3D.new()
			bm.albedo_color = Color(0.1, 0.25, 1.0)
			bm.emission_enabled = true
			bm.emission = Color(0.15, 0.35, 1.0)
			bm.emission_energy_multiplier = 0.2
			beacon_mats.append(bm)
			_box(Vector3(W * 0.22, 0.1, 0.22), Vector3(sx * W * 0.15, H + 0.12, -L * 0.5 + 0.58 * L), bm)
	elif livery == "bus":
		var band := mat(Color(0.05, 0.45, 0.62), 0.2, 0.5)
		for sx in [-1.0, 1.0]:
			_box(Vector3(0.02, 0.32, L * 0.98), Vector3(sx * (W * 0.5 + 0.01), H * 0.2, 0), band)
		_box(Vector3(W * 0.98, 0.32, 0.02), Vector3(0, H * 0.2, -L * 0.5 - 0.01), band)
		var sign := Label3D.new()
		sign.text = String(def.get("girouette", "LIGNE 1"))
		sign.font_size = 48
		sign.pixel_size = 0.005
		sign.modulate = Color(1.0, 0.75, 0.1)
		sign.outline_size = 0
		sign.position = Vector3(0, H * 0.92, -L * 0.5 - 0.03)
		sign.rotation.y = PI
		sign.visibility_range_end = 60.0
		lean_node.add_child(sign)


## (u, v) normalises -> (z, y) en metres
func _profile(pts: Array, L: float, H: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(Vector2(-L * 0.5 + float(p[0]) * L, float(p[1]) * H))
	return out


## Extrusion d'un profil (z, y) sur la largeur, plus etroit en haut (hw_bot -> hw_top).
func _prism(poly: PackedVector2Array, hw_bot: float, hw_top: float) -> ArrayMesh:
	var ymin := INF
	var ymax := -INF
	for p in poly:
		ymin = minf(ymin, p.y)
		ymax = maxf(ymax, p.y)
	var hw := func(y: float) -> float: return lerpf(hw_bot, hw_top, (y - ymin) / maxf(ymax - ymin, 0.01))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_smooth_group(-1)
	# orientation du profil : on le veut dans le sens horaire vu depuis +x
	var area := 0.0
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		area += a.x * b.y - b.x * a.y
	if area < 0.0:
		poly.reverse()
	var tris := Geometry2D.triangulate_polygon(poly)
	# Godot affiche la face dont les sommets tournent dans le sens horaire vu de face :
	# on verifie chaque triangle contre la normale voulue (sinon un flanc devient invisible)
	var emit := func(a: Vector3, b: Vector3, c: Vector3, n: Vector3) -> void:
		if (b - a).cross(c - a).dot(n) > 0.0:
			var tmp := b
			b = c
			c = tmp
		st.add_vertex(a)
		st.add_vertex(b)
		st.add_vertex(c)
	for side in [-1.0, 1.0]:
		for t in range(0, tris.size(), 3):
			var v: Array[Vector3] = []
			for k in [tris[t], tris[t + 1], tris[t + 2]]:
				var p := poly[k]
				v.append(Vector3(side * hw.call(p.y), p.y, p.x))
			emit.call(v[0], v[1], v[2], Vector3(side, 0, 0))
	for i in poly.size():
		var a := poly[i]
		var b := poly[(i + 1) % poly.size()]
		var la := Vector3(-hw.call(a.y), a.y, a.x)
		var ra := Vector3(hw.call(a.y), a.y, a.x)
		var lb := Vector3(-hw.call(b.y), b.y, b.x)
		var rb := Vector3(hw.call(b.y), b.y, b.x)
		var d := b - a
		var n := Vector3(0, -d.x, d.y)   # profil dans le sens trigo : normale exterieure
		emit.call(la, ra, rb, n)
		emit.call(la, rb, lb, n)
	st.generate_normals()
	return st.commit()


# ------------------------------------------------------------------ deux-roues
func _build_moto() -> void:
	var dims: Array = def.get("dims", [2.0, 0.8, 1.2])
	var L := float(dims[0])
	var r := float(def.get("roue", 0.3))
	wheel_radius = r
	var wb := float(def.get("empattement", 1.4))
	var forme: String = def.get("forme", "moto")
	var paint := mat(color, 0.45, 0.3)
	var dark := mat(Color(0.07, 0.07, 0.08), 0.0, 0.85)
	var metal := mat(Color(0.6, 0.6, 0.62), 0.9, 0.3)
	var seat := mat(Color(0.1, 0.09, 0.09), 0.0, 0.7)
	var tire := CylinderMesh.new()
	tire.top_radius = r
	tire.bottom_radius = r
	tire.height = 0.12 if forme != "moto_sport" else 0.17
	tire.radial_segments = 16
	tire.rings = 1
	var rimm := CylinderMesh.new()
	rimm.top_radius = r * 0.65
	rimm.bottom_radius = r * 0.65
	rimm.height = tire.height + 0.02
	rimm.radial_segments = 10
	rimm.rings = 1
	for z in [-wb * 0.5, wb * 0.5]:
		var pivot := Node3D.new()
		pivot.position = Vector3(0, r, z)
		lean_node.add_child(pivot)
		var spin := Node3D.new()
		pivot.add_child(spin)
		_mi(tire, dark, spin).rotation_degrees = Vector3(0, 0, 90)
		_mi(rimm, metal, spin).rotation_degrees = Vector3(0, 0, 90)
		wheels.append(pivot)
	var fz := -wb * 0.5
	if forme == "scooter":
		_box(Vector3(0.36, 0.08, wb * 0.55), Vector3(0, r + 0.05, 0.0), dark)                       # plancher
		_box(Vector3(0.42, 0.62, 0.12), Vector3(0, r + 0.38, fz + 0.28), paint, -0.25)            # tablier
		_box(Vector3(0.42, 0.4, 0.75), Vector3(0, r + 0.32, wb * 0.5 - 0.15), paint)              # coque arriere
		_box(Vector3(0.32, 0.1, 0.62), Vector3(0, r + 0.57, wb * 0.5 - 0.2), seat)                # selle
		_box(Vector3(0.06, 0.6, 0.06), Vector3(0, r + 0.45, fz + 0.12), metal, -0.35)             # fourche
		_box(Vector3(0.62, 0.05, 0.05), Vector3(0, r + 0.82, fz + 0.24), dark)                    # guidon
		_box(Vector3(0.28, 0.16, 0.1), Vector3(0, r + 0.82, fz + 0.2), paint)
	else:
		var sport := forme == "moto_sport"
		_box(Vector3(0.3, 0.32, 0.52), Vector3(0, r + 0.12, -0.05), dark)                         # moteur
		_box(Vector3(0.34, 0.24, 0.5), Vector3(0, r + 0.45, -0.18), paint)                        # reservoir
		_box(Vector3(0.26, 0.09, 0.55), Vector3(0, r + 0.47, 0.32), seat, 0.12)                   # selle
		_box(Vector3(0.22, 0.12, 0.42), Vector3(0, r + 0.5, wb * 0.5 - 0.05), paint, 0.25)        # coque arriere
		_box(Vector3(0.07, 0.72, 0.07), Vector3(0, r + 0.32, fz + 0.12), metal, -0.42)            # fourche
		_box(Vector3(0.7 if not sport else 0.55, 0.04, 0.04), Vector3(0, r + 0.72, fz + 0.3), dark)
		if sport:
			_box(Vector3(0.46, 0.42, 0.55), Vector3(0, r + 0.42, fz + 0.38), paint, -0.5)          # carenage
			_box(Vector3(0.3, 0.2, 0.05), Vector3(0, r + 0.7, fz + 0.3), mat(Color(0.2, 0.25, 0.3), 0.5, 0.1), -0.7)
		else:
			_box(Vector3(0.32, 0.12, 0.22), Vector3(0, r + 0.14, fz + 0.05), paint)               # garde-boue
		_box(Vector3(0.08, 0.08, 0.6), Vector3(0.14, r + 0.05, 0.35), metal)                      # pot
	head_mat = StandardMaterial3D.new()
	head_mat.albedo_color = Color(1, 1, 0.92)
	head_mat.emission_enabled = true
	head_mat.emission = Color(1, 0.97, 0.85)
	head_mat.emission_energy_multiplier = 0.4
	tail_mat = StandardMaterial3D.new()
	tail_mat.albedo_color = Color(0.55, 0.04, 0.04)
	tail_mat.emission_enabled = true
	tail_mat.emission = Color(1, 0.05, 0.04)
	tail_mat.emission_energy_multiplier = 0.3
	_box(Vector3(0.16, 0.12, 0.06), Vector3(0, r + 0.62, fz + 0.2 - 0.05), head_mat)
	_box(Vector3(0.14, 0.07, 0.04), Vector3(0, r + 0.55, L * 0.5 - 0.06), tail_mat)


# ------------------------------------------------------------------ outils
func _mi(mesh: Mesh, m: Material, parent: Node3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = m
	parent.add_child(mi)
	return mi


func _add_mesh(mesh: Mesh, m: Material) -> MeshInstance3D:
	return _mi(mesh, m, lean_node)


static var _box_cache := {}


func _box(size: Vector3, pos: Vector3, m: Material, pitch := 0.0) -> MeshInstance3D:
	var key := "%.3f,%.3f,%.3f" % [size.x, size.y, size.z]
	var bm: BoxMesh = _box_cache.get(key)
	if bm == null:
		bm = BoxMesh.new()
		bm.size = size
		_box_cache[key] = bm
	var mi := _mi(bm, m, lean_node)
	mi.position = pos
	mi.rotation.x = pitch
	return mi


## Animation des roues (braquage en radians, vitesse en m/s), inclinaison (motos), feux.
func update_visual(delta: float, steer: float, speed: float, braking: bool, lean := 0.0) -> void:
	_spin += speed / maxf(wheel_radius, 0.1) * delta
	for i in wheels.size():
		var w := wheels[i]
		if i < wheels.size() / 2:
			w.rotation.y = steer
		(w.get_child(0) as Node3D).rotation.x = -_spin
	lean_node.rotation.z = lerp_angle(lean_node.rotation.z, lean, 1.0 - exp(-delta * 6.0))
	if tail_mat:
		tail_mat.emission_energy_multiplier = 3.0 if braking else (1.2 if Life.is_night() else 0.3)
	if head_mat:
		head_mat.emission_energy_multiplier = 4.0 if Life.is_night() else 0.4
	if beacons_on and not beacon_mats.is_empty():
		_blink += delta
		var on := fmod(_blink, 0.5) < 0.25
		beacon_mats[0].emission_energy_multiplier = 4.0 if on else 0.1
		beacon_mats[1].emission_energy_multiplier = 0.1 if on else 4.0


func set_beacons(on: bool) -> void:
	beacons_on = on
	if not on:
		for m in beacon_mats:
			m.emission_energy_multiplier = 0.1
		_blink = 0.0

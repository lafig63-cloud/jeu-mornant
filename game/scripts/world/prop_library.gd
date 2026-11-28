class_name PropLibrary
extends RefCounted
## Modeles 3D simples du mobilier et de la vegetation (meme ordre que pipeline/mapgen/props.py).
## Pour remplacer un modele par un vrai fichier .glb, il suffit de changer la fonction correspondante.

enum { TREE, CONIFER, LAMP, POLE, STOP_SIGN, BENCH, SHRUB, VINE }
const COUNT := 8
## distance d'affichage (m) par type
const RANGE := [1100.0, 1100.0, 600.0, 700.0, 220.0, 180.0, 300.0, 280.0]
## collision : [rayon, hauteur] ou [] (pas de collision)
const COLLISION := [[0.3, 3.0], [0.28, 3.0], [0.12, 6.0], [0.16, 8.0], [0.06, 2.2], [], [], []]

static var _meshes: Array[Mesh] = []
## lanterne des lampadaires (allumee la nuit par le jeu)
static var lamp_light: StandardMaterial3D


static func meshes() -> Array[Mesh]:
	if _meshes.is_empty():
		_build()
	return _meshes


static func _mat(c: Color, rough := 0.9, vcol := false, metal := 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	m.vertex_color_use_as_albedo = vcol
	return m


static func _cyl(top: float, bottom: float, h: float, seg := 6) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = top
	c.bottom_radius = bottom
	c.height = h
	c.radial_segments = seg
	c.rings = 1
	return c


static func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


static func _sphere(r: float, h: float, seg := 8, rings := 4) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = h
	s.radial_segments = seg
	s.rings = rings
	return s


## parts : [[Mesh, Transform3D, Material], ...] ; une surface par materiau
static func _assemble(parts: Array) -> ArrayMesh:
	var by_mat := {}
	var order: Array = []
	for p in parts:
		if not by_mat.has(p[2]):
			by_mat[p[2]] = []
			order.append(p[2])
		by_mat[p[2]].append(p)
	var am := ArrayMesh.new()
	for m in order:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for p in by_mat[m]:
			st.append_from(p[0], 0, p[1])
		st.commit(am)
		am.surface_set_material(am.get_surface_count() - 1, m)
	return am


static func _t(pos: Vector3, rot := Vector3.ZERO, scale := Vector3.ONE) -> Transform3D:
	return Transform3D(Basis.from_euler(rot).scaled(scale), pos)


static func _build() -> void:
	var bark := _mat(Color(0.33, 0.25, 0.18), 1.0)
	var leaves := _mat(Color.WHITE, 1.0, true)
	var metal := _mat(Color(0.25, 0.26, 0.27), 0.5, false, 0.6)
	var wood := _mat(Color(0.36, 0.27, 0.18), 1.0)
	var light := _mat(Color(1.0, 0.96, 0.85), 0.3)
	light.emission_enabled = true
	light.emission = Color(1.0, 0.9, 0.7)
	light.emission_energy_multiplier = 0.4
	lamp_light = light
	var red := _mat(Color(0.75, 0.06, 0.06), 0.5)
	var white := _mat(Color(0.95, 0.95, 0.95), 0.5)
	var bench_wood := _mat(Color(0.45, 0.30, 0.18), 0.9)

	# 0 feuillu : tronc + 3 masses de feuillage
	_meshes.append(_assemble([
		[_cyl(0.18, 0.28, 3.2), _t(Vector3(0, 1.6, 0)), bark],
		[_sphere(2.5, 4.0), _t(Vector3(0, 5.0, 0)), leaves],
		[_sphere(1.8, 3.0), _t(Vector3(1.2, 4.3, 0.6)), leaves],
		[_sphere(1.7, 2.8), _t(Vector3(-1.0, 4.6, -0.8)), leaves],
	]))
	# 1 conifere
	_meshes.append(_assemble([
		[_cyl(0.15, 0.25, 2.6), _t(Vector3(0, 1.3, 0)), bark],
		[_cyl(0.0, 2.3, 5.0, 8), _t(Vector3(0, 4.6, 0)), leaves],
		[_cyl(0.0, 1.7, 4.2, 8), _t(Vector3(0, 7.2, 0)), leaves],
	]))
	# 2 lampadaire : mat + crosse vers +X + lanterne
	_meshes.append(_assemble([
		[_cyl(0.06, 0.1, 6.0), _t(Vector3(0, 3.0, 0)), metal],
		[_box(Vector3(1.3, 0.08, 0.08)), _t(Vector3(0.6, 5.95, 0)), metal],
		[_box(Vector3(0.5, 0.14, 0.28)), _t(Vector3(1.15, 5.85, 0)), metal],
		[_box(Vector3(0.42, 0.04, 0.22)), _t(Vector3(1.15, 5.77, 0)), light],
	]))
	# 3 poteau electrique en bois + traverse + isolateurs
	_meshes.append(_assemble([
		[_cyl(0.11, 0.15, 8.0), _t(Vector3(0, 4.0, 0)), wood],
		[_box(Vector3(1.6, 0.12, 0.12)), _t(Vector3(0, 7.5, 0)), wood],
		[_cyl(0.04, 0.05, 0.2), _t(Vector3(-0.7, 7.66, 0)), white],
		[_cyl(0.04, 0.05, 0.2), _t(Vector3(0.0, 7.66, 0)), white],
		[_cyl(0.04, 0.05, 0.2), _t(Vector3(0.7, 7.66, 0)), white],
	]))
	# 4 panneau stop (face vers +Z)
	_meshes.append(_assemble([
		[_cyl(0.035, 0.035, 2.2), _t(Vector3(0, 1.1, 0)), metal],
		[_cyl(0.42, 0.42, 0.03, 8), _t(Vector3(0, 2.15, 0.03), Vector3(PI / 2, 0, PI / 8)), red],
		[_box(Vector3(0.5, 0.12, 0.005)), _t(Vector3(0, 2.15, 0.05)), white],
	]))
	# 5 banc (le long de X)
	_meshes.append(_assemble([
		[_box(Vector3(1.8, 0.06, 0.45)), _t(Vector3(0, 0.45, 0)), bench_wood],
		[_box(Vector3(1.8, 0.4, 0.05)), _t(Vector3(0, 0.75, -0.22), Vector3(-0.15, 0, 0)), bench_wood],
		[_box(Vector3(0.06, 0.45, 0.45)), _t(Vector3(-0.8, 0.22, 0)), metal],
		[_box(Vector3(0.06, 0.45, 0.45)), _t(Vector3(0.8, 0.22, 0)), metal],
	]))
	# 6 arbuste
	_meshes.append(_assemble([
		[_sphere(0.8, 1.1, 7, 3), _t(Vector3(0, 0.5, 0)), leaves],
		[_sphere(0.55, 0.8, 6, 3), _t(Vector3(0.45, 0.45, 0.2)), leaves],
	]))
	# 7 pied de vigne (rang le long de X) + piquet
	var vine_green := _mat(Color(0.30, 0.42, 0.16), 1.0)
	_meshes.append(_assemble([
		[_cyl(0.03, 0.04, 1.3), _t(Vector3(0, 0.65, 0)), wood],
		[_sphere(0.5, 0.9, 6, 3), _t(Vector3(0, 1.0, 0), Vector3.ZERO, Vector3(1.4, 1.0, 0.6)), vine_green],
	]))


## Allume les lampadaires (0 = jour, 1 = nuit)
static func set_night(f: float) -> void:
	if lamp_light:
		lamp_light.emission_energy_multiplier = lerpf(0.4, 9.0, f)

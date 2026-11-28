class_name WorldStreamer
extends Node3D
## Charge le monde genere par le pipeline (data/world/) par tuiles de 500 m
## autour du joueur, et les decharge quand on s'eloigne.
##
## Pour menager l'ordinateur :
##  - les tuiles (.glb) ne sont PAS importees par Godot (dossier chunks/ avec .gdignore) :
##    elles sont lues pendant la partie, dans un fil d'execution separe (WorkerThreadPool) ;
##  - le fil principal ne fait que des petites taches, dans un budget de quelques
##    millisecondes par image (Settings : budget_ms), pour ne jamais bloquer le jeu ;
##  - les collisions ne sont creees que pres du joueur (Settings : collide) ;
##  - clotures, haies, arbres et mobilier disparaissent avec la distance.

signal initial_load_done

const DATA_DIR := "res://data/world/"
const COLLIDE_LAYERS := ["terrain", "roads", "buildings", "bridges", "sidewalks", "fences", "props_solid"]
const NO_SHADOW_LAYERS := ["roads", "water", "bridges", "sidewalks"]

var load_radius := 800.0
var unload_radius := 1050.0
var collide_radius := 450.0

var meta: Dictionary = {}
var chunk_size := 500.0
var focus := Vector3.ZERO
var ahead := Vector3.ZERO     # decalage vers l'avant (vitesse du joueur) : on charge d'abord ce qui est devant

var _chunks := {}        # Vector2i -> entree de world.json
var _loaded := {}        # Vector2i -> {node, faces, props, details, mmis, col_state...}
var _pending := {}       # Vector2i -> true pendant la lecture dans le fil separe
var _results: Array = []  # resultats prets (remplis par le fil separe)
var _mutex := Mutex.new()
var _jobs: Array[Callable] = []   # petites taches pour le fil principal
var _tasks: Array[int] = []
var _materials := {}
var _far_material: ShaderMaterial
var _timer := 0.0
var _initial_done := false
var _landcover: Texture2D
var _ortho: Texture2D        # photos aeriennes IGN (si la carte a ete generee avec)
var _shapes_cache := {}
var _mask_img: Image
var _mask_tex: ImageTexture
var _mask_origin := Vector2i.ZERO
var _mask_dirty := false

const DETAIL_LAYERS := ["fences", "props_solid"]
const DENSITY_TYPES := [PropLibrary.TREE, PropLibrary.CONIFER, PropLibrary.SHRUB, PropLibrary.VINE]
const PROP_BATCH := 200   # collisions d'objets creees par tache


func load_world() -> bool:
	if not FileAccess.file_exists(DATA_DIR + "world.json"):
		push_error("data/world/world.json introuvable : lancez d'abord le pipeline (voir README).")
		return false
	var txt := FileAccess.get_file_as_string(DATA_DIR + "world.json")
	var parsed: Variant = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("world.json illisible")
		return false
	meta = parsed
	chunk_size = float(meta["chunk_size"])
	for c in meta["chunks"]:
		_chunks[Vector2i(int(c["key"][0]), int(c["key"][1]))] = c
	_landcover = load(DATA_DIR + "landcover.png")
	var of: Variant = meta.get("ortho")
	if of is String and ResourceLoader.exists(DATA_DIR + String(of)):
		_ortho = load(DATA_DIR + String(of))
	_make_materials()
	PropLibrary.meshes()     # construit les modeles ici (fil principal) avant les fils separes
	apply_quality()
	Settings.changed.connect(apply_quality)
	if meta.has("far_terrain"):
		_start_task(_load_far_task.bind(data_path(String(meta["far_terrain"]))))
	_make_bounds()
	_make_mask()
	return true


## Masque des tuiles affichees, pour que le terrain lointain bouche les trous ailleurs
func _make_mask() -> void:
	var kmin := Vector2i(1 << 20, 1 << 20)
	var kmax := Vector2i(-(1 << 20), -(1 << 20))
	for k: Vector2i in _chunks:
		kmin = Vector2i(mini(kmin.x, k.x), mini(kmin.y, k.y))
		kmax = Vector2i(maxi(kmax.x, k.x), maxi(kmax.y, k.y))
	_mask_origin = kmin
	var size := kmax - kmin + Vector2i.ONE
	_mask_img = Image.create(maxi(size.x, 1), maxi(size.y, 1), false, Image.FORMAT_R8)
	_mask_tex = ImageTexture.create_from_image(_mask_img)
	_far_material.set_shader_parameter("chunk_mask", _mask_tex)
	_far_material.set_shader_parameter("mask_origin", Vector2(kmin))
	_far_material.set_shader_parameter("mask_size", Vector2(size))
	_far_material.set_shader_parameter("chunk_size", chunk_size)


func _set_mask(key: Vector2i, on: bool) -> void:
	if _mask_img == null:
		return
	var p := key - _mask_origin
	if p.x < 0 or p.y < 0 or p.x >= _mask_img.get_width() or p.y >= _mask_img.get_height():
		return
	_mask_img.set_pixel(p.x, p.y, Color(1, 0, 0) if on else Color(0, 0, 0))
	_mask_dirty = true


func get_minimap_texture() -> Texture2D:
	return load(DATA_DIR + "minimap.png")


# ------------------------------------------------------------------ materiaux
func _shader(path: String, params := {}) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(path)
	for k in params:
		m.set_shader_parameter(k, params[k])
	return m


func _make_materials() -> void:
	_materials["terrain"] = _shader("res://shaders/terrain.gdshader", {
		"landcover": _landcover, "classes": load(DATA_DIR + "classes.png")})
	if _ortho:
		_materials["terrain"].set_shader_parameter("ortho", _ortho)
		_materials["terrain"].set_shader_parameter("use_ortho", true)
	_materials["road"] = _shader("res://shaders/road.gdshader", {"surface": 0})
	_materials["paved"] = _shader("res://shaders/road.gdshader", {"surface": 1})
	_materials["track"] = _shader("res://shaders/road.gdshader", {"surface": 2})
	_materials["path"] = _shader("res://shaders/road.gdshader", {"surface": 3})
	_materials["wall"] = _shader("res://shaders/wall.gdshader")
	_materials["roof"] = _shader("res://shaders/roof.gdshader")
	_materials["water"] = _shader("res://shaders/water.gdshader")
	_materials["pool"] = _shader("res://shaders/water.gdshader", {
		"deep_color": Color(0.20, 0.55, 0.70), "shallow_color": Color(0.45, 0.80, 0.90)})
	_materials["parking"] = _shader("res://shaders/road.gdshader", {"surface": 4})
	_materials["rail"] = _shader("res://shaders/rail.gdshader")
	_materials["sidewalk"] = _shader("res://shaders/sidewalk.gdshader")
	_materials["hedge"] = _shader("res://shaders/hedge.gdshader")
	_materials["wall_low"] = _shader("res://shaders/wall_low.gdshader")
	_materials["fence"] = _shader("res://shaders/fence.gdshader")
	_materials["fence_high"] = _shader("res://shaders/fence.gdshader", {
		"wire_color": Color(0.55, 0.57, 0.58), "post_spacing": 3.0})
	_materials["chimney"] = _shader("res://shaders/chimney.gdshader")
	var concrete := StandardMaterial3D.new()
	concrete.albedo_color = Color(0.55, 0.55, 0.53)
	concrete.roughness = 0.9
	_materials["concrete"] = concrete
	var stone := StandardMaterial3D.new()
	stone.vertex_color_use_as_albedo = true
	stone.albedo_color = Color(1, 1, 1)
	stone.roughness = 0.92
	_materials["stone"] = stone
	var marking := StandardMaterial3D.new()
	marking.albedo_color = Color(0.92, 0.92, 0.88)
	marking.roughness = 0.6
	_materials["marking"] = marking
	_far_material = _shader("res://shaders/far_terrain.gdshader", {"landcover": _ortho if _ortho else _landcover})


func _apply_materials(mi: MeshInstance3D) -> void:
	var mesh := mi.mesh
	if mesh == null:
		return
	for i in mesh.get_surface_count():
		var m := mesh.surface_get_material(i)
		var mat_name := m.resource_name if m else ""
		var chosen: Material = _materials.get(mat_name)
		if chosen == null:
			for key in _materials:
				if mat_name.begins_with(key):
					chosen = _materials[key]
					break
		if chosen:
			mi.set_surface_override_material(i, chosen)


# ------------------------------------------------------------------ qualite
func apply_quality() -> void:
	var q: Dictionary = Settings.p()
	load_radius = q["load"]
	unload_radius = q["unload"]
	collide_radius = q["collide"]
	for key in _loaded:
		_apply_chunk_quality(_loaded[key])


func _apply_chunk_quality(c: Dictionary) -> void:
	var q: Dictionary = Settings.p()
	for mi: GeometryInstance3D in c["details"]:
		mi.visibility_range_end = q["detail"]
	for item in c["mmis"]:
		var mmi: MultiMeshInstance3D = item[0]
		var t: int = item[1]
		mmi.visibility_range_end = maxf(PropLibrary.RANGE[t] * float(q["prop_range"]), 90.0)
		var n := mmi.multimesh.instance_count
		mmi.multimesh.visible_instance_count = ceili(n * float(q["density"])) if DENSITY_TYPES.has(t) else -1
		if t == PropLibrary.TREE or t == PropLibrary.CONIFER:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if Settings.level >= 2 \
				else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


# ------------------------------------------------------------------ fil separe
## Chemin d'un fichier de tuile. Dans l'editeur : res://data/world/... ; dans un jeu exporte,
## le dossier chunks/ n'est pas inclus (il est ignore par Godot) : on le cherche alors dans
## data/world/ a cote de l'executable.
static func data_path(rel: String) -> String:
	var p := DATA_DIR + rel
	if FileAccess.file_exists(p):
		return p
	return OS.get_executable_path().get_base_dir().path_join("data/world").path_join(rel)


func _start_task(c: Callable) -> void:
	_tasks.append(WorkerThreadPool.add_task(c, false, "Chargement carte"))


func _push_result(r: Dictionary) -> void:
	_mutex.lock()
	_results.append(r)
	_mutex.unlock()


static func _parse_glb(path: String, collide: Array) -> Dictionary:
	## Lit un .glb : renvoie la scene (noeuds pas encore dans l'arbre) et, pour les couches
	## solides, la liste des triangles (calculee ici, hors du fil principal).
	var out := {"scene": null, "faces": [], "fnames": []}
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return out
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_buffer(bytes, path.get_base_dir(), state) != OK:
		return out
	if not collide.is_empty():
		var gmeshes := state.get_meshes()
		for gn: GLTFNode in state.get_nodes():
			if gn.mesh < 0:
				continue
			var lname := String(gn.resource_name).to_lower()
			var solid := false
			for layer in collide:
				if lname.begins_with(layer):
					solid = true
			if not solid:
				continue
			var im: ImporterMesh = gmeshes[gn.mesh].mesh
			var faces := PackedVector3Array()
			for si in im.get_surface_count():
				var arr := im.get_surface_arrays(si)
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
				var base := faces.size()
				if idx.is_empty():
					faces.append_array(verts)
				else:
					faces.resize(base + idx.size())
					for i in idx.size():
						faces[base + i] = verts[idx[i]]
			if not faces.is_empty():
				out["faces"].append(faces)
				out["fnames"].append(lname)
	var scene := doc.generate_scene(state)
	# selon la version de Godot, les maillages peuvent sortir en ImporterMeshInstance3D
	for imi in scene.find_children("*", "ImporterMeshInstance3D", true, false):
		var mi := MeshInstance3D.new()
		mi.name = imi.name
		mi.transform = imi.transform
		if imi.mesh:
			mi.mesh = imi.mesh.get_mesh()
		imi.replace_by(mi)
		imi.free()
	out["scene"] = scene
	return out


func _load_far_task(path: String) -> void:
	var r := _parse_glb(path, [])
	r["kind"] = "far"
	_push_result(r)


func _load_chunk_task(key: Vector2i, glb: String, props: String, orth := "") -> void:
	var r := {"kind": "chunk", "key": key, "scene": null, "faces": [], "fnames": [], "props": [], "ortho": null}
	if orth != "":
		# photo aerienne IGN a 50 cm de cette tuile (fichier hors import : lu directement)
		var img := Image.new()
		if img.load(data_path(orth)) == OK:
			img.generate_mipmaps()
			r["ortho"] = img
	if glb != "":
		var g := _parse_glb(data_path(glb), COLLIDE_LAYERS)
		r["scene"] = g["scene"]
		r["faces"] = g["faces"]
		r["fnames"] = g["fnames"]
	if props != "":
		r["props"] = _parse_props(data_path(props))
	_push_result(r)


static func _parse_props(path: String) -> Array:
	## [[type, MultiMesh, positions des collisions], ...]
	var out: Array = []
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 4:
		return out
	var ntypes := bytes.decode_s32(0)
	var counts: Array[int] = []
	for t in ntypes:
		counts.append(bytes.decode_s32(4 + 4 * t))
	var floats := bytes.slice(4 + 4 * ntypes).to_float32_array()
	var meshes := PropLibrary.meshes()
	var start := 0
	for t in ntypes:
		var n: int = counts[t]
		if n <= 0 or t >= meshes.size():
			start += n * 16
			continue
		var buf := floats.slice(start, start + n * 16)
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = meshes[t]
		mm.instance_count = n
		mm.buffer = buf
		var pos := PackedVector3Array()
		var col: Array = PropLibrary.COLLISION[t]
		if not col.is_empty():
			pos.resize(n)
			for k in n:
				var o := k * 16
				pos[k] = Vector3(buf[o + 3], buf[o + 7] + col[1] * 0.5, buf[o + 11])
		out.append([t, mm, pos])
		start += n * 16
	return out


# ------------------------------------------------------------------ horizon et limites
func _add_far_terrain(scene: Node) -> void:
	if scene == null:
		return
	add_child(scene)
	for mi in scene.find_children("*", "MeshInstance3D", true, false):
		mi.material_override = _far_material
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _make_bounds() -> void:
	var b: Array = meta["bounds"]
	var x0: float = b[0]
	var z0: float = b[1]
	var x1: float = b[2]
	var z1: float = b[3]
	var walls := [
		[Vector3((x0 + x1) / 2, 0, z0), Vector3(x1 - x0, 4000, 2)],
		[Vector3((x0 + x1) / 2, 0, z1), Vector3(x1 - x0, 4000, 2)],
		[Vector3(x0, 0, (z0 + z1) / 2), Vector3(2, 4000, z1 - z0)],
		[Vector3(x1, 0, (z0 + z1) / 2), Vector3(2, 4000, z1 - z0)],
	]
	for w in walls:
		var body := StaticBody3D.new()
		var cs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = w[1]
		cs.shape = box
		body.add_child(cs)
		body.position = w[0]
		add_child(body)


func is_inside(p: Vector3) -> bool:
	var b: Array = meta["bounds"]
	return p.x > b[0] and p.x < b[2] and p.z > b[1] and p.z < b[3]


# ------------------------------------------------------------------ streaming
func _process(delta: float) -> void:
	if meta.is_empty():
		return
	if _mask_dirty:
		_mask_dirty = false
		_mask_tex.update(_mask_img)
	_timer -= delta
	if _timer <= 0.0:
		_timer = 0.25
		_update_wanted()
		_update_collisions()
	_take_results()
	# petites taches dans un budget de temps par image : le jeu reste fluide
	var t0 := Time.get_ticks_usec()
	var budget := int(float(Settings.p()["budget_ms"]) * 1000.0)
	if not _initial_done:
		budget *= 4     # pendant l'ecran de chargement on peut aller plus vite
	while not _jobs.is_empty() and Time.get_ticks_usec() - t0 < budget:
		var job: Callable = _jobs.pop_front()
		job.call()
	if not _initial_done and _pending.is_empty() and _jobs.is_empty() and not _loaded.is_empty() \
			and _near_collisions_ready():
		_initial_done = true
		initial_load_done.emit()


func _exit_tree() -> void:
	for id in _tasks:
		WorkerThreadPool.wait_for_task_completion(id)
	_tasks.clear()


func _take_results() -> void:
	_mutex.lock()
	var res := _results
	_results = []
	_mutex.unlock()
	for r in res:
		if r["kind"] == "far":
			_add_far_terrain(r["scene"])
		else:
			_jobs.append(_build_chunk.bind(r))
	# on oublie les taches terminees
	var still: Array[int] = []
	for id in _tasks:
		if WorkerThreadPool.is_task_completed(id):
			WorkerThreadPool.wait_for_task_completion(id)
		else:
			still.append(id)
	_tasks = still


func _chunk_center(key: Vector2i) -> Vector3:
	return Vector3((key.x + 0.5) * chunk_size, focus.y, (key.y + 0.5) * chunk_size)


func _dist(key: Vector2i) -> float:
	var cc := _chunk_center(key)
	return Vector2(cc.x - focus.x, cc.z - focus.z).length()


## Distance "utile" : la plus petite entre la distance au joueur et la distance au point ou il
## sera dans quelques secondes. Ce qui est devant se charge (et devient solide) en premier.
func _dist_eff(key: Vector2i) -> float:
	var cc := _chunk_center(key)
	var d := Vector2(cc.x - focus.x, cc.z - focus.z).length()
	var f := focus + ahead
	return minf(d, Vector2(cc.x - f.x, cc.z - f.z).length())


func _update_wanted() -> void:
	var c := Vector2i(floori(focus.x / chunk_size), floori(focus.z / chunk_size))
	var r := ceili((load_radius + ahead.length()) / chunk_size) + 1
	var wanted: Array = []
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var key := c + Vector2i(dx, dz)
			if not _chunks.has(key) or _loaded.has(key) or _pending.has(key):
				continue
			var d := _dist_eff(key)
			if d < load_radius:
				wanted.append([d, key])
	# les plus proches d'abord, et au plus 2 lectures en meme temps (memoire et processeur)
	wanted.sort_custom(func(a, b): return a[0] < b[0])
	for w in wanted:
		if _pending.size() >= 2:
			break
		_request(w[1])
	for key in _loaded.keys():
		if _dist(key) > unload_radius:
			_loaded[key]["node"].queue_free()
			_loaded.erase(key)
			_set_mask(key, false)


func _request(key: Vector2i) -> void:
	var entry: Dictionary = _chunks[key]
	var glb: String = String(entry["glb"]) if entry.get("glb") != null else ""
	var props: String = String(entry["props"]) if entry.get("props") != null else ""
	var orth: String = String(entry["ortho"]) if entry.get("ortho") != null else ""
	_pending[key] = true
	_start_task(_load_chunk_task.bind(key, glb, props, orth))


func _build_chunk(r: Dictionary) -> void:
	var key: Vector2i = r["key"]
	_pending.erase(key)
	if _dist(key) > unload_radius or _loaded.has(key):
		if r["scene"]:
			r["scene"].queue_free()
		return
	var node := Node3D.new()
	node.name = "chunk_%d_%d" % [key.x, key.y]
	var c := {"node": node, "faces": r["faces"], "fnames": r.get("fnames", []), "props": [], "details": [], "mmis": [],
		"col_state": 0, "col_gen": 0, "col_nodes": []}
	var scene: Node = r["scene"]
	var hi_mat: ShaderMaterial = null
	if r.get("ortho") != null:
		hi_mat = (_materials["terrain"] as ShaderMaterial).duplicate()
		hi_mat.set_shader_parameter("ortho_hi", ImageTexture.create_from_image(r["ortho"]))
		hi_mat.set_shader_parameter("hi_rect", Vector3(key.x * chunk_size, key.y * chunk_size, chunk_size))
		hi_mat.set_shader_parameter("use_hi", true)
	if scene:
		node.add_child(scene)
		for mi: MeshInstance3D in scene.find_children("*", "MeshInstance3D", true, false):
			_apply_materials(mi)
			if hi_mat and String(mi.name).to_lower().begins_with("terrain"):
				for si in mi.mesh.get_surface_count():
					var sm := mi.get_surface_override_material(si)
					if sm == _materials["terrain"]:
						mi.set_surface_override_material(si, hi_mat)
			var lname := String(mi.name).to_lower()
			for layer in NO_SHADOW_LAYERS:
				if lname.begins_with(layer):
					mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for layer in DETAIL_LAYERS:
				if lname.begins_with(layer):
					mi.visibility_range_end_margin = 20.0
					mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
					c["details"].append(mi)
	for item in r["props"]:
		var t: int = item[0]
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = item[1]
		mmi.visibility_range_end_margin = 30.0
		mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		if t >= PropLibrary.STOP_SIGN:
			mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(mmi)
		c["mmis"].append([mmi, t])
		var pos: PackedVector3Array = item[2]
		if pos.size() > 0:
			c["props"].append([t, pos, item[1]])
	_apply_chunk_quality(c)
	add_child(node)
	_loaded[key] = c
	_set_mask(key, scene != null)


# ------------------------------------------------------------------ collisions (pres du joueur)
func _update_collisions() -> void:
	# les tuiles devant le joueur d'abord (en voiture rapide, le sol doit etre solide avant d'y arriver)
	var keys := _loaded.keys()
	keys.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _dist_eff(a) < _dist_eff(b))
	for key in keys:
		var c: Dictionary = _loaded[key]
		var d := _dist(key)
		if _dist_eff(key) < collide_radius and c["col_state"] == 0:
			_queue_collisions(c)
		elif d > collide_radius + 200.0 and c["col_state"] != 0:
			# trop loin : on libere les collisions (elles seront recreees au retour)
			c["col_gen"] += 1
			for n in c["col_nodes"]:
				if is_instance_valid(n):
					n.queue_free()
			c["col_nodes"] = []
			c["col_state"] = 0


func _near_collisions_ready() -> bool:
	for key in _loaded:
		if _dist(key) < collide_radius and _loaded[key]["col_state"] != 2:
			return false
	return true


func _queue_collisions(c: Dictionary) -> void:
	c["col_state"] = 1
	c["col_gen"] += 1
	var gen: int = c["col_gen"]
	for faces in c["faces"]:
		_jobs.append(_col_mesh_job.bind(c, gen, faces))
	var density: float = Settings.p()["density"]
	for item in c["props"]:
		var t: int = item[0]
		var pos: PackedVector3Array = item[1]
		var n := pos.size()
		if DENSITY_TYPES.has(t):
			n = ceili(n * density)    # pas de collision pour les arbres non affiches
		var k := 0
		while k < n:
			_jobs.append(_col_props_job.bind(c, gen, t, pos, k, mini(k + PROP_BATCH, n)))
			k += PROP_BATCH
	_jobs.append(_col_done_job.bind(c, gen))


func _col_done_job(c: Dictionary, gen: int) -> void:
	if c["col_gen"] == gen:
		c["col_state"] = 2


func _col_body(c: Dictionary) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	c["node"].add_child(body)
	c["col_nodes"].append(body)
	return body


func _col_mesh_job(c: Dictionary, gen: int, faces: PackedVector3Array) -> void:
	if c["col_gen"] != gen or not is_instance_valid(c["node"]):
		return
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	var cs := CollisionShape3D.new()
	cs.shape = shape
	_col_body(c).add_child(cs)


func _col_props_job(c: Dictionary, gen: int, t: int, pos: PackedVector3Array, a: int, b: int) -> void:
	if c["col_gen"] != gen or not is_instance_valid(c["node"]):
		return
	var col: Array = PropLibrary.COLLISION[t]
	var shape := _prop_shape(t, col[0], col[1])
	# un corps par paquet de 200 objets : ajouter des milliers de formes a un seul corps est tres lent
	var body := _col_body(c)
	var rid := body.get_rid()
	for k in range(a, b):
		PhysicsServer3D.body_add_shape(rid, shape.get_rid(), Transform3D(Basis(), pos[k]))


func _prop_shape(t: int, radius: float, height: float) -> Shape3D:
	if not _shapes_cache.has(t):
		var cyl := CylinderShape3D.new()
		cyl.radius = radius
		cyl.height = height
		_shapes_cache[t] = cyl
	return _shapes_cache[t]


## Altitude du sol (via un rayon physique). Renvoie NAN si rien n'est charge a cet endroit.
func ground_height(x: float, z: float) -> float:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 3000, z), Vector3(x, -500, z), 1)
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return NAN
	return hit["position"].y

class_name MinimapView
extends Control
## Carte facon GTA, dessinee en vectoriel : fond sombre, parcs et eau en couleurs sourdes,
## batiments en gris (contours reels de map_shapes.json), routes en blanc d'apres le graphe routier.
## - mini-carte : tourne avec la camera, quelques lieux utiles seulement (lettre + legende courte)
## - grande carte (Tab) : nord en haut, zoom a la molette / + -, deplacement a la souris ou aux
##   fleches, noms des rues et des lieux quand on est assez pres.

var full_map := false
var player_pos := Vector3.ZERO
var heading := 0.0          # angle de lacet du joueur (radians, 0 = nord)
var cam_yaw := 0.0          # angle de la camera : la mini-carte tourne avec elle
var zoom_m := 400.0         # largeur affichee en metres (mini-carte)
var credit := ""
var target := Vector3.INF   # objectif de quete (Vector3.INF = aucun)
var pois: Array = []        # lieux (Game.pois)
var graph: RoadGraph        # routes (dessinees en vectoriel)
var legend: Array = []      # [[lettre, nom, categorie], ...] des lieux affiches

# grande carte
var full_zoom_m := 800.0    # largeur affichee (m)
var full_center := Vector2.INF   # INF = suit le joueur
var _drag := false

const LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ"
const MAX_LETTERS := 4
## seuls ces lieux ont une lettre sur la mini-carte (ceux qui servent en jeu)
const USEFUL := ["boulangerie", "supermarche", "restaurant", "bar", "pharmacie", "sante", "gendarmerie",
	"garage", "station", "banque", "sport", "tabac", "mairie", "poste", "boucherie"]
## icone (pastille) de chaque categorie sur la grande carte
const ICON := {"boulangerie": ["B", Color(0.95, 0.75, 0.35)], "supermarche": ["€", Color(0.4, 0.8, 0.4)],
	"restaurant": ["R", Color(0.95, 0.55, 0.3)], "bar": ["C", Color(0.8, 0.5, 0.3)],
	"pharmacie": ["+", Color(0.3, 0.85, 0.4)], "sante": ["H", Color(0.9, 0.3, 0.3)],
	"gendarmerie": ["G", Color(0.35, 0.5, 0.95)], "pompiers": ["F", Color(0.9, 0.2, 0.2)],
	"garage": ["V", Color(0.7, 0.7, 0.75)], "station": ["E", Color(0.95, 0.85, 0.2)],
	"banque": ["$", Color(0.5, 0.8, 0.5)], "sport": ["S", Color(0.95, 0.4, 0.75)],
	"tabac": ["T", Color(0.85, 0.3, 0.3)], "mairie": ["M", Color(0.6, 0.65, 0.95)],
	"poste": ["P", Color(0.95, 0.85, 0.3)], "boucherie": ["b", Color(0.85, 0.4, 0.4)],
	"ecole": ["e", Color(0.7, 0.7, 0.5)], "eglise": ["†", Color(0.75, 0.75, 0.75)]}
const BG := Color(0.10, 0.105, 0.115, 0.94)
const C_GREEN := Color(0.15, 0.21, 0.15)
const C_FOREST := Color(0.12, 0.17, 0.12)
const C_WATER := Color(0.15, 0.23, 0.33)
const C_PLAZA := Color(0.2, 0.2, 0.21)
const C_BUILDING := Color(0.36, 0.36, 0.39)
const ROAD_MAIN := Color(0.97, 0.97, 0.97)
const ROAD_MINOR := Color(0.78, 0.78, 0.8)
const ROAD_PATH := Color(0.42, 0.42, 0.44)
const CELL := 250.0

var _tex: Texture2D
var _rect := [0.0, 0.0, 1.0, 1.0]   # x0, z0, largeur, profondeur (metres)
var _edge_box: Array = []            # par troncon : [centre Vector2, rayon]
var _edge_lines: Array = []          # par troncon : PackedVector2Array en coordonnees monde (x, z)

# contours vectoriels, partages entre la mini-carte et la grande carte
static var _cells := {}              # Vector2i -> ArrayMesh (parcs, eau, batiments)
static var _shapes_ok := false
static var _shapes_tried := false


func setup(tex: Texture2D, landcover_rect: Array) -> void:
	_rect = landcover_rect
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP if full_map else Control.MOUSE_FILTER_IGNORE
	_load_shapes()
	if tex and not _shapes_ok:
		# repli : fond en niveaux de gris d'apres minimap.png
		var img := tex.get_image()
		if img:
			if img.is_compressed():
				img.decompress()
			img = img.duplicate()
			img.adjust_bcs(0.55, 1.25, 0.0)
			_tex = ImageTexture.create_from_image(img)
		else:
			_tex = tex


static func _load_shapes() -> void:
	if _shapes_tried:
		return
	_shapes_tried = true
	var path := "res://data/world/map_shapes.json"
	if not FileAccess.file_exists(path):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (data is Dictionary):
		return
	var per_cell := {}   # Vector2i -> [PackedVector2Array verts, PackedColorArray cols]
	var add := func(flat: Array, col: Color, start: int) -> void:
		var poly := PackedVector2Array()
		var i := start
		while i + 1 < flat.size():
			poly.append(Vector2(float(flat[i]), float(flat[i + 1])))
			i += 2
		if poly.size() < 3:
			return
		var tri := Geometry2D.triangulate_polygon(poly)
		if tri.is_empty():
			return
		var c := Vector2.ZERO
		for p in poly:
			c += p
		c /= poly.size()
		var key := Vector2i(floori(c.x / CELL), floori(c.y / CELL))
		if not per_cell.has(key):
			per_cell[key] = [PackedVector2Array(), PackedColorArray()]
		var cell: Array = per_cell[key]
		var vv: PackedVector2Array = cell[0]
		var cc: PackedColorArray = cell[1]
		for t in tri:
			vv.append(poly[t])
			cc.append(col)
		cell[0] = vv
		cell[1] = cc
	for g in data.get("green", []):
		var kind := String(g[0])
		var col := C_FOREST if kind == "forest" else (C_PLAZA if kind == "plaza" else C_GREEN)
		add.call(g, col, 1)
	for w in data.get("water", []):
		add.call(w, C_WATER, 0)
	for b in data.get("buildings", []):
		add.call(b, C_BUILDING, 0)
	for key in per_cell:
		var cell: Array = per_cell[key]
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = cell[0]
		arr[Mesh.ARRAY_COLOR] = cell[1]
		var m := ArrayMesh.new()
		m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		_cells[key] = m
	_shapes_ok = not _cells.is_empty()


func set_graph(g: RoadGraph) -> void:
	graph = g
	_edge_box.clear()
	_edge_lines.clear()
	if g == null:
		return
	for e in g.edges:
		var pts: PackedVector3Array = e["pts"]
		var line := PackedVector2Array()
		line.resize(pts.size())
		for i in pts.size():
			line[i] = Vector2(pts[i].x, pts[i].z)
		var c := (line[0] + line[line.size() - 1]) * 0.5
		var r := 0.0
		for p in line:
			r = maxf(r, c.distance_to(p))
		_edge_box.append([c, r])
		_edge_lines.append(line)


func _world_to_tex(p: Vector2) -> Vector2:
	var ts := _tex.get_size()
	return Vector2((p.x - _rect[0]) / _rect[2] * ts.x, (p.y - _rect[1]) / _rect[3] * ts.y)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BG)
	if full_map:
		_draw_full()
	else:
		_draw_mini()
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.9), false, 3.0)
	draw_rect(Rect2(Vector2(2, 2), size - Vector2(4, 4)), Color(1, 1, 1, 0.35), false, 1.0)


## Dessine fond + routes avec la transformation monde -> ecran xf (rotation possible).
func _draw_world(xf: Transform2D, center: Vector2, view_r: float, k: float) -> void:
	draw_set_transform_matrix(xf)
	if _shapes_ok:
		var c0 := Vector2i(floori((center.x - view_r) / CELL) - 1, floori((center.y - view_r) / CELL) - 1)
		var c1 := Vector2i(floori((center.x + view_r) / CELL) + 1, floori((center.y + view_r) / CELL) + 1)
		for cx in range(c0.x, c1.x + 1):
			for cz in range(c0.y, c1.y + 1):
				var m: ArrayMesh = _cells.get(Vector2i(cx, cz))
				if m:
					draw_mesh(m, null)
	elif _tex:
		var ts := _tex.get_size()
		var tx := Transform2D(0.0, Vector2(_rect[2] / ts.x, _rect[3] / ts.y), 0.0, Vector2(_rect[0], _rect[1]))
		draw_set_transform_matrix(xf * tx)
		draw_texture(_tex, Vector2.ZERO, Color(1, 1, 1, 0.9))
		draw_set_transform_matrix(xf)
	_draw_roads(center, view_r, k)
	draw_set_transform_matrix(Transform2D.IDENTITY)


func _draw_roads(center: Vector2, view_r: float, k: float) -> void:
	if graph == null:
		return
	for pass_i in 3:   # chemins, puis rues, puis grands axes par-dessus
		for ei in graph.edges.size():
			var bx: Array = _edge_box[ei]
			if (bx[0] as Vector2).distance_to(center) > view_r + float(bx[1]):
				continue
			var e: Dictionary = graph.edges[ei]
			var rank: int = e["rank"]
			var layer := 2 if rank >= 5 else (1 if e["car"] else 0)
			if layer != pass_i:
				continue
			if layer == 0 and k < 0.35:
				continue    # chemins pietons caches quand on voit de loin
			var col := ROAD_MAIN if layer == 2 else (ROAD_MINOR if layer == 1 else ROAD_PATH)
			# largeur en metres (la transformation la met a l'echelle), au moins 1,6 px a l'ecran
			var w := maxf(float(e["w"]) * (1.0 if e["car"] else 0.6), 1.6 / k)
			if layer == 2:
				w = maxf(w, 2.6 / k)
			draw_polyline(_edge_lines[ei], col, w, false)


# ------------------------------------------------------------------ mini-carte (tourne avec la camera)
func _draw_mini() -> void:
	var c := size / 2.0
	var k := size.x / zoom_m                 # pixels par metre
	var rot := cam_yaw                       # ce que voit la camera est en haut
	var view_r := zoom_m * 0.75
	var pp := Vector2(player_pos.x, player_pos.z)
	var xf := Transform2D(rot, Vector2(k, k), 0.0, c) * Transform2D(0.0, -pp)
	_draw_world(xf, pp, view_r, k)
	# lieux utiles proches : une lettre, et une legende courte a cote de la carte
	legend.clear()
	var near: Array = []
	for p in pois:
		if not (String(p["category"]) in USEFUL):
			continue
		var wp: Vector3 = p["position"]
		var d := Vector2(wp.x - pp.x, wp.z - pp.y).length()
		if d < zoom_m * 0.5:
			near.append([d, p])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var font := get_theme_default_font()
	var used := {}
	var placed: Array[Vector2] = []
	for item in near:
		if legend.size() >= MAX_LETTERS:
			break
		var p: Dictionary = item[1]
		if used.has(p["category"]):
			continue       # une seule boulangerie, une seule pharmacie... : la plus proche
		var sp: Vector2 = xf * Vector2(p["position"].x, p["position"].z)
		if not Rect2(Vector2(10, 10), size - Vector2(20, 20)).has_point(sp):
			continue
		var crowded := sp.distance_to(c) < 14.0
		for q in placed:
			if sp.distance_to(q) < 20.0:
				crowded = true
				break
		if crowded:
			continue
		used[p["category"]] = true
		placed.append(sp)
		var letter := LETTERS[legend.size()]
		var ic: Array = ICON.get(String(p["category"]), ["?", Color.WHITE])
		draw_circle(sp, 8.5, Color(0.05, 0.05, 0.05))
		draw_arc(sp, 8.5, 0.0, TAU, 20, ic[1], 2.0)
		draw_string(font, sp + Vector2(-4.5, 5), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1))
		legend.append([letter, String(p["name"]), String(p.get("label", p["category"]))])
	# objectif de quete (jaune) colle au bord s'il est loin
	if target != Vector3.INF:
		var tp: Vector2 = xf * Vector2(target.x, target.z)
		var inside := Rect2(Vector2(10, 10), size - Vector2(20, 20))
		if not inside.has_point(tp):
			var d := tp - c
			var kk := minf((size.x / 2.0 - 12.0) / maxf(absf(d.x), 0.001), (size.y / 2.0 - 12.0) / maxf(absf(d.y), 0.001))
			tp = c + d * kk
		draw_circle(tp, 8.0, Color(1.0, 0.82, 0.1))
		draw_arc(tp, 8.0, 0.0, TAU, 20, Color.BLACK, 2.0)
	# le joueur : fleche blanche dans sa direction
	_draw_arrow(c, Vector2(0, -1).rotated(cam_yaw - heading), 9.0)
	# nord : petit "N" qui tourne autour du bord
	var north := Vector2(0, -1).rotated(rot)
	var npos := c + north * (minf(size.x, size.y) / 2.0 - 13.0)
	draw_circle(npos, 9.0, Color(0.05, 0.05, 0.05))
	draw_string(font, npos + Vector2(-5, 5), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1))
	if credit != "":
		draw_string(font, Vector2(6, size.y - 6), credit, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.6))


func _draw_arrow(at: Vector2, fwd: Vector2, sc: float) -> void:
	var right := Vector2(-fwd.y, fwd.x)
	var pts := PackedVector2Array([at + fwd * sc * 1.5, at - fwd * sc * 0.8 + right * sc,
		at - fwd * sc * 0.35, at - fwd * sc * 0.8 - right * sc])
	draw_colored_polygon(pts, Color(1, 1, 1))
	draw_polyline(pts + PackedVector2Array([pts[0]]), Color(0, 0, 0), 2.0, true)


# ------------------------------------------------------------------ grande carte (Tab), nord en haut
func _full_center() -> Vector2:
	return Vector2(player_pos.x, player_pos.z) if full_center == Vector2.INF else full_center


func _full_xf() -> Transform2D:
	var k := size.x / full_zoom_m
	return Transform2D(0.0, Vector2(k, k), 0.0, size / 2.0) * Transform2D(0.0, -_full_center())


func _draw_full() -> void:
	var k := size.x / full_zoom_m
	var center := _full_center()
	var xf := _full_xf()
	var view_r := full_zoom_m * 0.5 * maxf(1.0, size.y / size.x) * 1.42
	_draw_world(xf, center, view_r, k)
	var font := get_theme_default_font()
	var screen := Rect2(Vector2.ZERO, size)
	# noms des rues (de pres seulement), un seul par rue dans la zone
	if graph and full_zoom_m < 1300.0:
		var named := {}
		for ei in graph.edges.size():
			var e: Dictionary = graph.edges[ei]
			var nm := String(e["name"])
			if nm == "" or not e["car"] or float(e["len"]) < 60.0 or named.has(nm):
				continue
			var line: PackedVector2Array = _edge_lines[ei]
			var mid := line[line.size() / 2]
			var sp := xf * mid
			if not screen.grow(-40).has_point(sp):
				continue
			named[nm] = true
			var a := xf * line[maxi(line.size() / 2 - 1, 0)]
			var b := xf * line[mini(line.size() / 2 + 1, line.size() - 1)]
			var ang := (b - a).angle()
			if ang > PI / 2:
				ang -= PI
			elif ang < -PI / 2:
				ang += PI
			var fs := 12 if full_zoom_m > 700.0 else 14
			var wdt := font.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
			draw_set_transform(sp, ang, Vector2.ONE)
			draw_string_outline(font, Vector2(-wdt / 2, 4), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0, 0, 0, 0.85))
			draw_string(font, Vector2(-wdt / 2, 4), nm, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.9, 0.9, 0.9))
			draw_set_transform_matrix(Transform2D.IDENTITY)
	# lieux : pastille de couleur, nom quand on est pres
	var placed: Array[Vector2] = []
	for p in pois:
		var ic: Array = ICON.get(String(p["category"]), [])
		if ic.is_empty():
			continue
		var sp: Vector2 = xf * Vector2(p["position"].x, p["position"].z)
		if not screen.has_point(sp):
			continue
		var crowded := false
		for q in placed:
			if sp.distance_to(q) < 16.0:
				crowded = true
				break
		if crowded:
			continue
		placed.append(sp)
		draw_circle(sp, 7.5, Color(0.05, 0.05, 0.05))
		draw_arc(sp, 7.5, 0.0, TAU, 18, ic[1], 2.0)
		draw_string(font, sp + Vector2(-4, 4.5), String(ic[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, ic[1])
		if full_zoom_m < 650.0:
			draw_string_outline(font, sp + Vector2(10, 5), String(p["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 4, Color(0, 0, 0, 0.9))
			draw_string(font, sp + Vector2(10, 5), String(p["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1))
	if target != Vector3.INF:
		var tp: Vector2 = xf * Vector2(target.x, target.z)
		tp = tp.clamp(Vector2(12, 12), size - Vector2(12, 12))
		draw_circle(tp, 9.0, Color(1.0, 0.82, 0.1))
		draw_arc(tp, 9.0, 0.0, TAU, 20, Color.BLACK, 2.0)
	var marker: Vector2 = xf * Vector2(player_pos.x, player_pos.z)
	if screen.has_point(marker):
		_draw_arrow(marker, Vector2(-sin(heading), -cos(heading)), 11.0)
	# echelle
	var bar_m := 100.0 if full_zoom_m < 900.0 else (250.0 if full_zoom_m < 2500.0 else 1000.0)
	var bar_px := bar_m * k
	var by := size.y - 34.0
	draw_line(Vector2(16, by), Vector2(16 + bar_px, by), Color.WHITE, 3.0)
	draw_string(font, Vector2(16, by - 6), "%d m" % int(bar_m), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color.WHITE)
	draw_string(font, Vector2(size.x / 2 - 5, 22), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color.WHITE)
	draw_string(font, Vector2(size.x - 480, size.y - 12), "Molette / + - : zoom   Clic + glisser / fleches : deplacer   Espace : recentrer",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 1, 1, 0.75))
	draw_string(font, Vector2(10, size.y - 10), "Donnees (c) les contributeurs d'OpenStreetMap (ODbL), IGN",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1, 0.85))


func _zoom_by(f: float, at := Vector2.INF) -> void:
	var before := _full_center()
	if at != Vector2.INF:
		var w_at := _full_xf().affine_inverse() * at
		full_zoom_m = clampf(full_zoom_m * f, 150.0, 9000.0)
		var k := size.x / full_zoom_m
		full_center = w_at - (at - size / 2.0) / k
	else:
		full_zoom_m = clampf(full_zoom_m * f, 150.0, 9000.0)
		full_center = before if full_center != Vector2.INF else Vector2.INF
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if not full_map or not visible:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom_by(0.8, mb.position)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom_by(1.25, mb.position)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_drag = mb.pressed
		accept_event()
	elif event is InputEventMouseMotion and _drag:
		var k := size.x / full_zoom_m
		full_center = _full_center() - (event as InputEventMouseMotion).relative / k
		queue_redraw()
		accept_event()


func _process(delta: float) -> void:
	if not full_map or not visible:
		return
	var pan := Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT):
		pan.x -= 1
	if Input.is_key_pressed(KEY_RIGHT):
		pan.x += 1
	if Input.is_key_pressed(KEY_UP):
		pan.y -= 1
	if Input.is_key_pressed(KEY_DOWN):
		pan.y += 1
	if pan != Vector2.ZERO:
		full_center = _full_center() + pan * full_zoom_m * 0.6 * delta
		queue_redraw()
	if Input.is_key_pressed(KEY_KP_ADD) or Input.is_key_pressed(KEY_PLUS) or Input.is_key_pressed(KEY_EQUAL):
		_zoom_by(1.0 - delta * 1.5)
	if Input.is_key_pressed(KEY_KP_SUBTRACT) or Input.is_key_pressed(KEY_MINUS):
		_zoom_by(1.0 + delta * 1.5)
	if Input.is_key_pressed(KEY_SPACE):
		full_center = Vector2.INF
		queue_redraw()

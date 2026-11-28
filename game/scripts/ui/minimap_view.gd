class_name MinimapView
extends Control
## Mini-carte facon GTA : fond sombre en niveaux de gris (batiments, parcs, eau d'apres
## minimap.png), routes dessinees en blanc d'apres le graphe routier, carte qui tourne avec
## le joueur (la direction ou il regarde est toujours en haut).
## Les lieux proches portent une lettre (A, B, C...) ; la legende (lettre -> nom du lieu)
## est remplie dans `legend` et affichee a droite par le HUD.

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

const LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ"
const MAX_LETTERS := 7
const BG := Color(0.11, 0.11, 0.12, 0.92)
const ROAD_MAIN := Color(0.96, 0.96, 0.96)
const ROAD_MINOR := Color(0.72, 0.72, 0.74)
const ROAD_PATH := Color(0.45, 0.45, 0.47)

var _tex: Texture2D
var _rect := [0.0, 0.0, 1.0, 1.0]   # x0, z0, largeur, profondeur (metres)
var _edge_box: Array = []            # par troncon : [centre Vector2, rayon]


func setup(tex: Texture2D, landcover_rect: Array) -> void:
	_rect = landcover_rect
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if tex:
		# fond en niveaux de gris assombri (le style "plan" noir / blanc / gris)
		var img := tex.get_image()
		if img:
			if img.is_compressed():
				img.decompress()
			img = img.duplicate()
			img.adjust_bcs(0.55, 1.25, 0.0)
			_tex = ImageTexture.create_from_image(img)
		else:
			_tex = tex


func set_graph(g: RoadGraph) -> void:
	graph = g
	_edge_box.clear()
	if g == null:
		return
	for e in g.edges:
		var pts: PackedVector3Array = e["pts"]
		var a := Vector2(pts[0].x, pts[0].z)
		var b := Vector2(pts[pts.size() - 1].x, pts[pts.size() - 1].z)
		var c := (a + b) * 0.5
		var r := 0.0
		for p in pts:
			r = maxf(r, c.distance_to(Vector2(p.x, p.z)))
		_edge_box.append([c, r])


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


# ------------------------------------------------------------------ mini-carte (tourne avec le joueur)
func _draw_mini() -> void:
	var c := size / 2.0
	var k := size.x / zoom_m                 # pixels par metre
	var rot := cam_yaw                       # ce que voit la camera est en haut
	var view_r := zoom_m * 0.75
	var pp := Vector2(player_pos.x, player_pos.z)
	var to_screen := func(w: Vector2) -> Vector2:
		return c + (w - pp).rotated(rot) * k
	# fond
	if _tex:
		var ts := _tex.get_size()
		var px_per_m := ts.x / float(_rect[2])
		draw_set_transform(c, rot, Vector2(k / px_per_m, k / px_per_m))
		var center := _world_to_tex(pp)
		var half := view_r * px_per_m
		var src := Rect2(center - Vector2(half, half), Vector2(half, half) * 2.0)
		var clipped := src.intersection(Rect2(Vector2.ZERO, ts))
		if clipped.has_area():
			draw_texture_rect_region(_tex, Rect2(clipped.position - center, clipped.size), clipped,
				Color(1, 1, 1, 0.9))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	# routes
	_draw_roads(pp, view_r, to_screen, k)
	# lieux : lettres pour les plus proches
	legend.clear()
	var near: Array = []
	for p in pois:
		var wp: Vector3 = p["position"]
		var d := Vector2(wp.x - pp.x, wp.z - pp.y).length()
		if d < zoom_m * 0.62:
			near.append([d, p])
	near.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	var font := get_theme_default_font()
	var used := {}
	var placed: Array[Vector2] = []
	for item in near:
		if legend.size() >= MAX_LETTERS:
			break
		var p: Dictionary = item[1]
		if used.has(p["name"]):
			continue
		used[p["name"]] = true
		var sp: Vector2 = to_screen.call(Vector2(p["position"].x, p["position"].z))
		sp = sp.clamp(Vector2(10, 10), size - Vector2(10, 10))
		# pas deux lettres l'une sur l'autre ni sur la fleche du joueur
		var crowded := sp.distance_to(c) < 14.0
		for q in placed:
			if sp.distance_to(q) < 19.0:
				crowded = true
				break
		if crowded:
			continue
		placed.append(sp)
		var letter := LETTERS[legend.size()]
		draw_circle(sp, 8.5, Color(0.05, 0.05, 0.05))
		draw_arc(sp, 8.5, 0.0, TAU, 20, Color(1, 1, 1), 1.5)
		draw_string(font, sp + Vector2(-4.5, 5), letter, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(1, 1, 1))
		legend.append([letter, String(p["name"]), String(p.get("label", p["category"]))])
	# objectif de quete (jaune) colle au bord s'il est loin
	if target != Vector3.INF:
		var tp: Vector2 = to_screen.call(Vector2(target.x, target.z))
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


func _draw_roads(pp: Vector2, view_r: float, to_screen: Callable, k: float) -> void:
	if graph == null:
		return
	for pass_i in 2:   # d'abord les chemins et petites rues, puis les grands axes par-dessus
		for ei in graph.edges.size():
			var bx: Array = _edge_box[ei]
			if (bx[0] as Vector2).distance_to(pp) > view_r + float(bx[1]):
				continue
			var e: Dictionary = graph.edges[ei]
			var rank: int = e["rank"]
			var major := rank >= 5
			if (pass_i == 1) != major:
				continue
			var col := ROAD_MAIN if major else (ROAD_MINOR if e["car"] else ROAD_PATH)
			var w := clampf(float(e["w"]) * k * (1.0 if e["car"] else 0.6), 1.5, 9.0)
			var pts: PackedVector3Array = e["pts"]
			var line := PackedVector2Array()
			line.resize(pts.size())
			for i in pts.size():
				line[i] = to_screen.call(Vector2(pts[i].x, pts[i].z))
			draw_polyline(line, col, w, true)


func _draw_arrow(at: Vector2, fwd: Vector2, sc: float) -> void:
	var right := Vector2(-fwd.y, fwd.x)
	var pts := PackedVector2Array([at + fwd * sc * 1.5, at - fwd * sc * 0.8 + right * sc,
		at - fwd * sc * 0.35, at - fwd * sc * 0.8 - right * sc])
	draw_colored_polygon(pts, Color(1, 1, 1))
	draw_polyline(pts + PackedVector2Array([pts[0]]), Color(0, 0, 0), 2.0, true)


# ------------------------------------------------------------------ grande carte (Tab), nord en haut
func _draw_full() -> void:
	if _tex == null:
		return
	var ts := _tex.get_size()
	var s := minf(size.x / ts.x, size.y / ts.y)
	var off := (size - ts * s) / 2.0
	draw_texture_rect(_tex, Rect2(off, ts * s), false)
	var px_per_m := ts.x / float(_rect[2])
	var k := s * px_per_m
	var to_screen := func(w: Vector2) -> Vector2:
		return off + _world_to_tex(w) * s
	var center_w := Vector2(_rect[0] + _rect[2] * 0.5, _rect[1] + _rect[3] * 0.5)
	_draw_roads(center_w, maxf(_rect[2], _rect[3]), to_screen, k)
	var font := get_theme_default_font()
	# lieux : un point gris clair, et l'objectif en jaune
	for p in pois:
		var sp: Vector2 = to_screen.call(Vector2(p["position"].x, p["position"].z))
		draw_circle(sp, 2.5, Color(0.85, 0.85, 0.85))
	if target != Vector3.INF:
		var tp: Vector2 = to_screen.call(Vector2(target.x, target.z))
		draw_circle(tp, 8.0, Color(1.0, 0.82, 0.1))
		draw_arc(tp, 8.0, 0.0, TAU, 20, Color.BLACK, 2.0)
	var marker: Vector2 = to_screen.call(Vector2(player_pos.x, player_pos.z))
	_draw_arrow(marker, Vector2(-sin(heading), -cos(heading)), 11.0)
	draw_string(font, Vector2(size.x / 2 - 5, 22), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 18, Color.WHITE)
	draw_string(font, Vector2(10, size.y - 10), "Donnees (c) les contributeurs d'OpenStreetMap (ODbL)",
		HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.9))

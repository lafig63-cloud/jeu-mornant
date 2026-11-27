class_name MinimapView
extends Control
## Dessine la carte (minimap.png generee par le pipeline) autour du joueur, nord en haut.

var full_map := false
var player_pos := Vector3.ZERO
var heading := 0.0          # angle de lacet du joueur (radians, 0 = nord)
var zoom_m := 400.0         # largeur affichee en metres (mini-carte)
var credit := ""
var target := Vector3.INF   # objectif de quete (Vector3.INF = aucun)
var pois: Array = []        # lieux (Game.pois) dessines en petits points

const POI_COLORS := {
	"mairie": Color(0.3, 0.55, 1.0), "boulangerie": Color(1.0, 0.65, 0.2), "restaurant": Color(1.0, 0.45, 0.3),
	"bar": Color(1.0, 0.45, 0.3), "pharmacie": Color(0.3, 0.9, 0.4), "sante": Color(0.3, 0.9, 0.4),
	"ecole": Color(0.75, 0.5, 1.0), "eglise": Color(0.8, 0.8, 0.8), "supermarche": Color(1.0, 0.85, 0.3),
}

var _tex: Texture2D
var _rect := [0.0, 0.0, 1.0, 1.0]   # x0, z0, largeur, profondeur (metres)


func setup(tex: Texture2D, landcover_rect: Array) -> void:
	_tex = tex
	_rect = landcover_rect
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _world_to_tex(p: Vector2) -> Vector2:
	var ts := _tex.get_size()
	return Vector2((p.x - _rect[0]) / _rect[2] * ts.x, (p.y - _rect[1]) / _rect[3] * ts.y)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.1, 0.12, 0.1, 0.85))
	if _tex == null:
		return
	var ts := _tex.get_size()
	var px_per_m := ts.x / float(_rect[2])
	var marker: Vector2
	if full_map:
		# carte entiere, centree, proportions respectees
		var s := minf(size.x / ts.x, size.y / ts.y)
		var dst := Rect2((size - ts * s) / 2.0, ts * s)
		draw_texture_rect(_tex, dst, false)
		marker = dst.position + _world_to_tex(Vector2(player_pos.x, player_pos.z)) * s
	else:
		var src_size := Vector2(zoom_m, zoom_m * size.y / size.x) * px_per_m
		var center := _world_to_tex(Vector2(player_pos.x, player_pos.z))
		var src := Rect2(center - src_size / 2.0, src_size)
		# on decoupe ce qui sort de la texture pour ne pas l'etirer
		var clipped := src.intersection(Rect2(Vector2.ZERO, ts))
		if clipped.has_area():
			var k := size / src_size
			var dst := Rect2((clipped.position - src.position) * k, clipped.size * k)
			draw_texture_rect_region(_tex, dst, clipped)
		marker = size / 2.0
	# lieux et objectif
	var to_screen := func(w: Vector3) -> Vector2:
		if full_map:
			var s2 := minf(size.x / ts.x, size.y / ts.y)
			return (size - ts * s2) / 2.0 + _world_to_tex(Vector2(w.x, w.z)) * s2
		return size / 2.0 + Vector2(w.x - player_pos.x, w.z - player_pos.z) * (size.x / zoom_m)
	var show_pois := full_map or zoom_m < 600.0
	if show_pois:
		for p in pois:
			var sp: Vector2 = to_screen.call(p["position"])
			if Rect2(Vector2.ZERO, size).has_point(sp):
				draw_circle(sp, 3.0 if full_map else 3.5, POI_COLORS.get(p["category"], Color(0.85, 0.85, 0.9)))
	if target != Vector3.INF:
		var tp: Vector2 = to_screen.call(target)
		var inside := Rect2(Vector2(8, 8), size - Vector2(16, 16))
		if not inside.has_point(tp):
			# hors de la mini-carte : on colle le marqueur au bord, dans la bonne direction
			var c := size / 2.0
			var d := tp - c
			var k := minf((size.x / 2.0 - 10.0) / maxf(absf(d.x), 0.001), (size.y / 2.0 - 10.0) / maxf(absf(d.y), 0.001))
			tp = c + d * k
		draw_circle(tp, 8.0, Color(1.0, 0.82, 0.1))
		draw_arc(tp, 8.0, 0.0, TAU, 20, Color.BLACK, 2.0)
	# fleche du joueur
	var fwd := Vector2(-sin(heading), -cos(heading))
	var right := Vector2(-fwd.y, fwd.x)
	var sc := 11.0 if full_map else 9.0
	var pts := PackedVector2Array([marker + fwd * sc * 1.4, marker - fwd * sc * 0.8 + right * sc,
		marker - fwd * sc * 0.4, marker - fwd * sc * 0.8 - right * sc])
	draw_colored_polygon(pts, Color(1.0, 0.25, 0.2))
	draw_polyline(pts + PackedVector2Array([pts[0]]), Color.WHITE, 2.0)
	var font := get_theme_default_font()
	draw_string(font, Vector2(size.x / 2 - 5, 18), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color.WHITE)
	if credit != "":
		draw_string(font, Vector2(6, size.y - 6), credit, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1, 1, 1, 0.8))
	if full_map:
		draw_string(font, Vector2(10, size.y - 10), "Donnees (c) les contributeurs d'OpenStreetMap (ODbL)",
			HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 1, 1, 0.9))
	draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.6), false, 2.0)

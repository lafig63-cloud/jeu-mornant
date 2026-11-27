class_name StreetIndex
extends RefCounted
## Retrouve le nom de la rue la plus proche (index spatial en grille de 50 m).

const CELL := 50.0
var names: PackedStringArray = []
var _segs: Array = []
var _grid := {}


func load_file(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(data) != TYPE_DICTIONARY:
		return
	names = PackedStringArray(data["names"])
	_segs = data["segments"]
	for i in _segs.size():
		var s: Array = _segs[i]
		var x0 := floori(minf(s[0], s[2]) / CELL)
		var x1 := floori(maxf(s[0], s[2]) / CELL)
		var z0 := floori(minf(s[1], s[3]) / CELL)
		var z1 := floori(maxf(s[1], s[3]) / CELL)
		for cz in range(z0, z1 + 1):
			for cx in range(x0, x1 + 1):
				var k := Vector2i(cx, cz)
				if not _grid.has(k):
					_grid[k] = []
				_grid[k].append(i)


func nearest(p: Vector3, max_dist := 25.0) -> String:
	var c := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
	var best := max_dist
	var best_name := ""
	var q := Vector2(p.x, p.z)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var k := c + Vector2i(dx, dz)
			if not _grid.has(k):
				continue
			for i in _grid[k]:
				var s: Array = _segs[i]
				var a := Vector2(s[0], s[1])
				var b := Vector2(s[2], s[3])
				var d := q.distance_to(Geometry2D.get_closest_point_to_segment(q, a, b))
				if d < best:
					best = d
					best_name = names[int(s[4])]
	return best_name

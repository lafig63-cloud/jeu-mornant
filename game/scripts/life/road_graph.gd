class_name RoadGraph
extends RefCounted
## Graphe routier (data/world/roads.json, issu d'OpenStreetMap) :
##  - circulation : sens uniques, limitations de vitesse, rang des routes (priorites aux carrefours) ;
##  - chemins des pietons (trottoirs) calcules avec AStar3D.
## Les voitures roulent a droite : decalage lateral positif = cote droit dans le sens de marche.

const CELL := 60.0

var nodes := PackedVector3Array()
var edges: Array = []          # Dictionary par troncon (voir load_file)
var node_edges: Array = []     # noeud -> Array[int] des troncons qui le touchent
var node_rank := PackedInt32Array()
var car_edges: Array[int] = []
var ped := AStar3D.new()
var _pair := {}                # "a,b" -> troncon le plus court entre deux noeuds
var _grid := {}                # Vector2i -> Array[int] noeuds
var _car_grid := {}            # Vector2i -> Array[int] troncons voitures (par leur milieu)


func load_file(path: String) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(d) != TYPE_DICTIONARY:
		return false
	for n in d["nodes"]:
		nodes.append(Vector3(n[0], n[1], n[2]))
	node_edges.resize(nodes.size())
	node_rank.resize(nodes.size())
	for i in nodes.size():
		node_edges[i] = []
		var k := _cell(nodes[i])
		if not _grid.has(k):
			_grid[k] = []
		_grid[k].append(i)
		ped.add_point(i, nodes[i])
	for e in d["edges"]:
		var pts := PackedVector3Array()
		for p in e["pts"]:
			pts.append(Vector3(p[0], p[1], p[2]))
		var cum := PackedFloat32Array()
		cum.append(0.0)
		for i in range(1, pts.size()):
			cum.append(cum[i - 1] + pts[i - 1].distance_to(pts[i]))
		var ei := edges.size()
		var a := int(e["a"])
		var b := int(e["b"])
		var rank := int(e["rank"])
		var kind: String = e["kind"]
		var ed := {"a": a, "b": b, "pts": pts, "cum": cum, "len": cum[cum.size() - 1], "kind": kind,
			"rank": rank, "speed": float(e["speed"]) / 3.6, "oneway": int(e["oneway"]) == 1,
			"w": float(e["w"]), "car": bool(e["car"]), "urban": bool(e.get("urban", false)), "name": e.get("name", "")}
		edges.append(ed)
		node_edges[a].append(ei)
		node_edges[b].append(ei)
		if ed["car"]:
			node_rank[a] = maxi(node_rank[a], rank)
			node_rank[b] = maxi(node_rank[b], rank)
			car_edges.append(ei)
			var k := _cell(pts[pts.size() / 2])
			if not _car_grid.has(k):
				_car_grid[k] = []
			_car_grid[k].append(ei)
		if kind != "motorway" and kind != "trunk":
			var key := "%d,%d" % [mini(a, b), maxi(a, b)]
			if not _pair.has(key) or edges[_pair[key]]["len"] > ed["len"]:
				_pair[key] = ei
			if not ped.are_points_connected(a, b):
				ped.connect_points(a, b)
	return true


func _cell(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.z / CELL))


func nearest_node(p: Vector3, max_ring := 3) -> int:
	var c := _cell(p)
	var best := -1
	var best_d := INF
	for ring in range(0, max_ring + 1):
		for dz in range(-ring, ring + 1):
			for dx in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				for i in _grid.get(c + Vector2i(dx, dz), []):
					var d := Vector2(nodes[i].x - p.x, nodes[i].z - p.z).length_squared()
					if d < best_d:
						best_d = d
						best = i
		if best >= 0 and ring >= 1:
			break
	return best


## Troncons voitures dont le milieu est dans un anneau autour de p
func car_edges_near(p: Vector3, r_min: float, r_max: float) -> Array:
	var out: Array = []
	var c0 := _cell(p - Vector3(r_max, 0, r_max))
	var c1 := _cell(p + Vector3(r_max, 0, r_max))
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			for ei in _car_grid.get(Vector2i(cx, cz), []):
				var pts: PackedVector3Array = edges[ei]["pts"]
				var m := pts[pts.size() / 2]
				var d := Vector2(m.x - p.x, m.z - p.z).length()
				if d >= r_min and d <= r_max:
					out.append(ei)
	return out


## Position et direction sur un troncon. s : distance parcourue depuis le debut dans le sens
## de marche (dir = 1 : de a vers b, -1 : de b vers a). lateral : decalage vers la droite.
## Renvoie [position, direction horizontale normalisee]
func sample(ei: int, s: float, dir: int, lateral := 0.0) -> Array:
	var e: Dictionary = edges[ei]
	var pts: PackedVector3Array = e["pts"]
	var cum: PackedFloat32Array = e["cum"]
	var L: float = e["len"]
	var sab := clampf(s if dir > 0 else L - s, 0.0, L)
	var i := cum.bsearch(sab, true) - 1
	i = clampi(i, 0, pts.size() - 2)
	var seg := maxf(cum[i + 1] - cum[i], 0.001)
	var t := clampf((sab - cum[i]) / seg, 0.0, 1.0)
	var p := pts[i].lerp(pts[i + 1], t)
	var tan := (pts[i + 1] - pts[i])
	tan.y = 0.0
	tan = tan.normalized() if tan.length() > 0.001 else Vector3.FORWARD
	if dir < 0:
		tan = -tan
	if lateral != 0.0:
		p += tan.cross(Vector3.UP).normalized() * lateral
	return [p, tan]


## Decalage de la voie de droite (au milieu pour un sens unique etroit)
func lane_offset(ei: int) -> float:
	var e: Dictionary = edges[ei]
	var w: float = e["w"]
	if e["oneway"]:
		return 0.0 if w < 7.0 else w * 0.2
	return clampf(w * 0.25, 1.1, 2.2)


## Noeud d'arrivee quand on parcourt ei dans le sens dir
func end_node(ei: int, dir: int) -> int:
	return edges[ei]["b"] if dir > 0 else edges[ei]["a"]


func start_node(ei: int, dir: int) -> int:
	return edges[ei]["a"] if dir > 0 else edges[ei]["b"]


## Sens autorises pour une voiture sur ce troncon en partant du noeud n (0 si interdit)
func car_dir_from(ei: int, n: int) -> int:
	var e: Dictionary = edges[ei]
	if not e["car"]:
		return 0
	if e["a"] == n:
		return 1
	if e["b"] == n and not e["oneway"]:
		return -1
	return 0


## Chemin pieton (liste de points sur les trottoirs) entre deux positions
func walk_path(from: Vector3, to: Vector3) -> PackedVector3Array:
	var out := PackedVector3Array()
	var na := nearest_node(from)
	var nb := nearest_node(to)
	out.append(from)
	if na < 0 or nb < 0 or na == nb or from.distance_to(to) < 25.0:
		out.append(to)
		return out
	var ids := ped.get_id_path(na, nb)
	if ids.is_empty():
		out.append(to)
		return out
	for k in range(ids.size() - 1):
		var u := int(ids[k])
		var v := int(ids[k + 1])
		var key := "%d,%d" % [mini(u, v), maxi(u, v)]
		if not _pair.has(key):
			out.append(nodes[v])
			continue
		var ei: int = _pair[key]
		var e: Dictionary = edges[ei]
		var dir := 1 if e["a"] == u else -1
		var off := 0.0
		if e["car"]:
			off = float(e["w"]) * 0.5 + 1.0
		var L: float = e["len"]
		var n := maxi(int(L / 6.0), 1)
		for j in range(n + 1):
			if k > 0 and j == 0:
				continue
			out.append(sample(ei, L * j / n, dir, off)[0])
	out.append(to)
	return out


## Point au hasard du reseau pieton a moins de radius de p (pour les promenades)
func random_point_near(p: Vector3, radius: float, rng: RandomNumberGenerator) -> Vector3:
	for i in 8:
		var q := p + Vector3(rng.randf_range(-radius, radius), 0, rng.randf_range(-radius, radius))
		var n := nearest_node(q, 2)
		if n >= 0:
			return nodes[n]
	return p


## Point du trottoir le plus proche de p (cote de la rue ou se trouve p).
## Sert a ne jamais faire apparaitre un pieton au milieu d'une maison ou sur un toit.
func snap_sidewalk(p: Vector3, max_d := 120.0) -> Vector3:
	var c := _cell(p)
	var best := Vector3.INF
	var best_d := max_d * max_d
	var seen := {}
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			for n in _grid.get(c + Vector2i(dx, dz), []):
				for ei in node_edges[n]:
					if seen.has(ei):
						continue
					seen[ei] = true
					var e: Dictionary = edges[ei]
					var k: String = e["kind"]
					if k == "motorway" or k == "trunk":
						continue
					var pts: PackedVector3Array = e["pts"]
					for i in range(pts.size() - 1):
						var a := pts[i]
						var b := pts[i + 1]
						var ab := Vector2(b.x - a.x, b.z - a.z)
						var ap := Vector2(p.x - a.x, p.z - a.z)
						var t := clampf(ap.dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
						var q := a.lerp(b, t)
						var d := Vector2(p.x - q.x, p.z - q.z).length_squared()
						if d < best_d:
							best_d = d
							var off := 0.0
							if e["car"]:
								off = float(e["w"]) * 0.5 + 1.0
							var side := Vector2(ab.y, -ab.x).normalized()
							if side.dot(ap) < 0.0:
								side = -side
							best = q + Vector3(side.x, 0, side.y) * off
	return best if best != Vector3.INF else p

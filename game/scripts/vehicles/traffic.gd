class_name TrafficManager
extends Node3D
## Circulation automatique sur le graphe routier (roads.json, OpenStreetMap), selon le code de la route :
##  - on roule a droite ; sens uniques respectes ;
##  - vitesse limitee (panneaux OSM, sinon 50 en ville / 80 hors agglomeration), ralentissement
##    dans les virages et aux intersections ;
##  - distance de securite (modele "IDM" : chaque conducteur adapte sa vitesse a celui de devant) ;
##  - carrefours : la route secondaire marque le STOP ou cede le passage a la route principale ;
##    a rang egal : priorite a droite ; un seul vehicule a la fois dans le carrefour ;
##  - arret pour les pietons et le joueur devant soi ;
##  - environ 1 conducteur sur 10 est un chauffard (roule plus vite, colle, grille parfois le stop) ;
##  - une ligne de bus relie les mairies, avec des arrets.

const TARGET_BY_LEVEL := [6, 14, 22, 32]
const SPAWN_MIN := 170.0
const SPAWN_MAX := 430.0
const DESPAWN := 540.0

var graph: RoadGraph
var peds: PedestrianManager
var cars: Array[TrafficVehicle] = []
var locks := {}             # noeud -> vehicule en train de traverser le carrefour
var bus_route: Array = []   # [[troncon, sens], ...] boucle
var bus_cum := PackedFloat32Array()
var bus_len := 0.0
var bus_stops: Array = []   # [index de troncon dans la ligne, s]
var _buses: Array = [null, null]
var _rng := RandomNumberGenerator.new()
var _spawn_t := 0.0
var _edge_cache: Array = []
var _edge_cache_t := 0.0
var _lanes := {}
var _approach := {}
var _frame := 0
# feux tricolores : noeud -> {"groups": {troncon: 0 ou 1}, "offset": s}
var lights := {}
var _light_mats: Array = []        # [groupe][0 vert, 1 orange, 2 rouge]
var _light_state := [-1, -1]
const LIGHT_CYCLE := 26.0          # vert 10 s, orange 2.5 s, rouge des deux cotes 0.5 s, puis l'autre axe


func setup(g: RoadGraph, p: PedestrianManager) -> void:
	graph = g
	peds = p
	_rng.randomize()
	_build_bus_line()
	_make_traffic_lights()


func _focus() -> Vector3:
	var main := get_parent()
	var car: Node3D = main.get("current_car")
	if car:
		return car.global_position
	return Game.player.global_position if Game.player else Vector3.ZERO


func _physics_process(delta: float) -> void:
	if graph == null or Game.player == null:
		return
	_frame += 1
	_update_lights()
	var focus := _focus()
	_spawn_t -= delta
	if _spawn_t <= 0.0:
		_spawn_t = 0.4
		_manage(focus)
	# voies et approches des carrefours, recalculees a chaque image
	_lanes.clear()
	_approach.clear()
	for c in cars:
		var k := c.ei * 2 + (1 if c.dir > 0 else 0)
		if not _lanes.has(k):
			_lanes[k] = []
		_lanes[k].append(c)
		var n := graph.end_node(c.ei, c.dir)
		if not _approach.has(n):
			_approach[n] = []
		_approach[n].append(c)
	var obstacles := _obstacles()
	for c in cars.duplicate():
		if is_instance_valid(c):
			_step(c, delta, obstacles)


# ------------------------------------------------------------------ apparition / disparition
func _manage(focus: Vector3) -> void:
	for c in cars.duplicate():
		if c.global_position.distance_to(focus) > DESPAWN or c.dead:
			_remove(c)
	for n in locks.keys():
		var lk: TrafficVehicle = locks[n]
		if not is_instance_valid(lk) or lk.global_position.distance_to(graph.nodes[n]) > lk.length * 0.5 + 5.0:
			locks.erase(n)
	var target: int = TARGET_BY_LEVEL[clampi(Settings.level, 0, 3)]
	_edge_cache_t -= 0.4
	if _edge_cache_t <= 0.0:
		_edge_cache_t = 3.0
		_edge_cache = graph.car_edges_near(focus, SPAWN_MIN, SPAWN_MAX)
	if cars.size() < target and not _edge_cache.is_empty():
		for tries in 4:
			var ei: int = _edge_cache[_rng.randi() % _edge_cache.size()]
			var e: Dictionary = graph.edges[ei]
			if e["len"] < 12.0 or (e["kind"] == "service" and _rng.randf() < 0.8):
				continue
			var dir := 1 if (e["oneway"] or _rng.randf() < 0.5) else -1
			var s := _rng.randf_range(4.0, float(e["len"]) - 4.0)
			var pos: Vector3 = graph.sample(ei, s, dir)[0]
			if _near_car(pos, 18.0):
				continue
			var d := VehicleCatalog.pick(_rng, ["voiture", "moto"])
			if _rng.randf() < 0.025:
				d = VehicleCatalog.get_def("gendarmerie")
			_spawn(d, ei, dir, s)
			break
	# bus : position "theorique" sur la ligne selon l'heure ; il apparait s'il passe pres du joueur
	if bus_len > 100.0:
		for k in _buses.size():
			var b: TrafficVehicle = _buses[k]
			if b != null and is_instance_valid(b) and not b.dead:
				continue
			var at := fmod(Life.time_min * 260.0 + k * bus_len * 0.5, bus_len)
			var ri := clampi(bus_cum.bsearch(at, true) - 1, 0, bus_route.size() - 1)
			var s := at - bus_cum[ri]
			var seg: Array = bus_route[ri]
			var pos: Vector3 = graph.sample(seg[0], s, seg[1])[0]
			var d := pos.distance_to(focus)
			if d > 120.0 and d < SPAWN_MAX and not _near_car(pos, 20.0):
				var bd := VehicleCatalog.get_def("bus").duplicate()
				bd["girouette"] = "LIGNE 1  MORNANT"
				var bus := _spawn(bd, seg[0], seg[1], s)
				bus.route_i = ri
				bus.is_bus = true
				_buses[k] = bus


func _near_car(pos: Vector3, r: float) -> bool:
	for c in cars:
		if c.global_position.distance_to(pos) < r:
			return true
	return false


func _spawn(d: Dictionary, ei: int, dir: int, s: float) -> TrafficVehicle:
	var c := TrafficVehicle.new()
	c.setup(d, VehicleCatalog.pick_color(_rng, d))
	c.ei = ei
	c.dir = dir
	c.s = s
	c.lane = graph.lane_offset(ei)
	c.lane_vis = c.lane
	c.reckless = _rng.randf() < 0.1 and d.get("type") != "bus" and d.get("livree", "") == ""
	c.factor = (1.18 + _rng.randf() * 0.2) if c.reckless else (0.92 + _rng.randf() * 0.12)
	c.v = minf(float(graph.edges[ei]["speed"]), float(d.get("vmax", 160)) / 3.6) * 0.7
	c.driver = _rng.randi() % maxi(Life.residents.size(), 1) if Life.residents.size() > 0 else -1
	add_child(c)
	var p: Array = graph.sample(ei, s, dir, c.lane)
	c.global_transform = Transform3D(Basis.looking_at(p[1], Vector3.UP), p[0])
	c.yaw_vis = c.global_rotation.y
	cars.append(c)
	return c


func _remove(c: TrafficVehicle) -> void:
	cars.erase(c)
	for n in locks.keys():
		if locks[n] == c:
			locks.erase(n)
	for k in _buses.size():
		if _buses[k] == c:
			_buses[k] = null
	c.queue_free()


# ------------------------------------------------------------------ obstacles (joueur, pietons)
func _obstacles() -> Array:
	var out: Array = []
	var main := get_parent()
	var car: Car = main.get("current_car")
	if car:
		out.append([car.global_position, car.linear_velocity])
	elif Game.player:
		out.append([Game.player.global_position, Vector3.ZERO])
	for c in main.get("cars"):
		var pc: Car = c
		if pc != car and is_instance_valid(pc) and pc.global_position.distance_to(_focus()) < 300.0:
			out.append([pc.global_position, pc.linear_velocity])
	if peds:
		for p in peds.positions():
			out.append([p, Vector3.ZERO])
	return out


# ------------------------------------------------------------------ conduite
func _step(c: TrafficVehicle, dt: float, obstacles: Array) -> void:
	var e: Dictionary = graph.edges[c.ei]
	var L: float = e["len"]
	if c.next_ei < 0:
		_choose_next(c)
	var rem := L - c.s
	var vmax := float(c.def.get("vmax", 160)) / 3.6
	var limit := minf(float(e["speed"]) * c.factor, vmax)
	var here: Array = graph.sample(c.ei, c.s, c.dir)
	var fwd: Vector3 = here[1]
	# virage sur le troncon
	var ahead: Vector3 = graph.sample(c.ei, minf(c.s + 14.0, L), c.dir)[1]
	var ang := acos(clampf(fwd.dot(ahead), -1.0, 1.0))
	limit = minf(limit, lerpf(limit, 6.5, clampf(ang / 1.1, 0.0, 1.0)))
	# vitesse de passage au carrefour (selon l'angle du virage)
	var v_turn := limit
	if c.next_ei >= 0:
		var t_end: Vector3 = graph.sample(c.ei, maxf(L - 1.0, 0.0), c.dir)[1]
		var t_next: Vector3 = graph.sample(c.next_ei, minf(2.0, float(graph.edges[c.next_ei]["len"])), c.next_dir)[1]
		var ta := acos(clampf(t_end.dot(t_next), -1.0, 1.0))
		v_turn = lerpf(limit, 4.2, clampf(ta / 1.5, 0.0, 1.0))
		if c.next_ei == c.ei:
			v_turn = 2.0
	var b := 3.0 if not c.is_bus else 2.0
	var v0 := minf(limit, sqrt(v_turn * v_turn + 2.0 * b * maxf(rem - 2.0, 0.0)))
	# obstacle le plus proche devant (vehicule, stop, pieton, joueur)
	var gap := INF
	var lead_v := 0.0
	var key := c.ei * 2 + (1 if c.dir > 0 else 0)
	for o: TrafficVehicle in _lanes.get(key, []):
		if o != c and o.s > c.s:
			var g: float = o.s - c.s - (o.length + c.length) * 0.5
			if g < gap:
				gap = g
				lead_v = o.v
	if c.next_ei >= 0 and rem < 40.0:
		var k2 := c.next_ei * 2 + (1 if c.next_dir > 0 else 0)
		for o: TrafficVehicle in _lanes.get(k2, []):
			if o != c and o.s < 30.0:
				var g: float = rem + o.s - (o.length + c.length) * 0.5
				if g < gap:
					gap = g
					lead_v = o.v
	var node := graph.end_node(c.ei, c.dir)
	var braking_for_rule := false
	if rem < 32.0:
		if _must_wait(c, node, rem, dt):
			var g := rem - 1.2 - c.length * 0.5
			if g < gap:
				gap = g
				lead_v = 0.0
				braking_for_rule = true
		elif rem < 4.0 and _is_junction(node):
			locks[node] = c
			c.lock_node = node
	# arret de bus
	if c.is_bus and c.stop_t <= 0.0:
		var sg := _bus_stop_gap(c)
		if sg < gap:
			gap = sg
			lead_v = 0.0
	if c.stop_t > 0.0:
		c.stop_t -= dt
		gap = 0.0
		if c.stop_t <= 0.0:
			c.stop_done = c.route_i * 10000 + int(c.s)
	var pos := c.global_position
	for ob in obstacles:
		var rel: Vector3 = ob[0] - pos
		rel.y = 0.0
		var f := rel.dot(fwd)
		if f <= 0.0 or f > 32.0:
			continue
		var lat := (rel - fwd * f).length()
		if lat < 1.6 + c.width * 0.3:
			var g := f - c.length * 0.5 - 2.2
			if g < gap:
				gap = g
				lead_v = maxf((ob[1] as Vector3).dot(fwd), 0.0)
				if g < 6.0 and c.v < 0.5:
					c.honk_t += dt
	# modele IDM (Intelligent Driver Model)
	var a := clampf(float(c.def.get("moteur", 6000)) / float(c.def.get("masse", 1200)), 0.8, 4.5)
	if c.reckless:
		a *= 1.3
	var T := 0.7 if c.reckless else 1.4
	var s0 := 2.0
	var inter := 0.0
	if gap < INF:
		var s_star := s0 + maxf(0.0, c.v * T + c.v * (c.v - lead_v) / (2.0 * sqrt(a * b)))
		inter = pow(s_star / maxf(gap, 0.05), 2.0)
	var acc := a * (1.0 - pow(c.v / maxf(v0, 0.5), 4.0) - inter)
	acc = clampf(acc, -9.0, a)
	c.v = maxf(0.0, c.v + acc * dt)
	if gap < 0.2:
		c.v = 0.0
	if c.v < 0.3:
		c.wait += dt
	else:
		c.wait = 0.0
	c.s += c.v * dt
	if c.lock_node >= 0 and c.s > c.length * 0.5 + 3.0 and c.lock_node != node:
		if locks.get(c.lock_node) == c:
			locks.erase(c.lock_node)
		c.lock_node = -1
	if c.s >= L:
		if c.next_ei < 0:
			c.dead = true
			return
		c.s -= L
		if c.lock_node >= 0 and c.lock_node != node and locks.get(c.lock_node) == c:
			locks.erase(c.lock_node)
		if _is_junction(node):
			locks[node] = c
		c.lock_node = node
		c.ei = c.next_ei
		c.dir = c.next_dir
		c.next_ei = -1
		c.stopped_at = -1
		c.stop_hold = 0.0
		c.ignore_rule = c.reckless and _rng.randf() < 0.35
		c.lane = graph.lane_offset(c.ei)
		if c.is_bus:
			c.route_i = (c.route_i + 1) % maxi(bus_route.size(), 1)
		e = graph.edges[c.ei]
		L = e["len"]
		c.s = minf(c.s, L)
	_pose(c, dt, acc)


func _pose(c: TrafficVehicle, dt: float, acc: float) -> void:
	c.lane_vis = move_toward(c.lane_vis, c.lane, dt * 1.2)
	var smp: Array = graph.sample(c.ei, c.s, c.dir, c.lane_vis)
	var p: Vector3 = smp[0]
	var tan: Vector3 = smp[1]
	var L: float = graph.edges[c.ei]["len"]
	var yf: float = graph.sample(c.ei, minf(c.s + c.length * 0.5, L), c.dir)[0].y
	var yb: float = graph.sample(c.ei, maxf(c.s - c.length * 0.5, 0.0), c.dir)[0].y
	# hauteur reelle de la route sous le vehicule (rayon vertical, une image sur 4)
	if (_frame + c.get_instance_id()) % 4 == 0:
		var q := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 2.5, p - Vector3.UP * 4.0, 1)
		var hit := get_world_3d().direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			c.yoff = clampf(hit["position"].y - p.y, -1.5, 2.0)
	c.yoff_vis = lerpf(c.yoff_vis, c.yoff, 1.0 - exp(-dt * 8.0))
	var target_yaw := atan2(-tan.x, -tan.z)
	var prev := c.yaw_vis
	c.yaw_vis = lerp_angle(c.yaw_vis, target_yaw, 1.0 - exp(-dt * 9.0))
	var steer := clampf(wrapf(c.yaw_vis - prev, -PI, PI) / maxf(dt, 0.001) * 0.35, -0.6, 0.6)
	var pitch := atan2(yf - yb, c.length)
	var basis := Basis(Vector3.UP, c.yaw_vis) * Basis(Vector3.RIGHT, pitch)
	c.global_transform = Transform3D(basis, Vector3(p.x, p.y + c.yoff_vis, p.z))
	var lean := 0.0
	if c.def.get("type") == "moto":
		lean = -steer * 1.2
	c.model.update_visual(dt, steer, c.v, acc < -1.0 or c.v < 0.2, lean)


func _is_junction(n: int) -> bool:
	var k := 0
	for ei in graph.node_edges[n]:
		if graph.edges[ei]["car"]:
			k += 1
	return k >= 3


## Doit-on s'arreter / ceder le passage avant le carrefour n ?
func _must_wait(c: TrafficVehicle, n: int, rem: float, dt: float) -> bool:
	# pietons qui traversent devant le vehicule (passage pieton pres du carrefour)
	if not c.ignore_rule and _ped_crossing(c, n, rem):
		return true
	if not _is_junction(n):
		return false
	# feu rouge / orange : on s'arrete avant la ligne (sauf si on est deja engage)
	if lights.has(n) and not c.ignore_rule:
		var col := light_color(n, c.ei)
		if col == 2 or (col == 1 and rem > c.length * 0.5 + 7.0):
			return true
		if col == 0:
			return locks.get(n) != null and locks.get(n) != c and is_instance_valid(locks.get(n)) and c.wait < 6.0
	var lk: TrafficVehicle = locks.get(n)
	if lk != null and lk != c:
		# verrou perime (vehicule disparu ou deja sorti du carrefour) : on le libere.
		# Apres 12 s d'attente, on passe quand meme (evite les blocages en cascade).
		if not is_instance_valid(lk) or lk.dead or lk.global_position.distance_to(graph.nodes[n]) > lk.length * 0.5 + 5.0:
			locks.erase(n)
		elif c.wait < 12.0:
			return true
	if c.ignore_rule:
		return false
	var my_rank := int(graph.edges[c.ei]["rank"])
	var nr := int(graph.node_rank[n])
	# STOP : route nettement moins importante que celle qu'on croise -> arret complet
	if my_rank <= nr - 2 and c.stopped_at != n:
		if c.v < 0.4 and rem < c.length * 0.5 + 5.0:
			c.stop_hold += dt
			if c.stop_hold > 0.9:
				c.stopped_at = n
		return true
	if c.wait > 7.0:
		return false   # personne ne bouge : on finit par passer (comme dans la vraie vie)
	var np := graph.nodes[n]
	var my_fwd: Vector3 = graph.sample(c.ei, maxf(float(graph.edges[c.ei]["len"]) - 1.0, 0.0), c.dir)[1]
	var right := my_fwd.cross(Vector3.UP)
	for o: TrafficVehicle in _approach.get(n, []):
		if o == c or not is_instance_valid(o):
			continue
		var orem: float = float(graph.edges[o.ei]["len"]) - o.s
		if orem > 26.0:
			continue
		if o.ei == c.ei and o.dir == c.dir:
			continue
		var o_rank := int(graph.edges[o.ei]["rank"])
		var yield_to := false
		if o_rank > my_rank:
			# cedez-le-passage a la route principale
			yield_to = true
		elif o_rank == my_rank and my_rank < 6:
			# priorite a droite
			var rel := o.global_position - np
			rel.y = 0.0
			yield_to = rel.dot(right) > 1.5
		if yield_to and (o.v > 0.8 or orem < 9.0):
			if o.wait > c.wait + 3.0:
				continue
			return true
	return false


## Un pieton est-il sur la chaussee juste devant (dans les derniers metres avant le carrefour) ?
func _ped_crossing(c: TrafficVehicle, n: int, rem: float) -> bool:
	if peds == null or rem > 16.0:
		return false
	var e: Dictionary = graph.edges[c.ei]
	if not e["urban"]:
		return false
	var L: float = e["len"]
	var smp: Array = graph.sample(c.ei, L - minf(rem, L) * 0.3, c.dir)
	var at: Vector3 = smp[0]
	var half := float(e["w"]) * 0.5 + 0.4
	for rid in peds.peds:
		var p: Pedestrian = peds.peds[rid]
		if not is_instance_valid(p) or p.state in ["dead", "gone"]:
			continue
		var rel := p.global_position - at
		rel.y = 0.0
		if rel.length() < half + 3.0 and p._vel.length() > 0.3:
			return true
	return false


# ------------------------------------------------------------------ feux tricolores
## 0 vert, 1 orange, 2 rouge, pour le troncon ei qui arrive au carrefour n
func light_color(n: int, ei: int) -> int:
	var L: Dictionary = lights[n]
	var g: int = L["groups"].get(ei, 0)
	var t := fmod(Time.get_ticks_msec() / 1000.0 + float(L["offset"]), LIGHT_CYCLE)
	var half := LIGHT_CYCLE * 0.5
	var local := t - (0.0 if g == 0 else half)
	if local < 0.0:
		local += LIGHT_CYCLE
	if local < 10.0:
		return 0
	if local < 12.5:
		return 1
	return 2


func _make_traffic_lights() -> void:
	for gi in 2:
		var row: Array = []
		for col in [Color(0.1, 1.0, 0.25), Color(1.0, 0.65, 0.05), Color(1.0, 0.1, 0.05)]:
			var m := StandardMaterial3D.new()
			m.albedo_color = col * 0.25
			m.emission_enabled = true
			m.emission = col
			m.emission_energy_multiplier = 0.0
			row.append(m)
		_light_mats.append(row)
	var pole_m := VehicleModel.mat(Color(0.18, 0.2, 0.22), 0.6, 0.5)
	var box_m := VehicleModel.mat(Color(0.08, 0.08, 0.08), 0.2, 0.6)
	for n in graph.nodes.size():
		var arms: Array = []
		var big := 0
		var urban := false
		for ei in graph.node_edges[n]:
			var e: Dictionary = graph.edges[ei]
			if not e["car"] or e["kind"] == "service":
				continue
			arms.append(ei)
			if int(e["rank"]) >= 5:
				big += 1
			urban = urban or e["urban"]
		# feux aux grands carrefours de ville (au moins 4 branches, dont 2 rues importantes)
		if not urban or arms.size() < 4 or big < 2:
			continue
		var np := graph.nodes[n]
		var groups := {}
		var ref := Vector3.ZERO
		for ei in arms:
			var d := graph.car_dir_from(ei, n)
			var away: Vector3 = graph.sample(ei, 3.0, d if d != 0 else (1 if graph.edges[ei]["a"] == n else -1))[1]
			if ref == Vector3.ZERO:
				ref = away
			groups[ei] = 0 if absf(away.dot(ref)) > 0.6 else 1
		lights[n] = {"groups": groups, "offset": 0.0}   # tous les feux sur le meme cycle (affichage partage)
		# un feu a droite de chaque arrivee
		for ei in arms:
			var e: Dictionary = graph.edges[ei]
			var dir_in := 1 if e["b"] == n else -1
			if e["oneway"] and dir_in != 1:
				continue
			var L: float = e["len"]
			var smp: Array = graph.sample(ei, maxf(L - minf(9.0, L * 0.5), 0.0), dir_in)
			var tan: Vector3 = smp[1]
			var right := tan.cross(Vector3.UP).normalized()
			var p: Vector3 = smp[0] + right * (float(e["w"]) * 0.5 + 0.7)
			var root := Node3D.new()
			root.name = "Feu"
			add_child(root)
			root.global_transform = Transform3D(Basis.looking_at(tan, Vector3.UP), p)
			var pole := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.06
			cyl.bottom_radius = 0.07
			cyl.height = 3.0
			pole.mesh = cyl
			pole.material_override = pole_m
			pole.position = Vector3(0, 1.5, 0)
			root.add_child(pole)
			var bx := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.32, 0.9, 0.22)
			bx.mesh = bm
			bx.material_override = box_m
			bx.position = Vector3(0, 2.75, 0)
			root.add_child(bx)
			var g: int = groups[ei]
			for k in 3:
				var lamp := MeshInstance3D.new()
				var sm := SphereMesh.new()
				sm.radius = 0.1
				sm.height = 0.2
				lamp.mesh = sm
				lamp.material_override = _light_mats[g][2 - k]
				lamp.position = Vector3(0, 2.75 + 0.27 - k * 0.27, 0.12)
				root.add_child(lamp)
			root.set_meta("node", n)


func _update_lights() -> void:
	if lights.is_empty():
		return
	for gi in 2:
		var col := 0
		var t := fmod(Time.get_ticks_msec() / 1000.0, LIGHT_CYCLE)
		var local := t - (0.0 if gi == 0 else LIGHT_CYCLE * 0.5)
		if local < 0.0:
			local += LIGHT_CYCLE
		col = 0 if local < 10.0 else (1 if local < 12.5 else 2)
		if col == _light_state[gi]:
			continue
		_light_state[gi] = col
		for k in 3:
			(_light_mats[gi][k] as StandardMaterial3D).emission_energy_multiplier = 3.0 if k == col else 0.0


func _choose_next(c: TrafficVehicle) -> void:
	if c.is_bus and not bus_route.is_empty():
		var seg: Array = bus_route[(c.route_i + 1) % bus_route.size()]
		c.next_ei = seg[0]
		c.next_dir = seg[1]
		return
	var n := graph.end_node(c.ei, c.dir)
	var t_end: Vector3 = graph.sample(c.ei, maxf(float(graph.edges[c.ei]["len"]) - 1.0, 0.0), c.dir)[1]
	var opts: Array = []
	var tot := 0.0
	for ei2 in graph.node_edges[n]:
		if ei2 == c.ei:
			continue
		var d2 := graph.car_dir_from(ei2, n)
		if d2 == 0:
			continue
		var e2: Dictionary = graph.edges[ei2]
		var t2: Vector3 = graph.sample(ei2, minf(2.0, float(e2["len"])), d2)[1]
		var straight := t_end.dot(t2)
		if straight < -0.6:
			continue
		var w := 0.6 + 1.6 * maxf(straight, 0.0) + float(e2["rank"]) * 0.25
		if e2["kind"] == "service":
			w *= 0.15
		opts.append([ei2, d2, w])
		tot += w
	if opts.is_empty():
		# impasse : demi-tour si la rue est a double sens
		if not graph.edges[c.ei]["oneway"]:
			c.next_ei = c.ei
			c.next_dir = -c.dir
		return
	var x := _rng.randf() * tot
	for o in opts:
		x -= o[2]
		if x <= 0.0:
			c.next_ei = o[0]
			c.next_dir = o[1]
			return
	c.next_ei = opts[-1][0]
	c.next_dir = opts[-1][1]


# ------------------------------------------------------------------ ligne de bus
func _build_bus_line() -> void:
	var mairies: Array = []
	for p in Game.pois:
		if p["category"] == "mairie":
			mairies.append(p["position"])
	if mairies.size() < 2:
		return
	var astar := AStar3D.new()
	var pair := {}
	for i in graph.nodes.size():
		astar.add_point(i, graph.nodes[i])
	for ei in graph.car_edges:
		var e: Dictionary = graph.edges[ei]
		if e["kind"] == "service":
			continue
		var a: int = e["a"]
		var b: int = e["b"]
		astar.connect_points(a, b, not e["oneway"])
		for k in [[a, b, 1], [b, a, -1]]:
			if k[2] < 0 and e["oneway"]:
				continue
			var key := "%d>%d" % [k[0], k[1]]
			if not pair.has(key) or graph.edges[pair[key][0]]["len"] > e["len"]:
				pair[key] = [ei, k[2]]
	# ordre des mairies : la plus proche de la precedente, en partant de la premiere (Mornant si possible)
	var order: Array = [mairies[0]]
	for p in Game.pois:
		if p["category"] == "mairie" and String(p["name"]).findn("Mornant") >= 0:
			order = [p["position"]]
	var left: Array = mairies.duplicate()
	left.erase(order[0])
	while not left.is_empty():
		var last: Vector3 = order[-1]
		left.sort_custom(func(x: Vector3, y: Vector3) -> bool: return x.distance_to(last) < y.distance_to(last))
		order.append(left.pop_front())
	order.append(order[0])
	var route: Array = []
	var stops_at: Array = []
	for i in range(order.size() - 1):
		var na := _nearest_car_node(order[i])
		var nb := _nearest_car_node(order[i + 1])
		if na < 0 or nb < 0 or na == nb:
			continue
		var ids := astar.get_id_path(na, nb)
		if ids.size() < 2:
			continue
		stops_at.append(route.size())
		for k in range(ids.size() - 1):
			var key := "%d>%d" % [ids[k], ids[k + 1]]
			if pair.has(key):
				route.append(pair[key])
	if route.size() < 4:
		return
	bus_route = route
	bus_cum.append(0.0)
	for seg in route:
		bus_cum.append(bus_cum[-1] + float(graph.edges[seg[0]]["len"]))
	bus_len = bus_cum[-1]
	# arrets : a chaque mairie et environ tous les 450 m en agglomeration
	var acc := 0.0
	for i in route.size():
		var e: Dictionary = graph.edges[route[i][0]]
		acc += float(e["len"])
		if stops_at.has(i) or (acc > 450.0 and e["urban"] and float(e["len"]) > 30.0):
			acc = 0.0
			bus_stops.append([i, float(e["len"]) * 0.5])
	_make_stop_signs()
	print("Ligne de bus : %.1f km, %d arrets" % [bus_len / 1000.0, bus_stops.size()])


func _nearest_car_node(p: Vector3) -> int:
	var best := -1
	var best_d := INF
	for ei in graph.car_edges:
		var e: Dictionary = graph.edges[ei]
		if e["kind"] == "service":
			continue
		for n in [e["a"], e["b"]]:
			var d := graph.nodes[n].distance_squared_to(p)
			if d < best_d:
				best_d = d
				best = n
	return best


func _bus_stop_gap(c: TrafficVehicle) -> float:
	for st in bus_stops:
		if st[0] != c.route_i:
			continue
		var id := c.route_i * 10000 + int(st[1])
		if c.stop_done == id:
			continue
		var g: float = float(st[1]) - c.s
		if g < -2.0:
			continue
		if g < 1.0 and c.v < 0.5:
			c.stop_t = 9.0
			c.stop_done = id
		return maxf(g - 0.5, 0.0)
	return INF


func _make_stop_signs() -> void:
	var pole_m := VehicleModel.mat(Color(0.5, 0.52, 0.55), 0.7, 0.4)
	var sign_m := VehicleModel.mat(Color(0.05, 0.45, 0.62), 0.1, 0.5)
	var shelter_m := VehicleModel.mat(Color(0.75, 0.85, 0.9), 0.3, 0.1)
	for st in bus_stops:
		var seg: Array = bus_route[st[0]]
		var smp: Array = graph.sample(seg[0], st[1], seg[1])
		var e: Dictionary = graph.edges[seg[0]]
		var tan: Vector3 = smp[1]
		var right := tan.cross(Vector3.UP).normalized()
		var p: Vector3 = smp[0] + right * (float(e["w"]) * 0.5 + 1.3)
		var root := Node3D.new()
		root.name = "ArretBus"
		add_child(root)
		root.global_transform = Transform3D(Basis.looking_at(-right, Vector3.UP), p)
		var pole := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.04
		cyl.bottom_radius = 0.04
		cyl.height = 2.6
		pole.mesh = cyl
		pole.material_override = pole_m
		pole.position = Vector3(0.9, 1.3, 0)
		root.add_child(pole)
		var sg := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.5, 0.5, 0.05)
		sg.mesh = bm
		sg.material_override = sign_m
		sg.position = Vector3(0.9, 2.45, 0)
		root.add_child(sg)
		var lbl := Label3D.new()
		lbl.text = "BUS\nLigne 1"
		lbl.font_size = 40
		lbl.pixel_size = 0.004
		lbl.outline_size = 0
		lbl.position = Vector3(0.9, 2.45, -0.03)
		lbl.rotation.y = PI
		lbl.visibility_range_end = 50.0
		root.add_child(lbl)
		var roof := MeshInstance3D.new()
		var rb := BoxMesh.new()
		rb.size = Vector3(2.6, 0.08, 1.3)
		roof.mesh = rb
		roof.material_override = shelter_m
		roof.position = Vector3(-0.6, 2.4, 0.3)
		root.add_child(roof)
		var back := MeshInstance3D.new()
		var bb := BoxMesh.new()
		bb.size = Vector3(2.6, 2.0, 0.05)
		back.mesh = bb
		back.material_override = shelter_m
		back.position = Vector3(-0.6, 1.3, 0.9)
		root.add_child(back)
		for v in [root, pole, sg, roof, back]:
			if v is GeometryInstance3D:
				(v as GeometryInstance3D).visibility_range_end = 250.0


# ------------------------------------------------------------------ joueur
## Vehicule de la circulation le plus proche (pour le voler)
func nearest(pos: Vector3, radius: float) -> TrafficVehicle:
	var best: TrafficVehicle = null
	var best_d := radius
	for c in cars:
		var d := c.global_position.distance_to(pos)
		if d < best_d:
			best_d = d
			best = c
	return best


## Transforme un vehicule de la circulation en vehicule physique (vole, ou percute par le joueur)
func to_physics(c: TrafficVehicle, actors: Node) -> Car:
	var car := Car.new()
	car.setup(c.def, c.color)
	car.owner_id = c.driver
	actors.add_child(car)
	var vel := -c.global_basis.z * c.v
	car.global_transform = Transform3D(c.global_basis, c.global_position + Vector3.UP * car.ride_height())
	car.linear_velocity = vel
	_remove(c)
	return car

class_name PedestrianManager
extends Node3D
## Affiche les habitants proches du joueur qui sont dehors (Life calcule ou est chacun),
## les fait suivre leur emploi du temps, les fait se rencontrer et discuter (ou se disputer),
## et les fait reagir aux vehicules (esquive, renverses).

const SPAWN_R := 125.0
const DESPAWN_R := 165.0
const MAX_BY_LEVEL := [10, 22, 34, 50]
const WANDER := {"promenade": 140.0, "ronde": 220.0, "jogging": 300.0, "loisir": 6.0, "soiree": 5.0, "messe": 6.0}

var graph: RoadGraph
var peds := {}               # rid -> Pedestrian
var _hidden := {}            # rid -> idx d'activite (deja rentre chez lui : ne pas reafficher)
var _scan_i := 0
var _scan_t := 0.0
var _upd_t := 0.0
var _meet_t := 0.0
var _rng := RandomNumberGenerator.new()


func setup(g: RoadGraph) -> void:
	graph = g
	_rng.randomize()


func _focus() -> Vector3:
	var main := get_parent()
	var car: Node3D = main.get("current_car")
	if car:
		return car.global_position
	return Game.player.global_position if Game.player else Vector3.ZERO


func max_count() -> int:
	return MAX_BY_LEVEL[clampi(Settings.level, 0, 3)]


func _process(delta: float) -> void:
	if not Life.ready_ok or Game.player == null:
		return
	var focus := _focus()
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 0.2
		_scan(focus, 260)
	_upd_t -= delta
	if _upd_t <= 0.0:
		_upd_t = 1.0
		_update_all(focus)
	_meet_t -= delta
	if _meet_t <= 0.0:
		_meet_t = 0.7
		_encounters()
	_vehicle_reactions()


## Parcourt une partie des habitants pour faire apparaitre ceux qui sont dehors pres du joueur
func _scan(focus: Vector3, n: int) -> void:
	var total := Life.residents.size()
	if total == 0:
		return
	for k in mini(n, total):
		_scan_i = (_scan_i + 1) % total
		var rid := _scan_i
		if peds.has(rid) or peds.size() >= max_count():
			continue
		var r: Dictionary = Life.residents[rid]
		var home: Vector3 = r["home"]
		var wp: Vector3 = r["work_pos"]
		if home.distance_to(focus) > 3200.0 and (wp == Vector3.INF or wp.distance_to(focus) > 1500.0):
			continue
		var st := Life.state_at(r)
		if _hidden.has(rid):
			if _hidden[rid] == st["idx"]:
				continue
			_hidden.erase(rid)
		if not Life.is_outside(st):
			continue
		var pos: Vector3 = st["pos"]
		if Vector2(pos.x - focus.x, pos.z - focus.z).length() > SPAWN_R:
			continue
		_spawn(rid, st)


func _spawn(rid: int, st: Dictionary) -> void:
	var act: Dictionary = st["act"]
	var p := Pedestrian.new()
	p.setup(rid, graph, act["work"])
	p.name = "Habitant_%d" % rid
	add_child(p)
	var pos: Vector3 = st["pos"]
	var gh: float = get_parent().world.ground_height(pos.x, pos.z)
	if not is_nan(gh):
		pos.y = gh
	p.global_position = pos
	p.arrived_inside.connect(_on_inside)
	peds[rid] = p
	_apply(p, st)


func _apply(p: Pedestrian, st: Dictionary) -> void:
	var act: Dictionary = st["act"]
	p.act_idx = st["idx"]
	p.act_kind = act["k"]
	var dest: Vector3 = st["dest"]
	if st["car"]:
		# trajet en voiture : il va vers la route la plus proche et "monte en voiture"
		var n := graph.nearest_node(p.global_position) if graph else -1
		p.go_to(graph.nodes[n] if n >= 0 else dest, true)
		return
	var far := Vector2(dest.x - p.global_position.x, dest.z - p.global_position.z).length() > 3.0
	if far:
		p.go_to(dest, not act["out"])
		return
	_settle(p, act)


## Arrive a destination : se promene, ou attend sur place (devant sa boutique, en terrasse...)
func _settle(p: Pedestrian, act: Dictionary) -> void:
	var k: String = act["k"]
	if WANDER.has(k) and k in ["promenade", "ronde", "jogging"]:
		p.wander(act["p"], WANDER[k])
		if k == "jogging":
			p.speed = 3.0
	elif not act["out"]:
		_on_inside(p)
	else:
		p.stand()
		var poi: int = act["poi"]
		if poi >= 0 and poi < Game.pois.size():
			var door: Vector3 = Game.pois[poi]["position"]
			# le commercant regarde la rue (dos a sa porte), le client regarde la porte
			if act["work"]:
				p.face(p.global_position * 2.0 - door)
			else:
				p.face(door)


func _on_inside(p: Pedestrian) -> void:
	if not peds.has(p.rid):
		return
	_hidden[p.rid] = p.act_idx
	_remove(p)


func _remove(p: Pedestrian) -> void:
	peds.erase(p.rid)
	if p.talk_partner and is_instance_valid(p.talk_partner):
		p.talk_partner.talk_partner = null
	p.queue_free()


func _update_all(focus: Vector3) -> void:
	for rid in peds.keys():
		var p: Pedestrian = peds[rid]
		if not is_instance_valid(p):
			peds.erase(rid)
			continue
		var d := Vector2(p.global_position.x - focus.x, p.global_position.z - focus.z).length()
		if d > DESPAWN_R and p.state != "follow":
			_remove(p)
			continue
		if p.busy():
			continue
		var st := Life.state_at(Life.residents[rid])
		if st["idx"] != p.act_idx:
			_apply(p, st)
		elif p.state == "idle" and p._timer <= 0.0 and WANDER.has(p.act_kind) and p.act_kind in ["promenade", "ronde", "jogging"]:
			_settle(p, st["act"])


# ------------------------------------------------------------------ rencontres entre habitants
func _encounters() -> void:
	var list: Array = peds.values()
	for i in list.size():
		var a: Pedestrian = list[i]
		if not is_instance_valid(a) or a.busy() or a.cooldown > 0.0:
			continue
		for j in range(i + 1, list.size()):
			var b: Pedestrian = list[j]
			if not is_instance_valid(b) or b.busy() or b.cooldown > 0.0:
				continue
			if a.global_position.distance_to(b.global_position) > 3.5:
				continue
			var rel := Life.relation(a.rid, b.rid)
			var chance: float = 0.03 * (Life.residents[a.rid]["traits"]["sociable"] + Life.residents[b.rid]["traits"]["sociable"])
			match rel:
				"famille", "ami":
					chance = 0.7
				"collegue", "voisin":
					chance = 0.4
				"ennemi":
					chance = 0.6
			a.cooldown = 25.0
			b.cooldown = 25.0
			if _rng.randf() > chance:
				continue
			_start_chat(a, b, rel)
			break


func _start_chat(a: Pedestrian, b: Pedestrian, rel: String) -> void:
	var key := "bulles_inconnu"
	if rel == "ennemi":
		key = "bulles_dispute"
	elif rel != "":
		key = "bulles_ami"
	var pairs: Array = Life.data.get("dialogues", {}).get(key, [["Bonjour.", "Bonjour."]])
	var pair: Array = pairs[_rng.randi() % pairs.size()]
	var dur := 7.0 + _rng.randf() * 6.0
	for p in [a, b]:
		p.state = "talk"
		p._timer = dur
		p.model.gesture = "dispute" if rel == "ennemi" else "parler"
	a.talk_partner = b
	b.talk_partner = a
	a.face(b.global_position)
	b.face(a.global_position)
	var col := Color(1.0, 0.45, 0.4) if rel == "ennemi" else Color(1, 1, 1)
	a.say(pair[0], col, 3.0)
	get_tree().create_timer(2.6).timeout.connect(func() -> void:
		if is_instance_valid(b) and b.state == "talk":
			b.say(pair[1], col, 3.0))
	if rel == "ennemi":
		Life.resident_event.emit("%s et %s se disputent" % [Life.full_name(a.rid), Life.full_name(b.rid)])
	a.cooldown = 60.0 + dur
	b.cooldown = 60.0 + dur


# ------------------------------------------------------------------ vehicules
func _vehicle_reactions() -> void:
	var main := get_parent()
	var car: Car = main.get("current_car")
	if car == null:
		return
	var v := car.linear_velocity
	var spd := v.length()
	if spd < 3.0:
		return
	var fwd := v / spd
	var dims: Array = car.def.get("dims", [4.2, 1.8, 1.5])
	var half_l := float(dims[0]) * 0.5 + 0.35
	var half_w := float(dims[1]) * 0.5 + 0.35
	var inv := car.global_transform.affine_inverse()
	for rid in peds:
		var p: Pedestrian = peds[rid]
		if not is_instance_valid(p) or p.state == "fallen":
			continue
		var rel := p.global_position - car.global_position
		if rel.length() > 25.0:
			continue
		var lp := inv * p.global_position
		if absf(lp.x) < half_w and absf(lp.z) < half_l and absf(lp.y) < 2.0:
			p.knock(car.global_position)
			Life.change_affinity(rid, -35.0)
			Life.resident_interacted.emit(rid, "heurter", {})
			continue
		# dans la trajectoire dans moins d'une seconde : il saute sur le cote
		var ahead := rel.dot(fwd)
		var side := (rel - fwd * ahead).length()
		if ahead > 0.0 and ahead < spd * 1.0 + half_l and side < half_w + 0.6:
			p.dodge(car.global_position, fwd)


func nearest(pos: Vector3, radius: float) -> Pedestrian:
	var best: Pedestrian = null
	var best_d := radius
	for rid in peds:
		var p: Pedestrian = peds[rid]
		if not is_instance_valid(p) or p.state == "fallen":
			continue
		var d := p.global_position.distance_to(pos)
		if d < best_d:
			best_d = d
			best = p
	return best


func positions() -> PackedVector3Array:
	var out := PackedVector3Array()
	for rid in peds:
		var p: Pedestrian = peds[rid]
		if is_instance_valid(p):
			out.append(p.global_position)
	return out


## Fait apparaitre un habitant a cote d'une position (conducteur qui sort de sa voiture...)
func spawn_at(rid: int, pos: Vector3) -> Pedestrian:
	if peds.has(rid):
		return peds[rid]
	var st := Life.state_at(Life.residents[rid])
	var p := Pedestrian.new()
	p.setup(rid, graph, st["act"]["work"])
	add_child(p)
	p.global_position = pos
	p.arrived_inside.connect(_on_inside)
	peds[rid] = p
	p.act_idx = -1          # reprendra son emploi du temps apres
	p.act_kind = st["act"]["k"]
	p.stand(3.0)
	return p

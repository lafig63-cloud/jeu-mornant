class_name Survival
extends Node
## Survie et violence, facon GTA :
##  - vie, endurance et faim du joueur (barres sous la mini-carte) ;
##  - l'endurance se vide en courant et son maximum augmente si on court souvent ou si on
##    s'entraine a la salle de sport (touche E devant un lieu "Sport") ;
##  - la faim baisse avec le temps : manger (touche G) un objet achete (baguette, repas...) ;
##  - degats : chute, accident de voiture, renverse par une voiture, coups ;
##  - coup de poing (clic gauche ou touche C) ; un habitant peut riposter, fuir... ou mourir ;
##  - niveau de recherche (etoiles) : les gendarmes te poursuivent et t'arretent ;
##  - mort : on se reveille a l'hopital (ou a la pharmacie la plus proche) contre des frais.

const FOOD := {"repas": [55.0, 0.0], "courses": [40.0, 0.0], "baguette": [25.0, 0.0], "rosette": [22.0, 0.0],
	"croissant": [15.0, 0.0], "boisson": [8.0, 15.0], "cafe": [4.0, 30.0]}   # objet -> [faim, endurance]
const HUNGER_PER_SEC := 0.042      # 100 -> 0 en ~40 min de jeu reel (20 h dans le jeu)
const STAMINA_USE := 9.0           # par seconde de course
const STAMINA_REGEN := 12.0
const PUNCH_RANGE := 1.9

var main: Node
var dead := false
var wanted := 0                    # 0 a 3 etoiles
var _dead_t := 0.0
var _wanted_quiet := 0.0
var _sprint_acc := 0.0
var _exhausted := false
var _prev_vy := 0.0
var _prev_car_v := Vector3.ZERO
var _prev_car: Car
var _hit_cd := 0.0
var _punch_cd := 0.0
var _gym_last := -9999.0
var _chasers_t := 0.0
var _rng := RandomNumberGenerator.new()


func _init(m: Node) -> void:
	main = m
	_rng.randomize()


func _ready() -> void:
	Game.poi_interacted.connect(_on_poi)


func _player() -> Player:
	return main.player


# ------------------------------------------------------------------ boucle
func _process(delta: float) -> void:
	if not main.get("_started") or get_tree().paused:
		return
	if dead:
		_dead_t -= delta
		if _dead_t <= 0.0:
			_respawn_after_death()
		return
	_hit_cd = maxf(_hit_cd - delta, 0.0)
	_punch_cd = maxf(_punch_cd - delta, 0.0)
	var pl := _player()
	var car: Car = main.current_car
	var on_foot := car == null and pl.active
	# faim
	var running := on_foot and Input.is_action_pressed("sprint") and pl.velocity.length() > 5.0 and not _exhausted
	Game.hunger = maxf(Game.hunger - HUNGER_PER_SEC * delta * (2.0 if running else 1.0), 0.0)
	if Game.hunger <= 0.0:
		damage(0.6 * delta, "faim", true)
	elif Game.hunger > 40.0 and Game.health < Game.max_health:
		Game.health = minf(Game.health + 0.35 * delta, Game.max_health)
	# endurance : courir la vide, et courir souvent l'augmente
	if running:
		Game.stamina = maxf(Game.stamina - STAMINA_USE * delta, 0.0)
		_sprint_acc += delta
		if _sprint_acc >= 25.0:
			_sprint_acc = 0.0
			if Game.max_stamina < 200.0:
				Game.max_stamina = minf(Game.max_stamina + 2.0, 200.0)
				Game.say("Endurance maximale +2 (%d)" % int(Game.max_stamina))
		if Game.stamina <= 0.0:
			_exhausted = true
			Game.say("A bout de souffle !")
	else:
		Game.stamina = minf(Game.stamina + STAMINA_REGEN * delta * (0.5 if Game.hunger < 15.0 else 1.0), Game.max_stamina)
		if _exhausted and Game.stamina > Game.max_stamina * 0.3:
			_exhausted = false
	pl.can_sprint = not _exhausted and Game.stamina > 0.0
	# chute
	if on_foot:
		if pl.is_on_floor() and _prev_vy < -12.0:
			damage((-_prev_vy - 12.0) * 9.0, "chute")
		_prev_vy = pl.velocity.y
		_check_hit_by_vehicle(pl)
	else:
		_prev_vy = 0.0
	# accident de voiture : brusque perte de vitesse
	if car:
		var v := car.linear_velocity
		if car == _prev_car:
			var dv := (v - _prev_car_v).length()
			var lim := 9.0 if not car.is_moto else 6.0
			if dv > lim and _hit_cd <= 0.0:
				damage((dv - lim) * (5.0 if not car.is_moto else 9.0), "accident")
				_hit_cd = 0.5
		_prev_car = car
		_prev_car_v = v
	else:
		_prev_car = null
	# actions
	if on_foot and Input.is_action_just_pressed("attack") and _punch_cd <= 0.0:
		punch()
	if Input.is_action_just_pressed("eat"):
		eat()
	_update_wanted(delta)


# ------------------------------------------------------------------ degats, mort
func damage(amount: float, reason: String, quiet := false) -> void:
	if dead or amount <= 0.0:
		return
	Game.health = maxf(Game.health - amount, 0.0)
	if not quiet and amount >= 4.0:
		Game.hud.flash_damage()
	if Game.health <= 0.0:
		_die(reason)


func _die(reason: String) -> void:
	dead = true
	_dead_t = 4.5
	var why: String = {"faim": "Tu es mort de faim.", "chute": "Mauvaise chute...", "accident": "Accident mortel.",
		"voiture": "Renverse par une voiture.", "coups": "Tu as pris trop de coups."}.get(reason, "")
	Game.hud.show_death("K.O.", why + "\nTu te reveilles a l'hopital...")
	if main.current_car:
		main._toggle_car()
	_player().set_active(false)


func _respawn_after_death() -> void:
	dead = false
	Game.hud.hide_death()
	var pl := _player()
	var spot := _nearest_poi(["hopital", "sante", "pharmacie"], pl.global_position)
	var pos: Vector3 = spot["position"] if not spot.is_empty() else pl.global_position
	pl.global_position = pos + Vector3.UP * 1.0
	pl.velocity = Vector3.ZERO
	pl.set_active(true)
	var fee := minf(Game.money, maxf(20.0, Game.money * 0.25))
	Game.money -= fee
	Game.health = Game.max_health
	Game.stamina = Game.max_stamina
	Game.hunger = maxf(Game.hunger, 50.0)
	wanted = 0
	Life.time_min += 180.0
	var where: String = spot.get("name", "l'hopital")
	Game.say("Soigne a %s : %d EUR de frais medicaux" % [where, int(fee)])


func _nearest_poi(cats: Array, pos: Vector3) -> Dictionary:
	var best := {}
	var best_d := INF
	for p in Game.pois:
		if p["category"] in cats:
			var d := pos.distance_to(p["position"])
			# l'hopital passe avant la pharmacie s'il n'est pas beaucoup plus loin
			if p["category"] == "pharmacie":
				d *= 1.8
			if d < best_d:
				best_d = d
				best = p
	return best


func _check_hit_by_vehicle(pl: Player) -> void:
	if _hit_cd > 0.0 or main.traffic == null:
		return
	for tv: TrafficVehicle in main.traffic.cars:
		if not is_instance_valid(tv) or tv.v < 4.0:
			continue
		var rel := pl.global_position - tv.global_position
		if rel.length() > 4.0:
			continue
		var lp := tv.global_transform.affine_inverse() * pl.global_position
		var half_l: float = tv.length * 0.5 + 0.3
		if absf(lp.x) < 1.2 and absf(lp.z) < half_l and absf(lp.y) < 2.0:
			var push := rel
			push.y = 0.0
			pl.velocity += push.normalized() * tv.v * 0.8 + Vector3.UP * 3.0
			_hit_cd = 1.0
			damage(tv.v * 3.2, "voiture")
			Game.say("Une voiture t'a renverse !")
			return


# ------------------------------------------------------------------ manger, sport
func eat() -> void:
	for item in FOOD:
		if Game.has_item(item):
			Game.items[item] = int(Game.items[item]) - 1
			if int(Game.items[item]) <= 0:
				Game.items.erase(item)
			var f: Array = FOOD[item]
			Game.hunger = minf(Game.hunger + float(f[0]), 100.0)
			Game.stamina = minf(Game.stamina + float(f[1]), Game.max_stamina)
			Game.health = minf(Game.health + float(f[0]) * 0.2, Game.max_health)
			Game.say("Miam : %s (faim %d %%)" % [item, int(Game.hunger)])
			return
	Game.say("Rien a manger. Achete du pain a la boulangerie, un repas au restaurant...")


func _on_poi(poi: Dictionary) -> void:
	if poi.get("category") != "sport":
		return
	if Life.time_min - _gym_last < 180.0:
		Game.say("Tu t'es deja entraine il y a peu. Reviens dans quelques heures.")
		return
	if Game.money < 8.0:
		Game.say("La seance coute 8 EUR.")
		return
	if Game.hunger < 15.0:
		Game.say("Tu as trop faim pour t'entrainer. Mange d'abord (touche G).")
		return
	Game.money -= 8.0
	_gym_last = Life.time_min
	Life.time_min += 60.0
	Game.max_stamina = minf(Game.max_stamina + 6.0, 200.0)
	Game.strength = minf(Game.strength + 0.08, 2.0)
	Game.hunger = maxf(Game.hunger - 15.0, 0.0)
	Game.stamina = Game.max_stamina
	Game.say("Seance de sport (8 EUR, 1 h) : endurance max %d, force %d %%" % [int(Game.max_stamina), int(Game.strength * 100.0)])


# ------------------------------------------------------------------ coups
func punch() -> void:
	_punch_cd = 0.55
	var pl := _player()
	pl.model.punch()
	if main.peds == null:
		return
	var fwd := Vector3(-sin(pl.heading()), 0, -cos(pl.heading()))
	var best: Pedestrian = null
	var best_d := PUNCH_RANGE
	for rid in main.peds.peds:
		var p: Pedestrian = main.peds.peds[rid]
		if not is_instance_valid(p) or p.state in ["dead", "gone"]:
			continue
		var rel := p.global_position - pl.global_position
		rel.y = 0.0
		var d := rel.length()
		if d < best_d and (d < 0.7 or rel.normalized().dot(fwd) > 0.3):
			best_d = d
			best = p
	if best == null:
		return
	# on se tourne vers celui qu'on frappe, le coup porte au moment ou le bras est tendu
	var to := best.global_position - pl.global_position
	pl.model.rotation.y = atan2(-to.x, -to.z)
	var target := best
	get_tree().create_timer(0.14).timeout.connect(func() -> void:
		if not is_instance_valid(target) or target.state in ["dead", "gone"]:
			return
		if target.model:
			target.model.hit_react()
		var push := target.global_position - pl.global_position
		push.y = 0.0
		target.global_position += push.normalized() * 0.35
		var dmg := 22.0 * Game.strength * _rng.randf_range(0.8, 1.2)
		hit_ped(target, dmg, pl.global_position))


## Un habitant recoit un coup (du joueur)
func hit_ped(p: Pedestrian, dmg: float, from: Vector3) -> void:
	var rid := p.rid
	p.hp -= dmg
	Life.change_affinity(rid, -30.0)
	if p.hp <= 0.0:
		kill_ped(p, "frappe")
		return
	var tr: Dictionary = Life.residents[rid]["traits"]
	var job: String = Life.residents[rid]["job"]
	if job == "gendarme":
		p.say("Vous etes en etat d'arrestation !", Color(0.6, 0.75, 1.0), 3.0)
		p.chase()
		raise_wanted(2, "")
	elif tr["colere"] > 0.55 and p.hp > 35.0:
		p.say(Life.line("provoque_colere"), Color(1, 0.4, 0.35), 2.5)
		p.fight()
	else:
		p.say("Au secours !", Color(1, 0.6, 0.5), 2.5)
		p.flee(8.0)
	Life.resident_interacted.emit(rid, "frapper", {"job": job, "rid": rid})
	_witnesses(p.global_position, false)


func kill_ped(p: Pedestrian, how: String) -> void:
	var rid := p.rid
	p.die()
	Life.kill(rid)
	Life.resident_event.emit("%s est mort(e)." % Life.full_name(rid))
	Game.say("%s ne se relevera pas..." % Life.full_name(rid))
	Life.resident_interacted.emit(rid, "tuer", {"job": Life.residents[rid]["job"], "rid": rid, "how": how})
	_witnesses(p.global_position, true)


## Les habitants proches fuient ; s'il y a un temoin, la gendarmerie est prevenue
func _witnesses(at: Vector3, murder: bool) -> void:
	var seen := false
	var gendarme := false
	for rid in main.peds.peds:
		var q: Pedestrian = main.peds.peds[rid]
		if not is_instance_valid(q) or q.state in ["dead", "fallen", "fight", "chase"]:
			continue
		var d := q.global_position.distance_to(at)
		if d < 30.0:
			seen = true
			if Life.residents[rid]["job"] == "gendarme":
				gendarme = true
				q.chase()
			elif murder or d < 12.0:
				q.flee(10.0)
	if gendarme:
		raise_wanted(2 if murder else 1, "Un gendarme t'a vu !")
	elif murder and seen:
		raise_wanted(1, "Un temoin a appele la gendarmerie !")


# ------------------------------------------------------------------ recherche (etoiles)
func raise_wanted(n: int, msg: String) -> void:
	var before := wanted
	wanted = clampi(wanted + n, 0, 3)
	_wanted_quiet = 0.0
	if wanted > before and msg != "":
		Game.say(msg + "  Recherche : " + "*".repeat(wanted))


func _update_wanted(delta: float) -> void:
	Game.hud.set_wanted(wanted)
	if wanted <= 0:
		return
	if main.traffic:
		for tv: TrafficVehicle in main.traffic.cars:
			if is_instance_valid(tv) and tv.model and tv.def.get("livree", "") == "gendarmerie":
				tv.model.set_beacons(true)
	var pl_pos: Vector3 = main.player.global_position if main.current_car == null else main.current_car.global_position
	var near_cop := false
	for rid in main.peds.peds:
		var q: Pedestrian = main.peds.peds[rid]
		if not is_instance_valid(q) or Life.residents[rid]["job"] != "gendarme" or q.state == "dead":
			continue
		var d := q.global_position.distance_to(pl_pos)
		if d < 90.0:
			near_cop = true
			if q.state != "chase" and q.state != "fallen":
				q.chase()
			if d < 1.6 and main.current_car == null:
				_arrest(q)
				return
	# renforts : des gendarmes arrivent quand on est recherche
	_chasers_t -= delta
	if _chasers_t <= 0.0:
		_chasers_t = 20.0 - wanted * 4.0
		_call_backup(pl_pos)
	if near_cop:
		_wanted_quiet = 0.0
	else:
		_wanted_quiet += delta
		if _wanted_quiet > 40.0:
			_wanted_quiet = 0.0
			wanted -= 1
			Game.say("La gendarmerie perd ta trace..." if wanted == 0 else "Recherche : " + "*".repeat(wanted))


func _call_backup(near: Vector3) -> void:
	var count := 0
	for rid in main.peds.peds:
		if Life.residents[rid]["job"] == "gendarme":
			count += 1
	if count >= wanted:
		return
	for rid in Life.residents.size():
		var r: Dictionary = Life.residents[rid]
		if r["job"] != "gendarme" or r.get("dead", false) or main.peds.peds.has(rid):
			continue
		var a := _rng.randf() * TAU
		var pos := near + Vector3(cos(a), 0, sin(a)) * 55.0
		if main.graph:
			pos = main.graph.snap_sidewalk(pos)
		pos.y = main.peds._ground_at(pos + Vector3.UP * 30.0)
		var p: Pedestrian = main.peds.spawn_at(rid, pos)
		p.chase()
		return


func _arrest(cop: Pedestrian) -> void:
	var fine := minf(Game.money, 60.0 * wanted)
	Game.money -= fine
	wanted = 0
	cop.say("On ne bouge plus ! Direction la gendarmerie.", Color(0.6, 0.75, 1.0), 3.0)
	cop.stand(3.0)
	var g := _nearest_poi(["gendarmerie"], main.player.global_position)
	if not g.is_empty():
		main.player.global_position = g["position"] + Vector3.UP
		main.player.velocity = Vector3.ZERO
	Life.time_min += 120.0
	Game.hud.show_death("ARRETE", "Amende : %d EUR. Tu ressors de la gendarmerie." % int(fine))
	get_tree().create_timer(3.0).timeout.connect(func() -> void: Game.hud.hide_death())

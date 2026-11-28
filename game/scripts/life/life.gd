extends Node
## Singleton "Life" (autoload) : la vie du monde.
##  - horloge du jeu (jour / nuit, jours de la semaine) : 1 minute de jeu = 2 secondes ;
##  - habitants generes a partir des vrais logements de la carte (homes.json), des vrais lieux
##    (pois.json) et de quests/vie.json : nom, age, apparence, metier, lieu de travail,
##    personnalite, mode de vie, famille, amis, voisins, ennemis, emploi du temps ;
##  - memoire de chaque habitant envers le joueur (affinite, rencontres) : sauvegardee.
## Les habitants "existent" tout le temps (emploi du temps calcule) ; seuls ceux proches du joueur
## et dehors sont affiches en 3D (voir pedestrians.gd).

signal hour_changed(hour: int)
## action : saluer, discuter, complimenter, provoquer, offrir, service, suivre, heurter, voler
signal resident_interacted(rid: int, action: String, info: Dictionary)
signal resident_event(text: String)

const DATA_FILE := "res://quests/vie.json"
const SAVE_FILE := "user://monde.json"
const SEC_PER_MIN := 2.0          # secondes reelles par minute de jeu (journee de 48 min)
const WALK_M_PER_MIN := 80.0      # marche : 4,8 km/h
const CAR_M_PER_MIN := 650.0      # voiture : 39 km/h de moyenne
const WALK_MAX := 1400.0          # au-dela, on prend la voiture
const DAYS := ["Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche"]

var time_min := 8.0 * 60.0        # minutes depuis lundi 0 h
var time_scale := 1.0
var data := {}
var jobs := {}                    # id -> definition
var residents: Array = []         # Dictionary par habitant (index = rid)
var by_job := {}                  # metier -> Array[int]
var dead_list: Array = []         # habitants morts (rid)
var memory := {}                  # "rid" -> {aff, met, last, n}
var graph: RoadGraph
var ready_ok := false
var _last_hour := -1
var _save_timer := 0.0
var _poi_by_cat := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	if FileAccess.file_exists(DATA_FILE):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(DATA_FILE))
		if typeof(d) == TYPE_DICTIONARY:
			data = d
		else:
			push_warning("vie.json illisible")
	for j in data.get("metiers", []):
		jobs[j["id"]] = j
	_load_save()


func _process(delta: float) -> void:
	time_min += delta / SEC_PER_MIN * time_scale
	var h := int(hour())
	if h != _last_hour:
		_last_hour = h
		hour_changed.emit(h)
	_save_timer += delta
	if _save_timer > 30.0:
		_save_timer = 0.0
		save()


# ------------------------------------------------------------------ horloge
func hour() -> float:
	return fmod(time_min, 1440.0) / 60.0


func day() -> int:
	return int(time_min / 1440.0) % 7


func is_night() -> bool:
	var h := hour()
	return h < 6.5 or h > 20.5


func clock_text() -> String:
	var m := int(fmod(time_min, 1440.0))
	return "%s %02d:%02d" % [DAYS[day()], m / 60, m % 60]


# ------------------------------------------------------------------ generation des habitants
## A appeler une fois la carte et les lieux charges.
func setup(g: RoadGraph, homes_path: String) -> void:
	graph = g
	var homes: Array = []
	if FileAccess.file_exists(homes_path):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(homes_path))
		if typeof(d) == TYPE_DICTIONARY:
			homes = d.get("homes", [])
	for i in Game.pois.size():
		var c: String = Game.pois[i]["category"]
		if not _poi_by_cat.has(c):
			_poi_by_cat[c] = []
		_poi_by_cat[c].append(i)
	_generate(homes)
	for rid in dead_list:
		if rid < residents.size():
			residents[rid]["dead"] = true
	ready_ok = true


func _generate(homes: Array) -> void:
	var pop: Dictionary = data.get("population", {})
	var rng := RandomNumberGenerator.new()
	rng.seed = int(pop.get("graine", 2024))
	var cap := int(pop.get("max", 4500))
	var pm: Array = pop.get("par_maison", [1, 4])
	var pi: Array = pop.get("par_immeuble", [2, 7])
	# 1. foyers
	var order := range(homes.size())
	_shuffle(order, rng)
	for hi in order:
		if residents.size() >= cap:
			break
		var h: Array = homes[hi]
		var hp := Vector3(h[0], h[1], h[2])
		var n := rng.randi_range(int(pi[0]), int(pi[1])) if int(h[4]) == 1 else rng.randi_range(int(pm[0]), int(pm[1]))
		var household: Array[int] = []
		var a0 := _rand_age(rng, 25)
		for k in n:
			var age := a0
			var sex := "h" if rng.randf() < 0.5 else "f"
			if k == 1:
				age = clampi(a0 + rng.randi_range(-6, 6), 18, 95)
				sex = "f" if residents[household[0]]["sex"] == "h" else "h"
				if rng.randf() < 0.06:
					sex = residents[household[0]]["sex"]
			elif k >= 2:
				if a0 >= 38 and a0 <= 62:
					age = rng.randi_range(15, mini(26, a0 - 20))
				else:
					age = _rand_age(rng, 18)
			var r := _new_resident(rng, sex, age, hp, int(h[3]))
			household.append(r["id"])
		for id in household:
			for other in household:
				if other != id:
					residents[id]["rel"][other] = "famille"
	# 2. metiers
	_assign_jobs(rng)
	# 3. relations (amis, voisins, ennemis)
	_make_relations(rng)
	# 4. apparence (selon le metier)
	for r in residents:
		r["look_civil"] = _make_look(rng, r, "")
		var j: Dictionary = jobs.get(r["job"], {})
		var tenue: String = j.get("tenue", "")
		r["look_work"] = _make_look(rng, r, tenue) if tenue != "" else r["look_civil"]
	print("Habitants : %d" % residents.size())


func _shuffle(a: Array, rng: RandomNumberGenerator) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t


func _rand_age(rng: RandomNumberGenerator, mn: int) -> int:
	# pyramide des ages simplifiee (15 a 95 ans)
	var r := rng.randf()
	var age := 0
	if r < 0.12:
		age = rng.randi_range(15, 24)
	elif r < 0.62:
		age = rng.randi_range(25, 59)
	elif r < 0.9:
		age = rng.randi_range(60, 79)
	else:
		age = rng.randi_range(80, 95)
	return maxi(age, mn)


func _new_resident(rng: RandomNumberGenerator, sex: String, age: int, home: Vector3, bidx: int) -> Dictionary:
	var gen := "jeune" if age < 26 else ("adulte" if age < 60 else "vieux")
	var firsts: Array = data.get("prenoms", {}).get(sex + "_" + gen, ["Camille"])
	var lasts: Array = data.get("noms", ["Martin"])
	var tr := {}
	for t in ["sociable", "gentil", "colere", "honnete", "curieux"]:
		tr[t] = clampf(0.5 + rng.randfn(0.0, 0.22), 0.0, 1.0)
	var styles: Array = []
	var pool := ["leve_tot", "casanier", "flaneur", "gourmand"]
	if age < 35:
		pool += ["fetard", "fetard", "sportif", "noctambule"]
	elif age < 62:
		pool += ["sportif", "flaneur", "noctambule"]
	else:
		pool += ["pieux", "pieux", "flaneur", "leve_tot"]
	styles.append(pool[rng.randi() % pool.size()])
	if rng.randf() < 0.35:
		var s2: String = pool[rng.randi() % pool.size()]
		if not styles.has(s2):
			styles.append(s2)
	var r := {"id": residents.size(), "first": firsts[rng.randi() % firsts.size()], "last": lasts[rng.randi() % lasts.size()],
		"sex": sex, "age": age, "home": home, "bidx": bidx, "job": "", "work": -1, "work_pos": Vector3.INF,
		"traits": tr, "styles": styles, "rel": {}, "sched": {}, "seed": rng.randi(), "wealth": 2,
		"years": rng.randi_range(1, mini(age - 14, 60))}
	residents.append(r)
	return r


func _assign_jobs(rng: RandomNumberGenerator) -> void:
	var free: Array[int] = []
	for r in residents:
		free.append(r["id"])
	var taken := {}
	var take := func(job: Dictionary, near: Vector3) -> int:
		# habitant libre, d'age compatible, habitant le plus pres possible du lieu de travail
		var ages: Array = job.get("age", [18, 64])
		var best := -1
		var best_d := INF
		for t in 30:
			var id: int = free[rng.randi() % free.size()]
			if taken.has(id):
				continue
			var r: Dictionary = residents[id]
			if r["age"] < int(ages[0]) or r["age"] > int(ages[1]):
				continue
			if job.has("sexe") and r["sex"] != job["sexe"]:
				continue
			var d: float = 0.0 if near == Vector3.INF else (r["home"] as Vector3).distance_to(near)
			if d < best_d:
				best_d = d
				best = id
		return best
	var assign := func(id: int, job: Dictionary, poi: int, pos: Vector3) -> void:
		taken[id] = true
		var r: Dictionary = residents[id]
		r["job"] = job["id"]
		r["work"] = poi
		r["work_pos"] = pos
		r["wealth"] = clampi(int(job.get("richesse", 2)) + rng.randi_range(-1, 1), 1, 5)
		if not by_job.has(job["id"]):
			by_job[job["id"]] = []
		by_job[job["id"]].append(id)
	if free.is_empty():
		return
	for j in data.get("metiers", []):
		if j.has("lieu"):
			var cat: String = j["lieu"]
			var pois: Array = _poi_by_cat.get(cat, [])
			var part := float(j.get("part", 1.0)) if j.has("part") else 1.0
			for poi in pois:
				if rng.randf() > part:
					continue
				var pos: Vector3 = Game.pois[poi]["position"]
				var n := 1 if j.get("unique", false) else maxi(1, int(j.get("par_lieu", 1)))
				for k in n:
					var id: int = take.call(j, pos)
					if id >= 0:
						assign.call(id, j, poi, pos)
			if j.get("patrouille", false) and pois.is_empty():
				for k in int(j.get("nombre", 4)):
					var mp := _patrol_point(k)
					var id: int = take.call(j, mp)
					if id >= 0:
						assign.call(id, j, -1, mp)
		elif j.get("tournee", false) or j.get("champs", false):
			for k in int(j.get("nombre", 4)):
				var id: int = take.call(j, Vector3.INF)
				if id < 0:
					continue
				var home: Vector3 = residents[id]["home"]
				var wp := home
				if graph:
					var rr := RandomNumberGenerator.new()
					rr.seed = residents[id]["seed"]
					wp = graph.random_point_near(home, 500.0 if j.get("champs", false) else 250.0, rr)
				assign.call(id, j, -1, wp)
	# metiers sans lieu precis, au prorata de "part"
	var rest: Array = []
	var total := 0.0
	for j in data.get("metiers", []):
		if j.get("absent", false) or j.get("sans", false) or j.get("maison", false):
			rest.append(j)
			total += float(j.get("part", 0.1))
	for r in residents:
		if taken.has(r["id"]):
			continue
		var cands: Array = []
		var tot := 0.0
		for j in rest:
			var ages: Array = j.get("age", [18, 64])
			if r["age"] >= int(ages[0]) and r["age"] <= int(ages[1]):
				cands.append(j)
				tot += float(j.get("part", 0.1))
		if cands.is_empty():
			cands = [jobs.get("retraite", rest[0])]
			tot = 1.0
		var x := rng.randf() * tot
		var pick: Dictionary = cands[-1]
		for j in cands:
			x -= float(j.get("part", 0.1))
			if x <= 0.0:
				pick = j
				break
		assign.call(r["id"], pick, -1, r["home"])


func _patrol_point(k: int) -> Vector3:
	var mairies: Array = _poi_by_cat.get("mairie", [])
	if mairies.is_empty():
		return residents[0]["home"] if not residents.is_empty() else Vector3.ZERO
	return Game.pois[mairies[k % mairies.size()]]["position"]


func _make_relations(rng: RandomNumberGenerator) -> void:
	# grille spatiale des logements
	var grid := {}
	for r in residents:
		var k := Vector2i(floori(r["home"].x / 150.0), floori(r["home"].z / 150.0))
		if not grid.has(k):
			grid[k] = []
		grid[k].append(r["id"])
	for r in residents:
		var k := Vector2i(floori(r["home"].x / 150.0), floori(r["home"].z / 150.0))
		var near: Array = []
		for dz in [-1, 0, 1]:
			for dx in [-1, 0, 1]:
				near += grid.get(k + Vector2i(dx, dz), [])
		if near.size() < 2:
			continue
		for t in 3:
			var o: int = near[rng.randi() % near.size()]
			if o == r["id"] or r["rel"].has(o):
				continue
			var other: Dictionary = residents[o]
			var d: float = (r["home"] as Vector3).distance_to(other["home"])
			var kind := "voisin" if d < 60.0 else "ami"
			if absi(int(r["age"]) - int(other["age"])) > 15 and kind == "ami":
				continue
			if rng.randf() < 0.12 * (1.0 + float(r["traits"]["colere"])):
				kind = "ennemi"
			r["rel"][o] = kind
			other["rel"][r["id"]] = kind
	for j in by_job:
		var ids: Array = by_job[j]
		var by_work := {}
		for id in ids:
			var w: int = residents[id]["work"]
			if w < 0:
				continue
			if not by_work.has(w):
				by_work[w] = []
			by_work[w].append(id)
		for w in by_work:
			var col: Array = by_work[w]
			for a in col:
				for b in col:
					if a != b and not residents[a]["rel"].has(b):
						residents[a]["rel"][b] = "collegue"


# ------------------------------------------------------------------ apparence
const SKINS := ["#f6dcc8", "#efcaae", "#e3b796", "#cf9f78", "#b07c55", "#8d5b3c", "#6e4430", "#4b2e20"]
const SKIN_W := [16, 26, 18, 10, 9, 8, 7, 6]
const HAIR_YOUNG := ["#1a120e", "#2e1d12", "#4a2f1c", "#6b4a2a", "#9a7442", "#c9a46a", "#8a3a1e"]
const HAIR_OLD := ["#bdb8b0", "#d9d6cf", "#8e8984", "#efece6", "#6b6560"]
const VIVID := ["#c8102e", "#1f5fae", "#2e8b57", "#f4c542", "#ff7a00", "#7b3fa0", "#e75480", "#00a6a6", "#222222", "#f2f2f2"]
const MUTED := ["#3c4a5c", "#6b5b4b", "#8c8c84", "#2f3e46", "#7a6a55", "#5d4e60", "#495a3a", "#a6907a", "#d8cfc0", "#1f2533"]
const JEANS := ["#2b3d5c", "#3a5378", "#1d2738", "#5b708f", "#222222"]


func _pick(rng: RandomNumberGenerator, a: Array) -> Variant:
	return a[rng.randi() % a.size()]


func _make_look(rng0: RandomNumberGenerator, r: Dictionary, tenue: String) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(r["seed"])     # meme corps pour la tenue de travail et la tenue civile
	var f: bool = r["sex"] == "f"
	var age: int = r["age"]
	var l := {"sex": r["sex"], "age": age}
	# peau
	var tot := 0
	for w in SKIN_W:
		tot += w
	var x := rng.randi_range(0, tot - 1)
	var si := 0
	for i in SKIN_W.size():
		x -= SKIN_W[i]
		if x < 0:
			si = i
			break
	l["skin"] = SKINS[si]
	l["height"] = clampf((1.63 if f else 1.76) + rng.randfn(0.0, 0.065) - (0.03 if age > 70 else 0.0), 1.45, 2.0)
	l["build"] = clampf(1.0 + rng.randfn(0.0, 0.11) + (0.08 if age > 45 else 0.0), 0.85, 1.35)
	if age >= 58 and rng.randf() < 0.8:
		l["hair"] = _pick(rng, HAIR_OLD)
	elif si >= 4:
		l["hair"] = _pick(rng, ["#140d0a", "#1e140e", "#2e1d12"])
	else:
		l["hair"] = _pick(rng, HAIR_YOUNG)
	var styles_h := ["court", "court", "court", "rase", "boucle", "long", "queue"]
	var styles_f := ["long", "long", "queue", "chignon", "court", "boucle"]
	l["hair_style"] = _pick(rng, styles_f if f else styles_h)
	if not f and age > 42 and rng.randf() < 0.3:
		l["hair_style"] = "chauve"
	if si >= 5 and rng.randf() < 0.5:
		l["hair_style"] = "rase" if not f else _pick(rng, ["boucle", "chignon", "queue"])
	l["beard"] = not f and age > 20 and rng.randf() < 0.28
	l["glasses"] = rng.randf() < (0.15 if age < 40 else 0.5)
	l["shoes"] = _pick(rng, ["#1a1a1a", "#3b2a1e", "#f2f2f2", "#5a4636"])
	# vetements : la tenue depend du metier (au travail) ou du style de la personne
	var t := tenue
	if t == "":
		if age >= 65:
			t = "senior"
		elif age < 25:
			t = "jeune"
		elif r["styles"].has("sportif") and rng0.randf() < 0.5:
			t = "sport"
		else:
			t = "decontracte" if rng0.randf() < 0.6 else "chic"
	match t:
		"boulanger":
			l.merge({"top": "tshirt", "top_col": "#f4f2ec", "bottom": "pantalon", "bottom_col": "#3a3a40", "apron": "#efe9da", "hat": "toque" if rng.randf() < 0.3 else ""}, true)
		"boucher":
			l.merge({"top": "chemise", "top_col": "#f4f4f4", "bottom": "pantalon", "bottom_col": "#2c2c30", "apron": "#a31d24"}, true)
		"blouse":
			l.merge({"top": "blouse", "top_col": _pick(rng, ["#9fb4c8", "#d8d0c0", "#f2f2f2"]), "bottom": "pantalon", "bottom_col": _pick(rng, MUTED)}, true)
		"serveur":
			l.merge({"top": "chemise", "top_col": "#f6f6f6", "bottom": "pantalon", "bottom_col": "#161616", "apron": "#151515"}, true)
		"cuisinier":
			l.merge({"top": "chemise", "top_col": "#fbfbfb", "bottom": "pantalon", "bottom_col": "#4a4a4a", "hat": "toque"}, true)
		"magasin":
			l.merge({"top": "tshirt", "top_col": _pick(rng, ["#c8102e", "#1f5fae", "#2e8b57", "#ff7a00"]), "bottom": "pantalon", "bottom_col": "#1d2738"}, true)
		"costume":
			var c: String = _pick(rng, ["#1f2533", "#2b2b2f", "#3c4450"])
			l.merge({"top": "veste", "top_col": c, "bottom": "jupe" if f and rng.randf() < 0.4 else "pantalon", "bottom_col": c, "shirt2": "#eef2f6"}, true)
		"maire":
			l.merge({"top": "veste", "top_col": "#1f2533", "bottom": "pantalon", "bottom_col": "#1f2533", "shirt2": "#f2f2f2", "sash": true}, true)
		"bleu_travail":
			l.merge({"top": "veste", "top_col": "#1f3d7a", "bottom": "pantalon", "bottom_col": "#1f3d7a", "shirt2": "#2b2b2b", "vest": rng.randf() < 0.35}, true)
		"sport":
			l.merge({"top": _pick(rng, ["tshirt", "sweat"]), "top_col": _pick(rng, VIVID), "bottom": _pick(rng, ["short", "pantalon"]), "bottom_col": _pick(rng, ["#111111", "#1f2533", "#3a3a40"]), "shoes": "#f2f2f2"}, true)
		"gendarme":
			l.merge({"top": "chemise", "top_col": "#22355e", "bottom": "pantalon", "bottom_col": "#16213a", "hat": "kepi", "hat_col": "#16213a", "shoes": "#0d0d0d"}, true)
		"facteur":
			l.merge({"top": "pull", "top_col": "#24479a", "bottom": "pantalon", "bottom_col": "#1d2738", "hat": "casquette", "hat_col": "#f2c400", "vest": false}, true)
		"agriculteur":
			l.merge({"top": _pick(rng, ["chemise", "pull"]), "top_col": _pick(rng, ["#7a3b2e", "#495a3a", "#3c4a5c", "#8a6a3a"]), "bottom": "pantalon", "bottom_col": "#2f4f6f", "hat": "casquette" if rng.randf() < 0.6 else "", "hat_col": _pick(rng, ["#2e8b57", "#1f3d7a", "#c8102e"]), "shoes": "#3b2a1e"}, true)
		"cure":
			l.merge({"top": "robe", "top_col": "#141414", "bottom": "pantalon", "bottom_col": "#141414"}, true)
		"jeune":
			l.merge({"top": _pick(rng, ["sweat", "tshirt", "tshirt", "veste"]), "top_col": _pick(rng, VIVID), "bottom": _pick(rng, ["jean", "jean", "short"] if not f else ["jean", "jupe", "short", "jean"]), "bottom_col": _pick(rng, JEANS), "hat": "casquette" if rng.randf() < 0.25 and not f else "", "hat_col": _pick(rng, VIVID), "shoes": "#f2f2f2"}, true)
		"senior":
			l.merge({"top": _pick(rng, ["pull", "veste", "chemise"]), "top_col": _pick(rng, MUTED), "bottom": "jupe" if f and rng.randf() < 0.45 else "pantalon", "bottom_col": _pick(rng, ["#5a5a5a", "#3c4450", "#6b5b4b", "#2f3e46"]), "hat": _pick(rng, ["chapeau", "", "", "bonnet"]) if not f else "", "hat_col": _pick(rng, ["#3b3b3b", "#6b5b4b", "#2f3e46"])}, true)
		"chic":
			l.merge({"top": _pick(rng, ["chemise", "pull", "veste"]), "top_col": _pick(rng, MUTED), "bottom": "jupe" if f and rng.randf() < 0.4 else "pantalon", "bottom_col": _pick(rng, MUTED), "shirt2": "#f2f2f2"}, true)
			if f and rng.randf() < 0.25:
				l["top"] = "robe"
				l["top_col"] = _pick(rng, ["#7b3fa0", "#1f2533", "#a31d24", "#2e8b57", "#d8cfc0"])
		_:
			l.merge({"top": _pick(rng, ["tshirt", "tshirt", "pull", "chemise", "sweat"]), "top_col": _pick(rng, VIVID + MUTED), "bottom": _pick(rng, ["jean", "jean", "pantalon", "short"]), "bottom_col": _pick(rng, JEANS + MUTED)}, true)
			if f and rng.randf() < 0.2:
				l["bottom"] = "jupe"
	return l


# ------------------------------------------------------------------ emploi du temps
## Activites d'une journee : [{t: minute de depart, k: type, p: position, poi, out: visible dehors, work}]
func schedule(r: Dictionary, d: int) -> Array:
	var cache: Dictionary = r["sched"]
	if cache.has(d):
		return cache[d]
	var rng := RandomNumberGenerator.new()
	rng.seed = int(r["seed"]) * 7 + d
	var j: Dictionary = jobs.get(r["job"], {})
	var home: Vector3 = r["home"]
	var acts: Array = [{"t": 0.0, "k": "maison", "p": home, "poi": -1, "out": false, "work": false}]
	var styles: Array = r["styles"]
	var weekdays: Array = j.get("semaine", [0, 1, 2, 3, 4] if not j.get("devant", false) else [0, 1, 2, 3, 4, 5])
	var works: bool = j.has("horaires") and weekdays.has(d) and not j.get("sans", false)
	var wake := 6.5 + rng.randf() * 1.5
	if styles.has("leve_tot"):
		wake -= 1.0
	if styles.has("noctambule") or styles.has("fetard"):
		wake += 1.2
	var t := wake * 60.0
	var add := func(start: float, kind: String, pos: Vector3, poi: int, out: bool, work := false) -> void:
		acts.append({"t": start, "k": kind, "p": pos, "poi": poi, "out": out, "work": work})
	# courses du matin (boulangerie, tabac...)
	if rng.randf() < (0.55 if styles.has("gourmand") or r["age"] > 62 else 0.25):
		var shop := _near_poi(home, ["boulangerie", "tabac", "boucherie", "pharmacie"], rng)
		if shop >= 0:
			var start := t + 20.0 + rng.randf() * 90.0
			add.call(start, "course", _around(Game.pois[shop]["position"], rng, 2.5), shop, true)
			add.call(start + _travel(home, Game.pois[shop]["position"]) + 6.0 + rng.randf() * 10.0, "maison", home, -1, false)
			t = start + 60.0
	if works:
		var shifts: Array = j["horaires"]
		for si in shifts.size():
			var a := float(shifts[si][0]) * 60.0 + rng.randf_range(-8.0, 8.0)
			var b := float(shifts[si][1]) * 60.0 + rng.randf_range(-5.0, 10.0)
			var wpos: Vector3 = r["work_pos"] if r["work_pos"] != Vector3.INF else home
			var kind := "travail"
			var out: bool = j.get("devant", false)
			if j.get("absent", false):
				kind = "absent"
				out = false
			elif j.get("maison", false):
				kind = "maison"
				wpos = home
				out = false
			elif j.get("patrouille", false) or j.get("tournee", false) or j.get("champs", false):
				kind = "ronde"
				out = true
			var p := wpos if kind != "travail" or not out else _around(wpos, rng, 1.5)
			var dep := a - _travel(acts[-1]["p"], p)
			add.call(maxf(dep, t), kind, p, r["work"], out, true)
			var next_a := float(shifts[si + 1][0]) * 60.0 if si + 1 < shifts.size() else 24.0 * 60.0
			if next_a - b > 75.0 and not j.get("absent", false):
				# pause de midi : a la maison, ou au restaurant / bar
				if rng.randf() < 0.3:
					var resto := _near_poi(p, ["restaurant", "bar"], rng)
					if resto >= 0:
						add.call(b, "loisir", _around(Game.pois[resto]["position"], rng, 3.0), resto, true)
						continue
				add.call(b, "maison", home, -1, false)
			elif si + 1 >= shifts.size():
				add.call(b, "maison", home, -1, false)
		t = maxf(t, float(shifts[-1][1]) * 60.0 + 30.0)
	else:
		# journee libre : promenade, parc, eglise le dimanche, marche...
		if d == 6 and styles.has("pieux"):
			var eg := _near_poi(home, ["eglise"], rng)
			if eg >= 0:
				add.call(10.0 * 60.0, "messe", _around(Game.pois[eg]["position"], rng, 4.0), eg, true)
				add.call(11.75 * 60.0, "maison", home, -1, false)
		var outings := 1 + int(styles.has("flaneur")) + int(r["age"] > 62)
		if styles.has("casanier"):
			outings = mini(outings, 1) if rng.randf() < 0.5 else 0
		for o in outings:
			var start := 9.5 * 60.0 + o * 4.0 * 60.0 + rng.randf() * 150.0
			if start < t:
				start = t + 30.0
			var dest := home
			var poi := -1
			if rng.randf() < 0.45:
				poi = _near_poi(home, ["parc", "bar", "commerce", "supermarche", "boulangerie"], rng)
			if poi >= 0:
				dest = _around(Game.pois[poi]["position"], rng, 3.0)
			elif graph:
				dest = graph.random_point_near(home, 450.0, rng)
			add.call(start, "promenade" if poi < 0 else "loisir", dest, poi, true)
			add.call(start + _travel(home, dest) + 25.0 + rng.randf() * 70.0, "maison", home, -1, false)
			t = start + 120.0
	# soiree
	if styles.has("fetard") or (styles.has("noctambule") and rng.randf() < 0.5) or rng.randf() < 0.1:
		var bar := _near_poi(home, ["bar", "restaurant"], rng)
		if bar >= 0:
			var start := maxf(t, 19.0 * 60.0 + rng.randf() * 90.0)
			add.call(start, "soiree", _around(Game.pois[bar]["position"], rng, 3.5), bar, true)
			add.call(minf(start + 120.0 + rng.randf() * 120.0, 23.8 * 60.0), "maison", home, -1, false)
	elif styles.has("sportif") and rng.randf() < 0.6:
		var start := maxf(t, 18.0 * 60.0 + rng.randf() * 60.0)
		var run_to := graph.random_point_near(home, 600.0, rng) if graph else home
		add.call(start, "jogging", run_to, -1, true)
		add.call(start + _travel(home, run_to) + 15.0, "maison", home, -1, false)
	acts.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x["t"] < y["t"])
	cache[d] = acts
	return acts


func _travel(a: Vector3, b: Vector3) -> float:
	var d := a.distance_to(b)
	if d > WALK_MAX:
		return d / CAR_M_PER_MIN + 4.0
	return d / WALK_M_PER_MIN


func _around(p: Vector3, rng: RandomNumberGenerator, r: float) -> Vector3:
	var a := rng.randf() * TAU
	return p + Vector3(cos(a), 0, sin(a)) * (r * (0.4 + rng.randf() * 0.6))


func _near_poi(p: Vector3, cats: Array, rng: RandomNumberGenerator) -> int:
	# un des 3 lieux les plus proches de ces categories (dans un rayon raisonnable)
	var best: Array = []
	for c in cats:
		for i in _poi_by_cat.get(c, []):
			var d: float = p.distance_to(Game.pois[i]["position"])
			if d < 3000.0:
				best.append([d, i])
	if best.is_empty():
		return -1
	best.sort_custom(func(x: Array, y: Array) -> bool: return x[0] < y[0])
	return best[rng.randi() % mini(3, best.size())][1]


## Etat d'un habitant a l'instant t (minutes) : ou il est, ce qu'il fait, s'il se deplace.
func state_at(r: Dictionary, t := -1.0) -> Dictionary:
	if t < 0.0:
		t = time_min
	var d := int(t / 1440.0) % 7
	var m := fmod(t, 1440.0)
	var acts := schedule(r, d)
	var i := 0
	for k in acts.size():
		if acts[k]["t"] <= m:
			i = k
		else:
			break
	var cur: Dictionary = acts[i]
	var prev: Vector3 = acts[i - 1]["p"] if i > 0 else (cur["p"] as Vector3)
	var dest: Vector3 = cur["p"]
	var dist := prev.distance_to(dest)
	var dur := _travel(prev, dest)
	var st := {"act": cur, "idx": d * 100 + i, "pos": dest, "moving": false, "car": false, "dest": dest, "from": prev,
		"dead": r.get("dead", false)}
	if dist > 15.0 and m < float(cur["t"]) + dur:
		var f := clampf((m - float(cur["t"])) / maxf(dur, 0.01), 0.0, 1.0)
		st["pos"] = prev.lerp(dest, f)
		st["moving"] = true
		st["car"] = dist > WALK_MAX
	return st


## Visible dehors : en train de marcher, ou a une activite exterieure (devant la boutique, parc...)
func is_outside(st: Dictionary) -> bool:
	if st.get("dead", false) or st["car"]:
		return false
	if st["moving"]:
		return true
	return st["act"]["out"]


# ------------------------------------------------------------------ informations
func full_name(rid: int) -> String:
	var r: Dictionary = residents[rid]
	return "%s %s" % [r["first"], r["last"]]


func job_label(rid: int) -> String:
	var r: Dictionary = residents[rid]
	var j: Dictionary = jobs.get(r["job"], {})
	return String(j.get("nom_f" if r["sex"] == "f" else "nom", r["job"]))


func workplace_name(rid: int) -> String:
	var w: int = residents[rid]["work"]
	if w < 0 or w >= Game.pois.size():
		return ""
	return String(Game.pois[w]["name"])


func traits_text(rid: int) -> String:
	var r: Dictionary = residents[rid]
	var tt: Dictionary = data.get("traits", {})
	var out: Array = []
	for t in ["sociable", "gentil", "colere"]:
		var names: Array = tt.get(t, [])
		if names.size() == 4:
			out.append(names[clampi(int(r["traits"][t] * 4.0), 0, 3)])
	var ml: Dictionary = data.get("modes_de_vie", {})
	for s in r["styles"]:
		out.append(ml.get(s, s))
	return ", ".join(out)


func relation(a: int, b: int) -> String:
	return residents[a]["rel"].get(b, "")


func mem(rid: int) -> Dictionary:
	var k := str(rid)
	if not memory.has(k):
		memory[k] = {"aff": 0.0, "met": false, "last": -9999.0, "n": 0}
	return memory[k]


func affinity(rid: int) -> float:
	return float(mem(rid)["aff"])


func change_affinity(rid: int, delta: float) -> void:
	var m := mem(rid)
	m["aff"] = clampf(float(m["aff"]) + delta, -100.0, 100.0)
	# les proches entendent parler de toi
	if absf(delta) >= 10.0:
		for o in residents[rid]["rel"]:
			var kind: String = residents[rid]["rel"][o]
			if kind == "famille" or kind == "ami":
				var mo := mem(o)
				mo["aff"] = clampf(float(mo["aff"]) + delta * 0.25, -100.0, 100.0)


## Repliques : choisit une ligne au hasard dans vie.json > dialogues > key
func line(key: String, vars := {}, rng: RandomNumberGenerator = null) -> String:
	var dl: Dictionary = data.get("dialogues", {})
	var v: Variant = dl
	for part in key.split("/"):
		if typeof(v) != TYPE_DICTIONARY or not (v as Dictionary).has(part):
			return "..."
		v = v[part]
	if typeof(v) != TYPE_ARRAY or (v as Array).is_empty():
		return "..."
	var arr: Array = v
	var s: String = str(arr[(rng.randi() if rng else randi()) % arr.size()])
	for k in vars:
		s = s.replace("{" + k + "}", str(vars[k]))
	return s


## Habitants ayant ce metier, le plus proche de pos
func nearest_with_job(job: String, pos: Vector3) -> int:
	var best := -1
	var best_d := INF
	for id in by_job.get(job, []):
		var st := state_at(residents[id])
		var d: float = (st["pos"] as Vector3).distance_to(pos)
		if d < best_d:
			best_d = d
			best = id
	return best


# ------------------------------------------------------------------ sauvegarde
## Un habitant meurt : il ne reapparaitra plus (memorise dans la sauvegarde)
func kill(rid: int) -> void:
	if rid < 0 or rid >= residents.size():
		return
	residents[rid]["dead"] = true
	if not dead_list.has(rid):
		dead_list.append(rid)
	for o in residents[rid]["rel"]:
		var kind: String = residents[rid]["rel"][o]
		if kind == "famille" or kind == "ami":
			change_affinity(int(o), -60.0)


func is_dead(rid: int) -> bool:
	return bool(residents[rid].get("dead", false))


func save() -> void:
	var f := FileAccess.open(SAVE_FILE, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"time": time_min, "memory": memory, "money": Game.money, "items": Game.items,
			"stats": Game.stats_dict(), "dead": dead_list}))


func _load_save() -> void:
	if not FileAccess.file_exists(SAVE_FILE):
		return
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(SAVE_FILE))
	if typeof(d) != TYPE_DICTIONARY:
		return
	time_min = float(d.get("time", time_min))
	memory = d.get("memory", {})
	Game.money = float(d.get("money", Game.money))
	Game.items = d.get("items", {})
	Game.load_stats(d.get("stats", {}))
	for rid in d.get("dead", []):
		dead_list.append(int(rid))


func _exit_tree() -> void:
	save()

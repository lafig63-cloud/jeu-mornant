class_name Conversation
extends Node
## Discussions facon GTA avec les habitants (remplace l'ancien menu 1 a 7).
## - Touche E pres d'un habitant : la camera passe en plans cinematiques (bandes noires,
##   champ / contrechamp), les repliques defilent en sous-titres (E ou Espace pour passer).
## - Chaque discussion APPORTE quelque chose : un vrai lieu utile du coin (et il le marque sur
##   la carte), un conseil de survie, une anecdote sur la commune, une rumeur sur un voisin...
##   ou une QUETE SECONDAIRE (course, colis, lettre, objet perdu) avec recompense.
## - Les habitants viennent parfois t'aborder eux-memes (demande d'aide, avertissement).
## - Les choix n'apparaissent que quand il y a vraiment une decision : 1 / 2 (accepter, refuser,
##   acheter...).

const SHOP := {   # categorie de lieu -> [objet, prix, libelle]
	"boulangerie": ["baguette", 1.2, "une baguette"], "tabac": ["journal", 1.5, "le journal"],
	"boucherie": ["rosette", 6.0, "une rosette"], "supermarche": ["courses", 8.0, "des courses"],
	"pharmacie": ["medicaments", 6.5, "des medicaments"], "bar": ["cafe", 2.0, "un cafe"],
	"restaurant": ["repas", 14.0, "le plat du jour"], "station": ["boisson", 2.5, "une boisson"]}
const LOST := [["portefeuille", "mon portefeuille"], ["cles", "mes cles"], ["telephone", "mon telephone"],
	["doudou", "le doudou de ma fille"], ["lunettes", "mes lunettes"]]
const FACTS := [
	"Tu savais que l'aqueduc romain du Gier passait par ici ? Il amenait l'eau jusqu'a Lugdunum, il en reste des morceaux dans le coin.",
	"Le vieux bourg, avec ses ruelles et ses vieilles maisons en pierre, c'est le coeur historique de la commune. Prends le temps de t'y promener.",
	"Ici on est dans les Monts du Lyonnais : ca monte, ca descend... a velo, on le sent passer !",
	"Lyon n'est qu'a une vingtaine de kilometres, mais ici on vit au calme, entre les vergers et les vignes.",
	"Le marche, c'est le moment ou tout le monde se croise. Si tu veux connaitre les gens d'ici, c'est la qu'il faut aller.",
	"Les noms des rues racontent l'histoire du village : regarde bien les plaques quand tu te balades."]

var hud: HUD
var main: Node
var rig: CameraRig
var ped: Pedestrian
var active := false
var side := {}                 # quete secondaire en cours ({} = aucune)

var _rng := RandomNumberGenerator.new()
var _lines: Array = []         # [qui ("j" joueur / "p" habitant), texte]
var _i := 0
var _line_t := 0.0
var _choices: Array = []       # [[libelle, Callable], ...] proposes apres la derniere replique
var _waiting_choice := false
var _approach_cd := 60.0
var _approacher: Pedestrian
var _approach_t := 0.0
var _approach_reason := ""
var _lost_node: Node3D
var _asked := {}               # rid -> heure (minutes) de la derniere demande de quete


func _init(h: HUD, m: Node) -> void:
	hud = h
	main = m
	_rng.randomize()


func _ready() -> void:
	rig = main.get("rig")
	Game.poi_interacted.connect(_on_poi)


# ------------------------------------------------------------------ deroulement
func open(p: Pedestrian, approached := false) -> void:
	if active or p == null or not is_instance_valid(p):
		return
	ped = p
	active = true
	_approacher = null
	p.state = "player_talk"
	p._timer = 0.0
	p.path = PackedVector3Array()
	var pl: Player = Game.player
	pl.set_active(false)
	pl.visible = true
	p.face(pl.global_position)
	var to := p.global_position - pl.global_position
	pl.model.rotation.y = atan2(-to.x, -to.z)
	hud.set_cinematic(true)
	rig.start_cine(pl, p)
	_build(approached)
	_i = -1
	_next()


func close() -> void:
	if ped and is_instance_valid(ped):
		ped.model.gesture = ""
		if ped.state == "player_talk":
			ped.stand(1.5)
		ped.act_idx = -1
	ped = null
	active = false
	_waiting_choice = false
	_choices.clear()
	rig.stop_cine()
	hud.set_cinematic(false)
	if Game.player:
		(Game.player as Player).set_active(true)


## Touche E / Espace : replique suivante
func skip() -> void:
	if not active or _waiting_choice:
		return
	_next()


func choose(k: int) -> void:
	if not active or not _waiting_choice or k < 0 or k >= _choices.size():
		return
	var c: Callable = _choices[k][1]
	_waiting_choice = false
	_choices.clear()
	hud.show_choices([])
	_lines = []
	c.call()
	_i = -1
	_next()


func _next() -> void:
	_i += 1
	if ped == null or not is_instance_valid(ped):
		close()
		return
	if _i >= _lines.size():
		if not _choices.is_empty():
			_waiting_choice = true
			var labels: Array = []
			for c in _choices:
				labels.append(c[0])
			hud.show_choices(labels)
			return
		close()
		return
	var who: String = _lines[_i][0]
	var txt: String = _lines[_i][1]
	_line_t = 1.6 + txt.length() * 0.05
	if who == "j":
		hud.show_subtitle("Toi", txt, Color(0.55, 0.8, 1.0))
		rig.set_shot(2)
		ped.model.gesture = ""
		(Game.player as Player).model.gesture = "parler"
	else:
		hud.show_subtitle(_speaker(), txt)
		rig.set_shot(1 if _rng.randf() < 0.7 or _i == 0 else 3)
		ped.model.gesture = "parler"
		(Game.player as Player).model.gesture = ""


func _process(delta: float) -> void:
	if active:
		if not _waiting_choice:
			_line_t -= delta
			if _line_t <= 0.0:
				_next()
		var pl: Player = Game.player
		if ped and is_instance_valid(ped) and pl:
			pl.model.animate(delta, 0.0)
		return
	_update_side(delta)
	_update_approach(delta)


func _speaker() -> String:
	var m := Life.mem(ped.rid)
	if m["met"]:
		return Life.full_name(ped.rid)
	return "Habitante" if Life.residents[ped.rid]["sex"] == "f" else "Habitant"


func _say(t: String) -> void:
	_lines.append(["p", t])


func _me(t: String) -> void:
	_lines.append(["j", t])


# ------------------------------------------------------------------ contenu
func _build(approached: bool) -> void:
	_lines = []
	_choices = []
	var rid := ped.rid
	var r: Dictionary = Life.residents[rid]
	var m := Life.mem(rid)
	var aff := Life.affinity(rid)
	var tr: Dictionary = r["traits"]
	# quete en cours qui concerne cet habitant : on la termine
	if not side.is_empty() and _try_turn_in(rid):
		return
	if approached:
		_approach_lines(rid)
		return
	# salutations
	if m["met"]:
		_me("Salut %s !" % r["first"])
	else:
		_me(["Bonjour !", "Bonjour, excusez-moi...", "Salut !"][_rng.randi() % 3])
	if Life.is_night():
		_say(Life.line("salut_nuit", {}, _rng))
	elif aff <= -25.0:
		_say(Life.line("salut_froid", {}, _rng))
		if aff <= -50.0:
			_say("Je n'ai rien a te dire. Laisse-moi tranquille.")
			Life.resident_interacted.emit(rid, "discuter", {"job": r["job"], "rid": rid})
			return
	elif m["met"] and aff >= 30.0:
		_say(Life.line("salut_ami", {"joueur": "l'ami"}, _rng))
	else:
		_say(Life.line("salut_inconnu", {}, _rng))
	if not m["met"]:
		m["met"] = true
		var wp := Life.workplace_name(rid)
		_say(Life.line("presentation", {"prenom": r["first"], "nom": r["last"],
			"metier": Life.job_label(rid).to_lower(), "lieu_travail": (" a " + wp) if wp != "" else ""}, _rng))
		Life.change_affinity(rid, 3.0 + 4.0 * tr["sociable"])
	# il travaille dans un commerce : il te propose ce qu'il vend
	var sv := _work_service(rid)
	var recent := Life.time_min - float(m["last"]) < 20.0
	m["last"] = Life.time_min
	m["n"] = int(m["n"]) + 1 if recent else 1
	if int(m["n"]) > 3 + int(tr["sociable"] * 3.0):
		_say(Life.line("trop_parle", {}, _rng))
		Life.change_affinity(rid, -2.0)
		return
	if not sv.is_empty():
		_offer_service(sv)
		return
	# sinon : une quete, un renseignement utile, une anecdote ou une rumeur
	var roll := _rng.randf()
	var can_ask := side.is_empty() and aff > -15.0 and Life.time_min - float(_asked.get(rid, -9999.0)) > 240.0
	if can_ask and roll < 0.35:
		_offer_quest(rid)
	elif roll < 0.72:
		_teach(rid)
	elif roll < 0.86:
		_say(FACTS[_rng.randi() % FACTS.size()])
	else:
		_say(_rumor(rid))
	Life.change_affinity(rid, 1.5 + 3.0 * tr["sociable"])
	if _choices.is_empty():
		_say(Life.line("au_revoir", {}, _rng))
	Life.resident_interacted.emit(rid, "discuter", {"job": r["job"], "rid": rid})


func _work_service(rid: int) -> Dictionary:
	var sv: Dictionary = Life.data.get("services", {})
	var job: String = Life.residents[rid]["job"]
	var st := Life.state_at(Life.residents[rid])
	if sv.has(job) and st["act"]["work"] and float(sv[job].get("prix", 0.0)) > 0.0:
		return sv[job]
	return {}


func _offer_service(sv: Dictionary) -> void:
	_say(["Qu'est-ce que je vous sers ?", "Je peux t'aider ?", "Et pour toi, ce sera ?"][_rng.randi() % 3])
	var price := float(sv.get("prix", 0.0))
	var rid := ped.rid
	_choices = [
		["%s" % String(sv.get("texte", "Acheter")), func() -> void:
			if Game.money < price:
				_me("Ah zut, je n'ai pas assez...")
				_say("Reviens quand tu auras de quoi payer.")
				return
			Game.money -= price
			_me("Je vais prendre ca, s'il vous plait.")
			_say(String(sv.get("reponse", "Voila.")))
			if sv.has("objet"):
				Game.add_item(sv["objet"])
				Game.say("+1 %s  (-%.2f EUR)" % [sv["objet"], price])
			if String(sv.get("action", "")) == "reparer":
				var last: Car = main.get("last_car")
				if last and is_instance_valid(last):
					last.reset_upright()
			Life.change_affinity(rid, 2.0)
			Life.resident_interacted.emit(rid, "service", {"job": Life.residents[rid]["job"], "rid": rid, "item": sv.get("objet", "")})],
		["Non merci, je regarde", func() -> void:
			_me("Non merci, je regardais juste.")
			_say("Pas de souci, bonne journee !")]]


## Un renseignement qui sert vraiment : un lieu reel proche (marque sur la carte) et a quoi il sert
func _teach(rid: int) -> void:
	var r: Dictionary = Life.residents[rid]
	var pos: Vector3 = ped.global_position
	var tips: Array = []
	var hunger := float(Game.get("hunger")) if Game.get("hunger") != null else 100.0
	var health := float(Game.get("health")) if Game.get("health") != null else 100.0
	if hunger < 55.0:
		tips.append(["boulangerie", "T'as une petite mine... tu as mange ? %s, %s, fait du bon pain. Une baguette et ca repart (touche G pour manger)."])
		tips.append(["restaurant", "Si tu as faim, %s, %s, fait un plat du jour qui tient au corps."])
	if health < 70.0:
		tips.append(["pharmacie", "Tu es blesse ? Passe a %s, %s. Ils te remettront sur pied."])
	tips.append(["sport", "Tu veux tenir la distance quand tu cours ? Va a %s, %s. Une seance et tu gagnes en endurance et en force."])
	tips.append(["gendarmerie", "Fais attention a ce que tu fais : la gendarmerie (%s, %s) n'est pas loin. S'ils te cherchent, fais-toi oublier un moment."])
	tips.append(["supermarche", "Pour faire tes courses, il y a %s, %s. C'est la que je vais."])
	tips.append(["boulangerie", "Le meilleur pain du coin ? %s, %s. Les croissants du matin, je ne te dis que ca."])
	tips.append(["banque", "Si tu as besoin d'argent, va a %s, %s."])
	tips.append(["garage", "Ta voiture fait un bruit bizarre ? %s, %s, repare tout."])
	tips.append(["station", "Pour une boisson fraiche, %s, %s, est ouverte."])
	tips.append(["bar", "Le soir, on se retrouve a %s, %s. Tu y croiseras du monde."])
	_shuffle(tips)
	for t in tips:
		var poi := Game.find_poi("category:" + String(t[0]), pos)
		if poi.is_empty() or pos.distance_to(poi["position"]) > 1500.0:
			continue
		var where := _where(poi["position"])
		_say(String(t[1]) % [String(poi["name"]), where])
		_say("Je te le marque sur ta carte, tu verras.")
		Game.waypoint = poi["position"]
		Game.say("Lieu indique sur la carte : %s" % poi["name"])
		return
	_say(Life.line("metier/" + String(r["job"]), {}, _rng))


## "rue de la Tour Ronde, a 200 metres" (en fonction de la position du lieu)
func _where(p: Vector3) -> String:
	var street := ""
	var streets: Variant = main.get("streets")
	if streets:
		street = streets.nearest(p)
	var d: float = p.distance_to(Game.player.global_position)
	var dist := "juste a cote" if d < 80.0 else ("a %d metres" % (int(d / 50.0) * 50))
	if street == "":
		return dist
	return "%s, %s" % [_street_phrase(street), dist]


func _rumor(rid: int) -> String:
	var r: Dictionary = Life.residents[rid]
	var rel: Dictionary = r["rel"]
	if rel.is_empty():
		return Life.line("metier/" + String(r["job"]), {}, _rng)
	var keys := rel.keys()
	var o: int = keys[_rng.randi() % keys.size()]
	var kind: String = rel[o]
	var key: String = {"famille": "rumeur_famille", "ami": "rumeur_ami", "voisin": "rumeur_ami", "ennemi": "rumeur_ennemi",
		"collegue": "rumeur_collegue"}.get(kind, "rumeur_ami")
	var other: Dictionary = Life.residents[o]
	return Life.line(key, {"autre": Life.full_name(o), "pronom_autre": "Elle" if other["sex"] == "f" else "Il",
		"metier_autre": Life.job_label(o).to_lower()}, _rng)


# ------------------------------------------------------------------ abordage
func _approach_lines(rid: int) -> void:
	var r: Dictionary = Life.residents[rid]
	match _approach_reason:
		"quete":
			_say(["Excusez-moi ! Vous auriez deux minutes ?", "Pardon, je peux vous demander un service ?",
				"Eh, toi ! Tu as l'air serviable..."][_rng.randi() % 3])
			_offer_quest(rid)
		"alerte":
			_say("Eh, fais gaffe a toi...")
			if Game.get("strength") != null and main.get("survival") and int(main.survival.wanted) > 0:
				_say("Les gendarmes te cherchent, ils sont passes par ici il y a cinq minutes. Fais-toi discret un moment.")
			else:
				_say("Il y a eu des vols de voitures dans le quartier ces jours-ci. Ne laisse pas trainer tes affaires.")
			_me("Merci pour l'info.")
		_:
			var m := Life.mem(rid)
			if m["met"]:
				_say("%s ! Ca fait plaisir de te croiser !" % ["Hey", "Oh", "Tiens"][_rng.randi() % 3])
			else:
				m["met"] = true
				_say("Bonjour ! Vous etes nouveau ici, non ? Moi c'est %s." % r["first"])
			_teach(rid)
			Life.change_affinity(rid, 4.0)
	if _choices.is_empty():
		_say(Life.line("au_revoir", {}, _rng))


func _update_approach(delta: float) -> void:
	var pl: Player = Game.player
	if pl == null or not pl.active or main.get("current_car") != null or get_tree().paused or main.peds == null:
		return
	if _approacher:
		_approach_t -= delta
		if not is_instance_valid(_approacher) or _approacher.state != "approach" or _approach_t <= 0.0:
			if is_instance_valid(_approacher) and _approacher.state == "approach":
				_approacher.say("Bon, tant pis...", Color(1, 1, 1), 2.0)
				_approacher.stand(1.0)
			_approacher = null
			return
		var d := _approacher.global_position.distance_to(pl.global_position)
		if d > 35.0:
			_approacher.stand(1.0)
			_approacher = null
		elif d < 2.0:
			open(_approacher, true)
		return
	_approach_cd -= delta
	if _approach_cd > 0.0:
		return
	_approach_cd = _rng.randf_range(70.0, 150.0)
	var best: Pedestrian = null
	for rid in main.peds.peds:
		var p: Pedestrian = main.peds.peds[rid]
		if not is_instance_valid(p) or p.busy() or p.state == "gone":
			continue
		var d := p.global_position.distance_to(pl.global_position)
		if d < 5.0 or d > 22.0 or Life.affinity(rid) < -15.0 or Life.residents[rid]["job"] == "gendarme":
			continue
		best = p
		break
	if best == null:
		return
	var wanted := 0
	if main.get("survival"):
		wanted = int(main.survival.wanted)
	if wanted > 0:
		_approach_reason = "alerte"
	elif side.is_empty() and _rng.randf() < 0.6:
		_approach_reason = "quete"
	else:
		_approach_reason = "ami" if Life.affinity(best.rid) > 20.0 else ("alerte" if _rng.randf() < 0.3 else "ami")
	best.state = "approach"
	best._timer = 25.0
	best.path = PackedVector3Array()
	best.say(["Excusez-moi !", "Eh ! Attendez !", "Pardon, monsieur !", "Psst !"][_rng.randi() % 4], Color(1, 0.95, 0.7), 3.0)
	_approacher = best
	_approach_t = 25.0


# ------------------------------------------------------------------ quetes secondaires
func _offer_quest(rid: int) -> void:
	_asked[rid] = Life.time_min
	var r: Dictionary = Life.residents[rid]
	var types := ["course", "course", "colis", "lettre", "perdu"]
	_shuffle(types)
	var q := {}
	for t in types:
		q = _make_quest(String(t), rid)
		if not q.is_empty():
			break
	if q.is_empty():
		_teach(rid)
		return
	for l in q["ask"]:
		_say(l)
	_say("Je te donnerai %d euros pour la peine." % int(q["reward"]))
	var reward := float(q["reward"])
	_choices = [
		["Accepter", func() -> void:
			_me(["D'accord, je m'en occupe.", "Pas de probleme, compte sur moi.", "Ok, j'y vais."][_rng.randi() % 3])
			_say(["Merci, tu me sauves !", "Super, merci beaucoup !", "Ah, c'est gentil !"][_rng.randi() % 3])
			side = q
			Life.change_affinity(rid, 4.0)
			_start_quest()],
		["Refuser", func() -> void:
			_me("Desole, je n'ai pas le temps.")
			_say("Ah... tant pis.")
			Life.change_affinity(rid, -3.0)]]
	if reward <= 0.0:
		_choices.pop_back()


func _make_quest(t: String, rid: int) -> Dictionary:
	var r: Dictionary = Life.residents[rid]
	var here: Vector3 = ped.global_position
	match t:
		"course":
			var cats := SHOP.keys()
			_shuffle(cats)
			for c in cats:
				if c in ["bar", "restaurant", "station"]:
					continue
				var poi := Game.find_poi("category:" + String(c), here)
				if poi.is_empty() or here.distance_to(poi["position"]) > 1200.0:
					continue
				var it: Array = SHOP[c]
				var why: String = {"pharmacie": "J'ai une migraine terrible et je ne peux pas conduire.",
					"boulangerie": "J'ai des invites ce soir et j'ai oublie le pain !",
					"tabac": "Je voudrais lire le journal mais mes jambes ne me portent plus tres loin.",
					"boucherie": "J'ai promis une rosette a mon voisin et je n'ai pas le temps d'y aller.",
					"supermarche": "Mon frigo est vide et je garde les enfants."}.get(c, "Je n'ai pas le temps d'y aller.")
				return {"type": "course", "giver": rid, "item": it[0], "item_label": it[2], "price": it[1],
					"poi": poi, "reward": roundf(float(it[1]) + _rng.randf_range(10.0, 22.0)), "got": false,
					"ask": [why, "Tu pourrais m'acheter %s a %s ? C'est %s." % [it[2], poi["name"], _where(poi["position"])],
						"Avance-moi l'argent, je te rembourse en rentrant."],
					"text": "Acheter %s a %s pour %s" % [it[2], poi["name"], r["first"]]}
		"colis":
			var poi := Game.find_poi("category:poste", here)
			if poi.is_empty() or here.distance_to(poi["position"]) > 1800.0:
				return {}
			return {"type": "colis", "giver": rid, "poi": poi, "reward": roundf(_rng.randf_range(12.0, 20.0)), "got": true,
				"ask": ["J'ai un colis a envoyer pour l'anniversaire de mon petit-fils, et la poste ferme bientot.",
					"Tu pourrais le deposer a %s ? C'est %s." % [poi["name"], _where(poi["position"])]],
				"text": "Deposer le colis de %s a %s" % [r["first"], poi["name"]]}
		"lettre":
			var rel: Dictionary = r["rel"]
			var cands: Array = []
			for o in rel:
				if String(rel[o]) in ["famille", "ami"] and not Life.is_dead(int(o)):
					cands.append(int(o))
			if cands.is_empty():
				return {}
			var o: int = cands[_rng.randi() % cands.size()]
			var home: Vector3 = Life.residents[o]["home"]
			if here.distance_to(home) > 2000.0 or here.distance_to(home) < 60.0:
				return {}
			var lien := "ma soeur" if String(rel[o]) == "famille" and Life.residents[o]["sex"] == "f" else \
				("mon frere" if String(rel[o]) == "famille" else ("mon amie" if Life.residents[o]["sex"] == "f" else "mon ami"))
			return {"type": "lettre", "giver": rid, "to": o, "pos": home, "reward": roundf(_rng.randf_range(10.0, 18.0)), "got": true,
				"ask": ["J'ai une lettre pour %s, %s. On s'est fache et je n'ose pas y aller moi-meme..." % [lien, Life.full_name(o)],
					"Tu peux la deposer dans sa boite aux lettres ? C'est %s." % _where(home)],
				"text": "Deposer la lettre de %s chez %s" % [r["first"], Life.full_name(o)]}
		"perdu":
			if main.graph == null:
				return {}
			var lost: Array = LOST[_rng.randi() % LOST.size()]
			var spot: Vector3 = main.graph.random_point_near(here, 260.0, _rng)
			if spot.distance_to(here) < 60.0:
				return {}
			spot = main.graph.snap_sidewalk(spot, 40.0)
			var hint := spot + Vector3(_rng.randf_range(-35, 35), 0, _rng.randf_range(-35, 35))
			return {"type": "perdu", "giver": rid, "item": lost[0], "item_label": lost[1], "pos": spot, "hint": hint,
				"reward": roundf(_rng.randf_range(15.0, 30.0)), "got": false,
				"ask": ["J'ai perdu %s en me promenant, %s je crois. Je l'ai cherche partout !" % [lost[1], _where(hint)],
					"Si tu le retrouves, ramene-le-moi, s'il te plait."],
				"text": "Retrouver %s de %s (zone indiquee)" % [lost[1], r["first"]]}
	return {}


func _start_quest() -> void:
	Game.say("Nouvelle quete : " + String(side["text"]))
	if side["type"] == "perdu":
		_spawn_lost()


## Position de l'objectif de la quete secondaire (pour la carte et la balise)
func side_target() -> Vector3:
	if side.is_empty():
		return Vector3.INF
	if side["got"]:
		match String(side["type"]):
			"colis":
				return side["poi"]["position"]
			"lettre":
				return side["pos"]
		return _giver_pos()
	match String(side["type"]):
		"course":
			return side["poi"]["position"]
		"perdu":
			return side["hint"]
	return Vector3.INF


func side_text() -> String:
	if side.is_empty():
		return ""
	if side["got"] and side["type"] in ["course", "perdu"]:
		return "Rapporter %s a %s" % [side["item_label"], Life.residents[int(side["giver"])]["first"]]
	return String(side["text"])


func _giver_pos() -> Vector3:
	var g := int(side["giver"])
	if main.peds and main.peds.peds.has(g) and is_instance_valid(main.peds.peds[g]):
		return main.peds.peds[g].global_position
	var st := Life.state_at(Life.residents[g])
	return st["pos"]


func _update_side(_delta: float) -> void:
	if side.is_empty() or Game.player == null:
		return
	var pp: Vector3 = Game.player.global_position
	var g := int(side["giver"])
	if Life.is_dead(g):
		Game.say("Quete annulee : %s n'est plus la..." % Life.residents[g]["first"])
		_end_quest(false)
		return
	match String(side["type"]):
		"perdu":
			if not side["got"] and _lost_node and pp.distance_to(side["pos"]) < 1.8:
				side["got"] = true
				_lost_node.queue_free()
				_lost_node = null
				Game.say("Tu as retrouve %s !" % side["item_label"])
		"colis":
			pass
		"lettre":
			if pp.distance_to(side["pos"]) < 4.0:
				Game.money += float(side["reward"])
				Game.say("Lettre deposee chez %s. %s te remerciera : +%d EUR" % [Life.full_name(int(side["to"])),
					Life.residents[g]["first"], int(side["reward"])])
				Life.change_affinity(g, 15.0)
				Life.change_affinity(int(side["to"]), 5.0)
				_end_quest(true)
				return
	# retour chez le demandeur : s'il n'est pas dehors, il attend devant chez lui
	var rt := side_target()
	if side["got"] and side["type"] in ["course", "perdu"] and rt != Vector3.INF and pp.distance_to(rt) < 45.0:
		if main.peds and not main.peds.peds.has(g):
			var p: Pedestrian = main.peds.spawn_at(g, Life.residents[g]["home"])
			if p:
				p.stand(120.0)
				side["waiting"] = true


func _try_turn_in(rid: int) -> bool:
	if rid != int(side["giver"]) or not side["got"]:
		return false
	var t := String(side["type"])
	if t == "course" or t == "perdu":
		if t == "course" and not Game.has_item(String(side["item"])):
			_say("Alors, tu as trouve %s ?" % side["item_label"])
			_me("Pas encore, j'y vais.")
			return true
		if t == "course":
			Game.items[side["item"]] = int(Game.items[side["item"]]) - 1
		_me(["Tiens, voila %s !" % side["item_label"], "Mission accomplie : %s." % side["item_label"]][_rng.randi() % 2])
		_say(["Oh merci, tu es un ange !", "Genial ! Je savais que je pouvais compter sur toi.", "Merci infiniment !"][_rng.randi() % 3])
		_say("Tiens, %d euros, c'est bien merite." % int(side["reward"]))
		Game.money += float(side["reward"])
		Life.change_affinity(rid, 18.0)
		Game.say("Quete terminee : +%d EUR" % int(side["reward"]))
		_end_quest(true)
		return true
	return false


func _end_quest(_ok: bool) -> void:
	if _lost_node:
		_lost_node.queue_free()
		_lost_node = null
	if not side.is_empty():
		Life.resident_interacted.emit(int(side["giver"]), "quete_secondaire", {"type": side["type"], "ok": _ok})
	side = {}


## Achats dans les lieux (touche E devant la porte) + etapes "colis" des quetes
func _on_poi(poi: Dictionary) -> void:
	var cat := String(poi.get("category", ""))
	if not side.is_empty() and side["type"] == "colis" and poi.get("id") == side["poi"].get("id"):
		Game.money += float(side["reward"])
		Game.say("Colis depose a %s. Quete terminee : +%d EUR" % [poi["name"], int(side["reward"])])
		Life.change_affinity(int(side["giver"]), 15.0)
		_end_quest(true)
		return
	if SHOP.has(cat):
		var it: Array = SHOP[cat]
		var price := float(it[1])
		if Game.money < price:
			Game.say("%s : %s coute %.2f EUR, tu n'as pas assez." % [poi["name"], it[2], price])
			return
		Game.money -= price
		Game.add_item(String(it[0]))
		Game.say("%s : tu achetes %s (-%.2f EUR)" % [poi["name"], it[2], price])
		if not side.is_empty() and side["type"] == "course" and String(side["item"]) == String(it[0]):
			side["got"] = true
			Game.say("Maintenant, rapporte %s a %s." % [it[2], Life.residents[int(side["giver"])]["first"]])


func _spawn_lost() -> void:
	if _lost_node:
		_lost_node.queue_free()
	var n := Node3D.new()
	n.name = "ObjetPerdu"
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.22, 0.06, 0.16)
	mi.mesh = bm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.35, 0.2, 0.1)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.85, 0.3)
	mat.emission_energy_multiplier = 0.6
	mi.material_override = mat
	mi.position.y = 0.05
	n.add_child(mi)
	var spark := OmniLight3D.new()
	spark.light_color = Color(1.0, 0.85, 0.4)
	spark.omni_range = 1.8
	spark.light_energy = 0.8
	spark.position.y = 0.4
	n.add_child(spark)
	main.add_child(n)
	var p: Vector3 = side["pos"]
	var gh: float = main.world.ground_height(p.x, p.z)
	n.global_position = Vector3(p.x, (p.y if is_nan(gh) else gh) + 0.02, p.z)
	_lost_node = n


# ------------------------------------------------------------------ utilitaires
func _shuffle(a: Array) -> void:
	for i in range(a.size() - 1, 0, -1):
		var j := _rng.randi() % (i + 1)
		var t: Variant = a[i]
		a[i] = a[j]
		a[j] = t


## "Avenue du Souvenir" -> "avenue du Souvenir" ; "des Lilas" -> "rue des Lilas"
func _street_phrase(street: String) -> String:
	if street == "":
		return "dans le coin"
	var first := street.split(" ")[0].to_lower()
	if first in ["rue", "chemin", "route", "avenue", "place", "impasse", "allee", "allée", "boulevard", "montee", "montée",
			"quai", "lotissement", "square", "cours", "voie", "sentier", "passage", "clos", "hameau", "lieu-dit", "rond-point", "ruelle"]:
		return first + street.substr(first.length())
	if first in ["grande", "grand"]:
		return street
	return "rue " + street

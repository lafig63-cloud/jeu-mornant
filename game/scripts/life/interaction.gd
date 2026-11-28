class_name InteractionMenu
extends Node
## Discussion avec un habitant (touche E pres de lui), choix avec les touches 1 a 7 :
##   1 Saluer / se presenter   2 Discuter   3 Complimenter   4 Provoquer
##   5 Service (selon son metier : acheter du pain, un cafe, demander le chemin...)
##   6 Offrir 5 EUR   7 "Suis-moi" (s'il t'apprecie assez)     E : au revoir
## Chaque choix change l'affinite de l'habitant avec toi (memorisee et sauvegardee),
## et previent les quetes (signal Life.resident_interacted).

const OPTIONS := ["Saluer", "Discuter", "Complimenter", "Provoquer", "", "Offrir 5 EUR", "Suis-moi"]

var hud: HUD
var ped: Pedestrian
var active := false
var _rng := RandomNumberGenerator.new()
var _reply := ""


func _init(h: HUD) -> void:
	hud = h
	_rng.randomize()


func open(p: Pedestrian) -> void:
	ped = p
	active = true
	p.state = "player_talk"
	p._timer = 0.0
	p.face(Game.player.global_position)
	p.model.gesture = "parler"
	var m := Life.mem(p.rid)
	var greet := ""
	var aff := float(m["aff"])
	if Life.is_night():
		greet = Life.line("salut_nuit", {}, _rng)
	elif aff >= 30.0 and m["met"]:
		greet = Life.line("salut_ami", {"joueur": "l'ami"}, _rng)
	elif aff <= -25.0:
		greet = Life.line("salut_froid", {}, _rng)
	else:
		greet = Life.line("salut_inconnu", {}, _rng)
	_reply = greet
	_show()


func close() -> void:
	if ped and is_instance_valid(ped):
		ped.say(Life.line("au_revoir", {}, _rng), Color(1, 1, 1), 2.0)
		if ped.state == "player_talk":
			ped.stand(1.0)
		ped.model.gesture = ""
		ped.act_idx = -1
	ped = null
	active = false
	hud.hide_dialogue()


func _title() -> String:
	var m := Life.mem(ped.rid)
	var r: Dictionary = Life.residents[ped.rid]
	if m["met"]:
		return "%s  -  %s, %d ans" % [Life.full_name(ped.rid), Life.job_label(ped.rid), r["age"]]
	return "Habitant(e) inconnu(e)  -  %s" % ("une femme" if r["sex"] == "f" else "un homme")


func _service() -> Dictionary:
	var sv: Dictionary = Life.data.get("services", {})
	var job: String = Life.residents[ped.rid]["job"]
	var st := Life.state_at(Life.residents[ped.rid])
	if sv.has(job) and st["act"]["work"]:
		return sv[job]
	return sv.get("_defaut", {"texte": "Demander le chemin", "action": "chemin", "reponse": "C'est par la !"})


func _show() -> void:
	var aff := Life.affinity(ped.rid)
	var hearts := ""
	var n := clampi(int(round((aff + 100.0) / 40.0)), 0, 5)
	for i in 5:
		hearts += "♥" if i < n else "♡"
	var m := Life.mem(ped.rid)
	var info := "Affinite : %s" % hearts
	if m["met"]:
		info += "   |   " + Life.traits_text(ped.rid)
	var txt := "[i]\"%s\"[/i]\n[color=#bbbbbb][font_size=15]%s   |   Porte-monnaie : %.2f EUR[/font_size][/color]\n" % [_reply, info, Game.money]
	var opts: Array = OPTIONS.duplicate()
	opts[4] = _service().get("texte", "Service")
	if ped.state == "follow":
		opts[6] = "Arrete de me suivre"
	var line := ""
	for i in opts.size():
		line += "[color=#ffd84a]%d[/color] %s    " % [i + 1, opts[i]]
	txt += line + "\n[right][color=#aaaaaa][font_size=14]E : au revoir[/font_size][/color][/right]"
	hud.show_dialogue(_title(), txt, true)


func choose(i: int) -> void:
	if not active or ped == null or not is_instance_valid(ped):
		close()
		return
	var rid := ped.rid
	var r: Dictionary = Life.residents[rid]
	var tr: Dictionary = r["traits"]
	var m := Life.mem(rid)
	var recent := Life.time_min - float(m["last"]) < 25.0
	var info := {"job": r["job"], "rid": rid}
	var action := ""
	match i:
		0:
			action = "saluer"
			if not m["met"]:
				m["met"] = true
				var wp := Life.workplace_name(rid)
				_reply = Life.line("presentation", {"prenom": r["first"], "nom": r["last"],
					"metier": Life.job_label(rid).to_lower(), "lieu_travail": (" a " + wp) if wp != "" else ""}, _rng)
				Life.change_affinity(rid, 3.0 + 4.0 * tr["sociable"])
			else:
				_reply = Life.line("salut_ami" if Life.affinity(rid) > 20 else "salut_inconnu", {"joueur": "l'ami"}, _rng)
				Life.change_affinity(rid, 0.5)
			ped.model.gesture = "salut"
		1:
			action = "discuter"
			m["n"] = int(m["n"]) + 1 if recent else 1
			if int(m["n"]) > 3 + int(tr["sociable"] * 3.0):
				_reply = Life.line("trop_parle", {}, _rng)
				Life.change_affinity(rid, -2.0)
			else:
				_reply = _topic(rid)
				m["met"] = true
				Life.change_affinity(rid, 2.0 + 5.0 * tr["sociable"])
			ped.model.gesture = "parler"
		2:
			action = "complimenter"
			if Life.affinity(rid) > -15.0 and tr["gentil"] > 0.3 and not recent:
				_reply = Life.line("compliment_ok", {}, _rng)
				Life.change_affinity(rid, 6.0 + 4.0 * tr["gentil"])
			else:
				_reply = Life.line("compliment_mefiant", {}, _rng)
				Life.change_affinity(rid, 1.0)
		3:
			action = "provoquer"
			Life.change_affinity(rid, -14.0 - 8.0 * tr["colere"])
			if r["job"] == "gendarme":
				_reply = Life.line("provoque_gendarme", {}, _rng)
				if recent and Game.money >= 35.0:
					Game.money -= 35.0
					Game.say("Amende pour outrage : -35 EUR")
				ped.model.gesture = "dispute"
			elif tr["colere"] > 0.62:
				_reply = Life.line("provoque_colere", {}, _rng)
				ped.say(_reply, Color(1, 0.4, 0.35))
				_show()
				var p := ped
				close_silent()
				p.get_angry(4.0)
				Life.resident_interacted.emit(rid, "provoquer", info)
				return
			elif tr["sociable"] < 0.35:
				_reply = Life.line("provoque_timide", {}, _rng)
				var p := ped
				close_silent()
				p.say(_reply, Color(0.8, 0.85, 1.0))
				p.flee(5.0)
				Life.resident_interacted.emit(rid, "provoquer", info)
				return
			else:
				_reply = Life.line("provoque_calme", {}, _rng)
		4:
			action = "service"
			var sv := _service()
			var price := float(sv.get("prix", 0.0))
			if price > Game.money:
				_reply = "Ca fait %.2f euros... tu n'as pas assez." % price
			else:
				Game.money -= price
				_reply = String(sv.get("reponse", "Voila."))
				if sv.has("objet"):
					Game.add_item(sv["objet"])
					Game.say("+1 %s" % sv["objet"])
					info["item"] = sv["objet"]
				_service_action(String(sv.get("action", "")))
				Life.change_affinity(rid, 2.0)
		5:
			action = "offrir"
			if Game.money < 5.0:
				_reply = "Tu n'as plus d'argent..."
			elif tr["honnete"] > 0.75 and Life.affinity(rid) > 15.0:
				_reply = Life.line("cadeau_honnete", {}, _rng)
				Life.change_affinity(rid, 4.0)
			else:
				Game.money -= 5.0
				_reply = Life.line("cadeau_ok", {}, _rng)
				Life.change_affinity(rid, 9.0)
		6:
			action = "suivre"
			if ped.state == "follow":
				_reply = "D'accord, j'y vais."
				close()
				return
			if Life.affinity(rid) >= 35.0:
				_reply = Life.line("suivre_ok", {}, _rng)
				var p := ped
				close_silent()
				p.say(_reply)
				p.state = "follow"
				p.follow_until = Life.time_min + 180.0
				Life.resident_interacted.emit(rid, "suivre", info)
				return
			else:
				_reply = Life.line("suivre_non", {}, _rng)
	m["last"] = Life.time_min
	Life.resident_interacted.emit(rid, action, info)
	_show()


func close_silent() -> void:
	if ped and is_instance_valid(ped):
		ped.model.gesture = ""
	ped = null
	active = false
	hud.hide_dialogue()


## Sujet de conversation au hasard : metier, quartier, mode de vie, ses proches, ce qu'il pense de toi
func _topic(rid: int) -> String:
	var r: Dictionary = Life.residents[rid]
	var topics := ["metier", "metier", "habite", "mode", "proche", "opinion"]
	var t: String = topics[_rng.randi() % topics.size()]
	match t:
		"metier":
			return Life.line("metier/" + String(r["job"]), {}, _rng)
		"habite":
			var main := get_parent()
			var street: String = main.streets.nearest(r["home"]) if main.get("streets") else ""
			return Life.line("habite", {"rue": _street_phrase(street), "annees": r["years"]}, _rng)
		"mode":
			var s: String = r["styles"][_rng.randi() % r["styles"].size()]
			var bk := Game.find_poi("category:boulangerie", r["home"])
			return Life.line("mode_de_vie/" + s, {"boulangerie": bk.get("name", "la boulangerie")}, _rng)
		"proche":
			var rel: Dictionary = r["rel"]
			if rel.is_empty():
				return Life.line("metier/" + String(r["job"]), {}, _rng)
			var keys := rel.keys()
			var o: int = keys[_rng.randi() % keys.size()]
			var kind: String = rel[o]
			var key: String = {"famille": "rumeur_famille", "ami": "rumeur_ami", "voisin": "rumeur_ami", "ennemi": "rumeur_ennemi", "collegue": "rumeur_collegue"}.get(kind, "rumeur_ami")
			var other: Dictionary = Life.residents[o]
			return Life.line(key, {"autre": Life.full_name(o), "pronom_autre": "Elle" if other["sex"] == "f" else "Il",
				"metier_autre": Life.job_label(o).to_lower()}, _rng)
		_:
			var a := Life.affinity(rid)
			var k := "neutre"
			if a >= 50.0:
				k = "adore"
			elif a >= 15.0:
				k = "aime"
			elif a <= -20.0:
				k = "deteste"
			return Life.line("opinion_joueur/" + k, {}, _rng)


## "Avenue du Souvenir" -> "avenue du Souvenir" ; "Grande Rue" -> "Grande Rue" ; "des Lilas" -> "rue des Lilas"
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


func _service_action(act: String) -> void:
	var main := get_parent()
	match act:
		"chemin", "aide":
			var target := Quests.target_position()
			var name := ""
			if target == Vector3.INF:
				var cats := ["boulangerie", "pharmacie", "mairie", "bar", "supermarche", "tabac", "restaurant"]
				var poi := Game.find_poi("category:" + cats[_rng.randi() % cats.size()])
				if not poi.is_empty():
					target = poi["position"]
					name = String(poi["name"])
			else:
				name = "ton objectif"
			if target != Vector3.INF:
				Game.waypoint = target
				_reply += "  (%s : indique sur ta carte)" % name
		"reparer":
			var last: Car = main.get("last_car")
			if last and is_instance_valid(last):
				last.reset_upright()

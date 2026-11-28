extends SceneTree
## Test automatique (mode sans fenetre) : lance le jeu, attend le chargement, puis verifie
## habitants, circulation, discussions, vehicules. Usage : godot --headless -s res://tests/test_vie.gd

var main: Node
var Life: Node
var t := 0
var phase := 0


func _initialize() -> void:
	Life = root.get_node("Life")
	main = load("res://scenes/main.tscn").instantiate()
	root.add_child(main)


func _process(_d: float) -> bool:
	t += 1
	if not main.get("_started"):
		if t % 300 == 0:
			print("attente chargement... ", t)
		return t > 20000
	match phase:
		0:
			print("== monde pret a l'image ", t, "  heure ", Life.clock_text())
			phase = 1
			t = 0
		1:
			if t == 600:
				_report("apres 10 s")
				# on avance l'heure a 9h pour voir du monde
				Life.time_min = floor(Life.time_min / 1440.0) * 1440.0 + 9.0 * 60.0
			if t == 1800:
				_report("apres 30 s (9h)")
				var ped: Pedestrian = null
				for rid in main.peds.peds:
					ped = main.peds.peds[rid]
					break
				if ped:
					main.player.global_position = ped.global_position + Vector3(1.2, 0.5, 0)
					print("teleporte pres de ", Life.full_name(ped.rid), " (", Life.job_label(ped.rid), ")  look=", ped.model.look.get("top"), "/", ped.model.look.get("hair_style"))
				phase = 2
				t = 0
		2:
			if t == 30:
				var p: Pedestrian = main._nearest_ped()
				print("habitant le plus proche : ", p != null)
				if p:
					main.player.set_active(false)
					main.interaction.open(p)
					for i in [0, 1, 1, 2, 4, 5, 3]:
						main.interaction.choose(i)
						print("  choix ", i, " -> ", main.interaction._reply, "   aff=", Life.affinity(p.rid))
						if not main.interaction.active:
							break
					if main.interaction.active:
						main.interaction.close()
					main.player.set_active(true)
			if t == 60:
				# test des vehicules : on monte dans chaque modele de depart
				for c in main.cars:
					var car: Car = c
					print("  vehicule ", car.def.get("id"), "  ride=", snappedf(car.ride_height(), 0.01), "  y=", snappedf(car.global_position.y, 0.01), " sleeping=", car.sleeping)
				var car0: Car = main.cars[0]
				main.player.global_position = car0.global_position + Vector3(2, 0, 0)
				main._toggle_car()
				print("dans le vehicule : ", main.current_car != null)
				Input.action_press("move_forward")
			if t > 60 and t < 400 and t % 30 == 0 and main.current_car:
				var cc: Car = main.current_car
				print("     scooter t=", t, " v=", snappedf(cc.speed_kmh, 0.1), " up=", cc.global_basis.y.snappedf(0.01), " pos=", cc.global_position.snappedf(0.1), " sleep=", cc.sleeping)
			if t == 360:
				Input.action_release("move_forward")
				print("vitesse apres 5 s : ", snappedf(main.current_car.speed_kmh, 0.1), " km/h  (", main.current_car.def.get("nom"), ")")
				_report("en conduisant")
			if t == 1200:
				_report("apres 20 s de plus")
				Life.time_min = floor(Life.time_min / 1440.0) * 1440.0 + 22.5 * 60.0
				phase = 3
				t = 0
		3:
			if t == 120:
				print("nuit : ", Life.is_night(), " energie soleil=", snappedf(main._sun.light_energy, 0.01), " night=", RenderingServer.global_shader_parameter_get("night"))
				_report("la nuit")
				return true
	return false


func _report(what: String) -> void:
	var tr: TrafficManager = main.traffic
	var moving := 0
	var vsum := 0.0
	var waiting := 0
	for c in tr.cars:
		if c.v > 1.0:
			moving += 1
		else:
			waiting += 1
		vsum += c.v
	var states := {}
	var kinds := {}
	var stuck := 0
	for c in tr.cars:
		if c.wait > 20.0:
			stuck += 1
			var e: Dictionary = tr.graph.edges[c.ei]
			var n: int = tr.graph.end_node(c.ei, c.dir)
			var lk = tr.locks.get(n)
			var lkd := -1.0
			if lk != null and is_instance_valid(lk):
				lkd = lk.global_position.distance_to(tr.graph.nodes[n])
			var dp: float = c.global_position.distance_to(main.player.global_position)
			var lead := 9999.0
			for o in tr.cars:
				if o != c and o.global_position.distance_to(c.global_position) < lead:
					lead = o.global_position.distance_to(c.global_position)
			print("    BLOQUE ", c.def.get("id"), " kind=", e["kind"], " rank=", e["rank"], " noeud_rank=", tr.graph.node_rank[n], " rem=", snappedf(e["len"] - c.s, 0.1), " next=", c.next_ei, " verrou=", lk != null, " (", snappedf(lkd, 0.1), " m, lui-meme=", lk == c, ") joueur a ", snappedf(dp, 0.1), " m, voisin a ", snappedf(lead, 0.1), " stopped_at=", c.stopped_at, " bus=", c.is_bus)
	for rid in main.peds.peds:
		var p: Pedestrian = main.peds.peds[rid]
		states[p.state] = int(states.get(p.state, 0)) + 1
		kinds[p.act_kind] = int(kinds.get(p.act_kind, 0)) + 1
	print("   activites: ", kinds, "  vehicules bloques >20 s: ", stuck)
	print("[", what, "] ", Life.clock_text(), " | habitants affiches: ", main.peds.peds.size(), " ", states,
		" | circulation: ", tr.cars.size(), " (", moving, " roulent, ", waiting, " arretes, moy ", snappedf(vsum / maxf(tr.cars.size(), 1) * 3.6, 0.1), " km/h)",
		" | garees: ", main._parked.size(), " | verrous carrefours: ", tr.locks.size(), " | fps ", Engine.get_frames_per_second())

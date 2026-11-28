extends Node
## Test des discussions cinematiques : on aborde un habitant, captures des plans, on accepte
## une quete si on en propose une ; puis un habitant vient nous aborder.

var main: Node
var out_dir := "user://"
var t := 0
var step := 0
var ped: Pedestrian
var shots := 0


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		out_dir = args[0]
	get_tree().root.size = Vector2i(1600, 900)
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)


func _process(_d: float) -> void:
	if not main.get("_started"):
		return
	t += 1
	var conv: Conversation = main.interaction
	match step:
		0:
			Life.time_min = floor(Life.time_min / 1440.0) * 1440.0 + 10.0 * 60.0
			Game.money = 50.0
			step = 1
			t = 0
		1:
			if t > 150 and main.peds.peds.size() > 0:
				var pl: Player = main.player
				var best_d := INF
				for rid in main.peds.peds:
					var p: Pedestrian = main.peds.peds[rid]
					if is_instance_valid(p) and not p.busy() and Life.residents[rid]["job"] != "gendarme":
						var d := p.global_position.distance_to(pl.global_position)
						if d < best_d:
							best_d = d
							ped = p
				if ped:
					# le joueur se place face a lui, du cote degage (pas dans un mur)
					var space := pl.get_world_3d().direct_space_state
					var head := ped.global_position + Vector3.UP * 1.5
					var spot := ped.global_position + Vector3(0, 0.2, 1.4)
					for k in 12:
						var dir := Vector3(sin(k * TAU / 12.0), 0, cos(k * TAU / 12.0))
						var q := PhysicsRayQueryParameters3D.create(head, head + dir * 4.5, 1 | 2)
						if space.intersect_ray(q).is_empty():
							spot = ped.global_position + dir * 1.5 + Vector3.UP * 0.2
							break
					pl.global_position = spot
					conv._asked.clear()
					step = 2
					t = 0
		2:
			if t == 5:
				conv.open(ped)
			if t > 5 and conv.active:
				if t % 45 == 0 and shots < 6:
					_save("discussion_%d.png" % shots)
					shots += 1
					print("  sous-titre : ", main.hud.subtitle.text)
				if conv._waiting_choice and t % 45 == 30:
					print("  choix : ", main.hud.choices_label.text)
					conv.choose(0)
				elif t % 45 == 40:
					conv.skip()
			elif t > 10:
				print("quete : ", conv.side_text(), " cible ", conv.side_target())
				step = 3
				t = 0
		3:
			# un habitant vient nous aborder
			conv._approach_cd = 0.0
			if conv._approacher:
				print("abordage par ", Life.full_name(conv._approacher.rid))
				step = 4
				t = 0
			elif t > 300:
				print("personne n'est venu")
				get_tree().quit()
		4:
			if conv.active and t % 50 == 0:
				print("  sous-titre : ", main.hud.subtitle.text)
				if shots < 8:
					_save("abordage_%d.png" % shots)
					shots += 1
				if conv._waiting_choice:
					conv.choose(1)
				else:
					conv.skip()
			if t > 1500 or (t > 100 and not conv.active and conv._approacher == null):
				print("fin, argent ", Game.money)
				get_tree().quit()


func _save(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name))

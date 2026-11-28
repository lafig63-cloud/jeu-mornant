extends Node
## Test survie / violence / mini-carte : coup de poing jusqu'a la mort d'un habitant, mort du
## joueur et reapparition, captures du HUD.

var main: Node
var out_dir := "user://"
var t := 0
var step := 0
var victim: Pedestrian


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
	match step:
		0:
			Life.time_min = floor(Life.time_min / 1440.0) * 1440.0 + 11.0 * 60.0
			Game.money = 100.0
			step = 1
			t = 0
		1:
			if t == 200:
				_save("hud_minimap.png")
				print("habitants affiches : ", main.peds.peds.size())
			if t > 200 and main.peds.peds.size() > 0:
				for rid in main.peds.peds:
					var p: Pedestrian = main.peds.peds[rid]
					if is_instance_valid(p) and p.state != "dead" and Life.residents[rid]["job"] != "gendarme":
						victim = p
						break
				if victim:
					victim.stand(30.0)
					var pl: Player = main.player
					pl.global_position = victim.global_position + Vector3(0, 0.3, 1.0)
					pl.model.rotation.y = 0.0
					step = 2
					t = 0
		2:
			if t % 20 == 0 and is_instance_valid(victim) and victim.state != "dead":
				var pl: Player = main.player
				pl.global_position = victim.global_position + Vector3(0, 0.3, 1.0)
				main.survival._punch_cd = 0.0
				main.survival.punch()
				print("coup : pv habitant = %.0f, etat = %s" % [victim.hp, victim.state])
			if is_instance_valid(victim) and victim.state == "dead":
				print("habitant mort : ", Life.full_name(victim.rid), " ; recherche = ", main.survival.wanted, " ; mort memorise = ", Life.is_dead(victim.rid))
				step = 3
				t = 0
			elif t > 400:
				print("ECHEC : l'habitant n'est pas mort (etat %s, pv %.0f)" % [victim.state, victim.hp])
				step = 3
				t = 0
		3:
			if t == 30:
				_save("apres_bagarre.png")
				Game.health = 5.0
				main.survival.wanted = 0
				main.survival.damage(20.0, "chute")
				print("joueur mort : ", main.survival.dead)
			if t == 60:
				_save("mort.png")
			if t == 420:
				print("reapparition : mort=%s pv=%.0f argent=%.0f position=%s" % [main.survival.dead, Game.health, Game.money, main.player.global_position])
				Game.hunger = 60.0
				Game.items["baguette"] = 1
				main.survival.eat()
				print("apres baguette : faim=%.0f" % Game.hunger)
				main.survival._on_poi({"category": "sport", "name": "test"})
				print("apres sport : endurance max=%.0f force=%.2f" % [Game.max_stamina, Game.strength])
			if t == 480:
				_save("reapparition.png")
				main.hud.toggle_map()
			if t == 520:
				_save("grande_carte.png")
				get_tree().quit()


func _save(name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(out_dir.path_join(name))
	print("capture ", name)

class_name HUD
extends CanvasLayer
## Interface : mini-carte, nom de la rue et de la commune, compteur, aide, credits,
## objectif de quete, messages et boite de dialogue des PNJ.

var minimap: MinimapView
var legend_label: Label
var stat_bars: StatBars
var wanted_label: Label
var death_panel: Control
var death_title: Label
var death_text: Label
var damage_rect: ColorRect
var _damage_a := 0.0
var bigmap: MinimapView
var street_label: Label
var town_label: Label
var speed_label: Label
var hint_label: Label
var help_panel: PanelContainer
var pause_panel: PanelContainer
var loading_label: Label
var objective_label: Label
var toast_label: Label
var dialogue_panel: PanelContainer
var dialogue_name: Label
var dialogue_text: RichTextLabel
var clock_label: Label
var money_label: Label
var _toast_time := 0.0
# mode cinematique (discussions) : bandes noires, sous-titres, choix
var cine_top: ColorRect
var cine_bottom: ColorRect
var subtitle: RichTextLabel
var choices_label: RichTextLabel
var cinematic := false
var _cine_k := 0.0
var _hidden_by_cine: Array = []
var credits_text := ""

const HELP := """[b]Commandes[/b]  (clavier AZERTY ou QWERTY)
Z Q S D / fleches : se deplacer / conduire
Souris : tourner la camera   Molette : zoom
Maj : courir      Espace : sauter / frein a main
E ou F : parler a un habitant, entrer / acheter dans un lieu, monter / descendre, voler un vehicule
Discussion : E ou Espace pour passer une replique, 1 / 2 pour choisir (accepter, refuser...)
Clic gauche ou C : coup de poing      G : manger (pain, repas...)
R : remettre le vehicule sur ses roues
Tab : grande carte (molette : zoom)      F1 : afficher/masquer l'aide
F2 : qualite graphique (Sans echec / Basse / Moyenne / Haute)
Echap : pause et credits"""


func _ready() -> void:
	layer = 10
	process_mode = Node.PROCESS_MODE_ALWAYS
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	minimap = MinimapView.new()
	minimap.custom_minimum_size = Vector2(240, 240)
	minimap.size = Vector2(240, 240)
	minimap.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	minimap.position = Vector2(20, -260)
	minimap.anchor_top = 1.0
	minimap.anchor_bottom = 1.0
	minimap.offset_top = -260
	minimap.offset_bottom = -20
	minimap.offset_left = 20
	minimap.offset_right = 260
	root.add_child(minimap)
	# barres de vie / endurance / faim, juste au-dessus de la mini-carte
	stat_bars = StatBars.new()
	stat_bars.anchor_top = 1.0
	stat_bars.anchor_bottom = 1.0
	stat_bars.offset_left = 20
	stat_bars.offset_right = 260
	stat_bars.offset_top = -318
	stat_bars.offset_bottom = -264
	root.add_child(stat_bars)
	# voile rouge quand on prend un coup
	damage_rect = ColorRect.new()
	damage_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	damage_rect.color = Color(0.8, 0.0, 0.0, 0.0)
	damage_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(damage_rect)
	# ecran de mort / arrestation
	death_panel = Control.new()
	death_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	death_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_panel.visible = false
	var veil := ColorRect.new()
	veil.set_anchors_preset(Control.PRESET_FULL_RECT)
	veil.color = Color(0, 0, 0, 0.55)
	veil.mouse_filter = Control.MOUSE_FILTER_IGNORE
	death_panel.add_child(veil)
	death_title = Label.new()
	death_title.set_anchors_preset(Control.PRESET_CENTER)
	death_title.offset_left = -400
	death_title.offset_right = 400
	death_title.offset_top = -90
	death_title.offset_bottom = 0
	death_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	death_title.add_theme_font_size_override("font_size", 72)
	death_title.add_theme_color_override("font_color", Color(0.9, 0.15, 0.1))
	death_title.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	death_title.add_theme_constant_override("outline_size", 12)
	death_panel.add_child(death_title)
	death_text = Label.new()
	death_text.set_anchors_preset(Control.PRESET_CENTER)
	death_text.offset_left = -400
	death_text.offset_right = 400
	death_text.offset_top = 10
	death_text.offset_bottom = 90
	death_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	death_text.add_theme_font_size_override("font_size", 24)
	death_panel.add_child(death_text)
	root.add_child(death_panel)
	# legende de la mini-carte : lettre -> nom du lieu, a droite de la carte
	legend_label = Label.new()
	legend_label.anchor_top = 1.0
	legend_label.anchor_bottom = 1.0
	legend_label.offset_left = 270
	legend_label.offset_right = 640
	legend_label.offset_top = -260
	legend_label.offset_bottom = -20
	legend_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	legend_label.add_theme_font_size_override("font_size", 15)
	legend_label.add_theme_color_override("font_color", Color(0.93, 0.93, 0.93))
	legend_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	legend_label.add_theme_constant_override("outline_size", 5)
	legend_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(legend_label)

	bigmap = MinimapView.new()
	bigmap.full_map = true
	bigmap.set_anchors_preset(Control.PRESET_FULL_RECT)
	bigmap.offset_left = 80
	bigmap.offset_right = -80
	bigmap.offset_top = 60
	bigmap.offset_bottom = -60
	bigmap.visible = false
	bigmap.process_mode = Node.PROCESS_MODE_ALWAYS
	root.add_child(bigmap)

	town_label = _label(root, 26, Vector2(24, 18))
	street_label = _label(root, 20, Vector2(24, 54))
	speed_label = _label(root, 34, Vector2(0, 0))
	speed_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	speed_label.anchor_left = 1.0
	speed_label.anchor_top = 1.0
	speed_label.offset_left = -220
	speed_label.offset_top = -70
	speed_label.offset_right = -24
	speed_label.offset_bottom = -20
	speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	hint_label = _label(root, 18, Vector2(0, 0))
	hint_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	hint_label.anchor_left = 0.5
	hint_label.anchor_right = 0.5
	hint_label.anchor_top = 1.0
	hint_label.anchor_bottom = 1.0
	hint_label.offset_left = -300
	hint_label.offset_right = 300
	hint_label.offset_top = -110
	hint_label.offset_bottom = -80
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	help_panel = _panel(root, HELP)
	help_panel.anchor_left = 1.0
	help_panel.anchor_right = 1.0
	help_panel.offset_left = -430
	help_panel.offset_right = -20
	help_panel.offset_top = 116

	pause_panel = _panel(root, "")
	pause_panel.set_anchors_preset(Control.PRESET_CENTER)
	pause_panel.anchor_left = 0.5
	pause_panel.anchor_right = 0.5
	pause_panel.anchor_top = 0.5
	pause_panel.anchor_bottom = 0.5
	pause_panel.offset_left = -380
	pause_panel.offset_right = 380
	pause_panel.offset_top = -230
	pause_panel.offset_bottom = 230
	pause_panel.visible = false

	objective_label = _label(root, 20, Vector2(24, 86))
	objective_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.3))

	clock_label = _label(root, 24, Vector2.ZERO)
	clock_label.anchor_left = 1.0
	clock_label.anchor_right = 1.0
	clock_label.offset_left = -330
	clock_label.offset_right = -24
	clock_label.offset_top = 18
	clock_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	money_label = _label(root, 20, Vector2.ZERO)
	money_label.anchor_left = 1.0
	money_label.anchor_right = 1.0
	money_label.offset_left = -330
	money_label.offset_right = -24
	money_label.offset_top = 50
	money_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	money_label.add_theme_color_override("font_color", Color(0.7, 1.0, 0.7))
	wanted_label = _label(root, 30, Vector2.ZERO)
	wanted_label.anchor_left = 1.0
	wanted_label.anchor_right = 1.0
	wanted_label.offset_left = -330
	wanted_label.offset_right = -24
	wanted_label.offset_top = 76
	wanted_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	wanted_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.2))

	toast_label = _label(root, 24, Vector2.ZERO)
	toast_label.anchor_left = 0.5
	toast_label.anchor_right = 0.5
	toast_label.offset_left = -400
	toast_label.offset_right = 400
	toast_label.offset_top = 120
	toast_label.offset_bottom = 160
	toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	dialogue_panel = PanelContainer.new()
	var dsb := StyleBoxFlat.new()
	dsb.bg_color = Color(0.05, 0.05, 0.08, 0.82)
	dsb.set_corner_radius_all(10)
	dsb.set_content_margin_all(18)
	dialogue_panel.add_theme_stylebox_override("panel", dsb)
	dialogue_panel.anchor_left = 0.5
	dialogue_panel.anchor_right = 0.5
	dialogue_panel.anchor_top = 1.0
	dialogue_panel.anchor_bottom = 1.0
	dialogue_panel.offset_left = -520
	dialogue_panel.offset_right = 520
	dialogue_panel.offset_top = -270
	dialogue_panel.offset_bottom = -130
	dialogue_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dialogue_panel.add_child(vb)
	dialogue_name = Label.new()
	dialogue_name.add_theme_font_size_override("font_size", 22)
	dialogue_name.add_theme_color_override("font_color", Color(1.0, 0.86, 0.3))
	vb.add_child(dialogue_name)
	dialogue_text = RichTextLabel.new()
	dialogue_text.bbcode_enabled = true
	dialogue_text.fit_content = true
	dialogue_text.add_theme_font_size_override("normal_font_size", 20)
	dialogue_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_child(dialogue_text)
	dialogue_panel.visible = false
	root.add_child(dialogue_panel)

	cine_top = ColorRect.new()
	cine_top.color = Color.BLACK
	cine_top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	cine_top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(cine_top)
	cine_bottom = ColorRect.new()
	cine_bottom.color = Color.BLACK
	cine_bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	cine_bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(cine_bottom)
	cine_top.visible = false
	cine_bottom.visible = false
	subtitle = RichTextLabel.new()
	subtitle.bbcode_enabled = true
	subtitle.fit_content = true
	subtitle.scroll_active = false
	subtitle.anchor_left = 0.5
	subtitle.anchor_right = 0.5
	subtitle.anchor_top = 1.0
	subtitle.anchor_bottom = 1.0
	subtitle.offset_left = -560
	subtitle.offset_right = 560
	subtitle.offset_top = -190
	subtitle.offset_bottom = -110
	subtitle.add_theme_font_size_override("normal_font_size", 24)
	subtitle.add_theme_font_size_override("bold_font_size", 24)
	subtitle.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	subtitle.add_theme_constant_override("outline_size", 7)
	subtitle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	subtitle.visible = false
	root.add_child(subtitle)
	choices_label = RichTextLabel.new()
	choices_label.bbcode_enabled = true
	choices_label.fit_content = true
	choices_label.scroll_active = false
	choices_label.anchor_left = 0.5
	choices_label.anchor_right = 0.5
	choices_label.anchor_top = 1.0
	choices_label.anchor_bottom = 1.0
	choices_label.offset_left = -560
	choices_label.offset_right = 560
	choices_label.offset_top = -95
	choices_label.offset_bottom = -20
	choices_label.add_theme_font_size_override("normal_font_size", 20)
	choices_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	choices_label.add_theme_constant_override("outline_size", 6)
	choices_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	choices_label.visible = false
	root.add_child(choices_label)

	Game.message.connect(show_toast)

	loading_label = _label(root, 30, Vector2.ZERO)
	loading_label.set_anchors_preset(Control.PRESET_FULL_RECT)
	loading_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	loading_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	loading_label.text = "Chargement de la carte..."


func _label(parent: Control, size_px: int, pos: Vector2) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", Color.WHITE)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("outline_size", 6)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


func _panel(parent: Control, bbcode: String) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.6)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(14)
	p.add_theme_stylebox_override("panel", sb)
	var t := RichTextLabel.new()
	t.bbcode_enabled = true
	t.fit_content = true
	t.custom_minimum_size = Vector2(380, 0)
	t.text = bbcode
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(t)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(p)
	return p


func setup(map_tex: Texture2D, landcover_rect: Array, attribution: Array) -> void:
	minimap.setup(map_tex, landcover_rect)
	bigmap.setup(map_tex, landcover_rect)
	credits_text = "\n".join(attribution)
	minimap.credit = "(c) OpenStreetMap"
	var txt := "[center][b]PAUSE[/b][/center]\n\n" + HELP + "\n\n[b]Credits des donnees[/b]\n"
	for a in attribution:
		txt += "- " + str(a) + "\n"
	txt += "\n[center]Cliquez ou appuyez sur Echap pour reprendre[/center]"
	(pause_panel.get_child(0) as RichTextLabel).text = txt
	(pause_panel.get_child(0) as RichTextLabel).custom_minimum_size = Vector2(730, 0)
	loading_label.visible = false


func update_state(pos: Vector3, heading: float, town: String, street: String, speed_kmh: float, in_car: bool) -> void:
	minimap.player_pos = pos
	minimap.heading = heading
	minimap.zoom_m = lerpf(minimap.zoom_m, 230.0 + clampf(speed_kmh * 4.0, 0.0, 450.0), 0.05)
	minimap.queue_redraw()
	var lines: Array[String] = []
	for it in minimap.legend:
		lines.append("%s  %s  (%s)" % [it[0], it[1], it[2]])
	legend_label.text = "\n".join(lines)
	if bigmap.visible:
		bigmap.player_pos = pos
		bigmap.heading = heading
		bigmap.queue_redraw()
	town_label.text = town
	street_label.text = street
	speed_label.text = ("%d km/h" % roundi(speed_kmh)) if in_car else ""


## Objectif de quete (texte jaune sous le nom de la rue) et cible sur les cartes
func set_objective(text: String, target: Vector3) -> void:
	objective_label.text = ("> " + text) if text != "" else ""
	minimap.target = target
	bigmap.target = target


func set_pois(pois: Array) -> void:
	minimap.pois = pois
	bigmap.pois = pois


func show_toast(text: String) -> void:
	toast_label.text = text
	toast_label.modulate.a = 1.0
	_toast_time = 4.0


func show_dialogue(speaker: String, line: String, raw := false) -> void:
	dialogue_panel.visible = true
	dialogue_name.text = speaker
	if raw:
		dialogue_text.text = line
	else:
		dialogue_text.text = line + "\n[right][color=#aaaaaa][font_size=14]E pour continuer[/font_size][/color][/right]"


func set_clock(text: String, money: float) -> void:
	clock_label.text = text
	money_label.text = "%.2f EUR" % money


func hide_dialogue() -> void:
	dialogue_panel.visible = false


func _process(delta: float) -> void:
	# bandes noires du mode cinematique (glissent depuis les bords)
	var want := 1.0 if cinematic else 0.0
	if _cine_k != want:
		_cine_k = move_toward(_cine_k, want, delta * 2.5)
		var h := get_viewport().get_visible_rect().size.y * 0.11 * (_cine_k * _cine_k * (3.0 - 2.0 * _cine_k))
		cine_top.offset_bottom = h
		cine_bottom.offset_top = -h
		cine_top.visible = _cine_k > 0.0
		cine_bottom.visible = _cine_k > 0.0
	if _toast_time > 0.0:
		_toast_time -= delta
		toast_label.modulate.a = clampf(_toast_time, 0.0, 1.0)
	if _damage_a > 0.0:
		_damage_a = maxf(_damage_a - delta * 0.9, 0.0)
		damage_rect.color.a = _damage_a


## Mode cinematique : bandes noires, interface masquee (mini-carte, barres, aide...)
func set_cinematic(on: bool) -> void:
	if on == cinematic:
		return
	cinematic = on
	if on:
		_hidden_by_cine.clear()
		for c: CanvasItem in [minimap, legend_label, stat_bars, help_panel, hint_label, objective_label, street_label,
				town_label, speed_label, wanted_label, dialogue_panel]:
			if c and c.visible:
				_hidden_by_cine.append(c)
				c.visible = false
	else:
		for c: CanvasItem in _hidden_by_cine:
			if is_instance_valid(c):
				c.visible = true
		_hidden_by_cine.clear()
		subtitle.visible = false
		choices_label.visible = false


## Sous-titre facon film : nom du personnage en couleur, puis sa replique
func show_subtitle(speaker: String, text: String, col := Color(1.0, 0.86, 0.3)) -> void:
	subtitle.visible = true
	subtitle.text = "[center][color=#%s][b]%s[/b][/color]  %s[/center]" % [col.to_html(false), speaker, text]


func show_choices(opts: Array) -> void:
	if opts.is_empty():
		choices_label.visible = false
		return
	var line := ""
	for i in opts.size():
		line += "[color=#ffd84a][b]%d[/b][/color] %s      " % [i + 1, opts[i]]
	choices_label.text = "[center]" + line + "[/center]"
	choices_label.visible = true


func toggle_help() -> void:
	help_panel.visible = not help_panel.visible


func toggle_map() -> void:
	bigmap.visible = not bigmap.visible
	if bigmap.visible:
		bigmap.full_center = Vector2.INF
		bigmap.player_pos = minimap.player_pos
		bigmap.heading = minimap.heading
		bigmap.queue_redraw()
	minimap.visible = not bigmap.visible
	legend_label.visible = not bigmap.visible
	stat_bars.visible = not bigmap.visible
	if bigmap.visible:
		help_panel.visible = false


func set_paused(on: bool) -> void:
	pause_panel.visible = on


# ------------------------------------------------------------------ survie
func flash_damage() -> void:
	_damage_a = 0.45


func show_death(title: String, text: String) -> void:
	death_title.text = title
	death_text.text = text
	death_panel.visible = true


func hide_death() -> void:
	death_panel.visible = false


func set_wanted(n: int) -> void:
	wanted_label.text = "★".repeat(n) + "☆".repeat(3 - n) if n > 0 else ""

extends Node
## Singleton "Settings" (autoload) : qualite graphique et mode sans echec.
##
## 4 niveaux, choisis avec F2 pendant la partie (le choix est garde pour la prochaine fois) :
##   0 Sans echec  1 Basse (par defaut)  2 Moyenne  3 Haute
## Mode sans echec automatique : si le jeu a ete coupe pendant le chargement la fois
## precedente (gel, plantage), il redemarre tout seul au niveau 0.
## On peut aussi le forcer : lancer le jeu avec l'argument  -- --sans-echec

signal changed

const FILE := "user://reglages.cfg"
const LOADING_FLAG := "user://chargement_en_cours.flag"
const NAMES := ["Sans echec", "Basse", "Moyenne", "Haute"]

## load / unload : rayon de chargement des tuiles de carte (m)
## collide : rayon autour du joueur ou les collisions sont creees (m)
## detail : distance d'affichage des clotures, haies, petits objets (m)
## prop_range : facteur sur la distance d'affichage des arbres et du mobilier
## density : part des arbres / arbustes / vignes affiches (0..1)
## budget_ms : temps maximum consacre au chargement a chaque image
const PRESETS := [
	{"load": 600.0, "unload": 850.0, "collide": 450.0, "detail": 140.0, "prop_range": 0.3, "density": 0.3,
	 "shadows": false, "shadow_dist": 0.0, "shadow_size": 1024, "splits": 1, "msaa": 0, "fxaa": false,
	 "scale": 0.6, "fps": 30, "glow": false, "budget_ms": 2.0},
	{"load": 800.0, "unload": 1050.0, "collide": 450.0, "detail": 220.0, "prop_range": 0.45, "density": 0.5,
	 "shadows": true, "shadow_dist": 60.0, "shadow_size": 2048, "splits": 2, "msaa": 0, "fxaa": false,
	 "scale": 0.8, "fps": 60, "glow": false, "budget_ms": 3.0},
	{"load": 1050.0, "unload": 1350.0, "collide": 600.0, "detail": 380.0, "prop_range": 0.7, "density": 0.8,
	 "shadows": true, "shadow_dist": 140.0, "shadow_size": 2048, "splits": 4, "msaa": 0, "fxaa": true,
	 "scale": 1.0, "fps": 60, "glow": true, "budget_ms": 4.0},
	{"load": 1300.0, "unload": 1700.0, "collide": 600.0, "detail": 650.0, "prop_range": 1.0, "density": 1.0,
	 "shadows": true, "shadow_dist": 300.0, "shadow_size": 4096, "splits": 4, "msaa": 2, "fxaa": false,
	 "scale": 1.0, "fps": 0, "glow": true, "budget_ms": 6.0},
]

var level := 1
var safe_mode_reason := ""
## renseignes par main.gd pour pouvoir appliquer les reglages
var sun: DirectionalLight3D
var environment: Environment


func _ready() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(FILE) == OK:
		level = clampi(int(cfg.get_value("graphismes", "qualite", 1)), 0, PRESETS.size() - 1)
	if FileAccess.file_exists(LOADING_FLAG):
		level = 0
		safe_mode_reason = "Le jeu a ete coupe pendant le chargement la derniere fois : mode sans echec active (F2 pour changer)."
	if OS.get_cmdline_user_args().has("--sans-echec"):
		level = 0
		safe_mode_reason = "Mode sans echec (F2 pour changer)."
	# drapeau "chargement en cours" : efface quand la carte est chargee et que le jeu tourne bien
	var f := FileAccess.open(LOADING_FLAG, FileAccess.WRITE)
	if f:
		f.store_string("1")


func p() -> Dictionary:
	return PRESETS[level]


func level_name() -> String:
	return NAMES[level]


## A appeler une fois la carte chargee et quelques secondes de jeu fluide
func loading_ok() -> void:
	if FileAccess.file_exists(LOADING_FLAG):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LOADING_FLAG))


func cycle() -> void:
	set_level((level + 1) % PRESETS.size())


func set_level(l: int) -> void:
	level = clampi(l, 0, PRESETS.size() - 1)
	var cfg := ConfigFile.new()
	cfg.set_value("graphismes", "qualite", level)
	cfg.save(FILE)
	apply()
	changed.emit()


func apply() -> void:
	var q := p()
	Engine.max_fps = int(q["fps"])
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	var vp := get_tree().root
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR if float(q["scale"]) < 0.7 else Viewport.SCALING_3D_MODE_FSR
	vp.scaling_3d_scale = float(q["scale"])
	vp.msaa_3d = Viewport.MSAA_2X if int(q["msaa"]) == 2 else Viewport.MSAA_DISABLED
	vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if q["fxaa"] else Viewport.SCREEN_SPACE_AA_DISABLED
	RenderingServer.directional_shadow_atlas_set_size(int(q["shadow_size"]), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(
		RenderingServer.SHADOW_QUALITY_SOFT_LOW if level >= 2 else RenderingServer.SHADOW_QUALITY_HARD)
	if sun:
		sun.shadow_enabled = q["shadows"]
		sun.directional_shadow_max_distance = float(q["shadow_dist"])
		match int(q["splits"]):
			1:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			2:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
			_:
				sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	if environment:
		environment.glow_enabled = q["glow"]
		# brouillard un peu plus dense quand on charge moins loin, pour cacher le bord
		environment.fog_density = 0.00018 * 1300.0 / float(q["load"])

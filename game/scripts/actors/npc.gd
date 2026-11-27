class_name NPC
extends StaticBody3D
## Personnage non joueur. Se tourne vers le joueur quand il approche ; E pour lui parler.
## Les PNJ sont decrits dans res://quests/pnj.json (voir quests/LISEZMOI-QUETES.md).

var npc_id := ""
var display_name := ""
## dialogues : {"default": [...], "<quete>:<etape>": [...]}
var dialogue := {}
var talk_radius := 2.6

var _model: Humanoid
var _label: Label3D


func setup(data: Dictionary) -> void:
	npc_id = data.get("id", "pnj")
	display_name = data.get("name", npc_id)
	dialogue = data.get("dialogue", {})
	var colors := {}
	for k in ["skin", "shirt", "pants", "hair"]:
		if data.get("colors", {}).has(k):
			colors[k] = Color(data["colors"][k])
	_model = Humanoid.new(colors)


func _ready() -> void:
	collision_layer = 2
	collision_mask = 0
	var cs := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.3
	cap.height = 1.8
	cs.shape = cap
	cs.position.y = 0.9
	add_child(cs)
	if _model == null:
		_model = Humanoid.new()
	add_child(_model)
	_label = Label3D.new()
	_label.text = display_name
	_label.position = Vector3(0, 2.2, 0)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 48
	_label.pixel_size = 0.005
	_label.outline_size = 12
	_label.visible = false
	add_child(_label)


func _process(delta: float) -> void:
	var p := Game.player
	if p == null or not is_instance_valid(p):
		return
	var to := p.global_position - global_position
	var d := Vector2(to.x, to.z).length()
	_label.visible = d < 12.0
	if d < 8.0:
		var yaw := atan2(-to.x, -to.z)
		_model.rotation.y = lerp_angle(_model.rotation.y, yaw, 1.0 - exp(-delta * 5.0))
	_model.animate(delta, 0.0)


## Repliques adaptees a la quete en cours (cle "<quete>:<etape>"), sinon "default".
func lines_for(quest_key: String) -> Array:
	if quest_key != "" and dialogue.has(quest_key):
		return dialogue[quest_key]
	return dialogue.get("default", ["..."])

class_name Humanoid
extends Node3D
## Silhouette de personnage simple (joueur et PNJ). Couleurs reglables, animation de marche.

var skin := Color(0.93, 0.76, 0.62)
var shirt := Color(0.15, 0.35, 0.65)
var pants := Color(0.15, 0.17, 0.25)
var hair := Color(0.2, 0.13, 0.08)

var _legs: Array[Node3D] = []
var _arms: Array[Node3D] = []
var _phase := 0.0


func _init(colors := {}) -> void:
	skin = colors.get("skin", skin)
	shirt = colors.get("shirt", shirt)
	pants = colors.get("pants", pants)
	hair = colors.get("hair", hair)


func _ready() -> void:
	var m_skin := _mat(skin)
	var m_shirt := _mat(shirt)
	var m_pants := _mat(pants)
	var m_shoes := _mat(Color(0.1, 0.1, 0.1))
	var torso := CapsuleMesh.new()
	torso.radius = 0.24
	torso.height = 0.75
	_part(torso, Vector3(0, 1.25, 0), m_shirt, self)
	var head := SphereMesh.new()
	head.radius = 0.14
	head.height = 0.3
	_part(head, Vector3(0, 1.77, 0), m_skin, self)
	var hr := SphereMesh.new()
	hr.radius = 0.145
	hr.height = 0.18
	_part(hr, Vector3(0, 1.85, 0.02), _mat(hair), self)
	for side in [-1.0, 1.0]:
		var hip := Node3D.new()
		hip.position = Vector3(0.11 * side, 0.92, 0)
		add_child(hip)
		var leg := BoxMesh.new()
		leg.size = Vector3(0.15, 0.85, 0.17)
		_part(leg, Vector3(0, -0.43, 0), m_pants, hip)
		var shoe := BoxMesh.new()
		shoe.size = Vector3(0.15, 0.08, 0.28)
		_part(shoe, Vector3(0, -0.86, -0.05), m_shoes, hip)
		_legs.append(hip)
		var shoulder := Node3D.new()
		shoulder.position = Vector3(0.31 * side, 1.5, 0)
		add_child(shoulder)
		var arm := BoxMesh.new()
		arm.size = Vector3(0.11, 0.62, 0.12)
		_part(arm, Vector3(0, -0.3, 0), m_shirt, shoulder)
		var hand := SphereMesh.new()
		hand.radius = 0.06
		hand.height = 0.12
		_part(hand, Vector3(0, -0.64, 0), m_skin, shoulder)
		_arms.append(shoulder)


func _mat(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.9
	return m


func _part(mesh: Mesh, pos: Vector3, mat: Material, parent: Node3D) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)


## speed en m/s ; airborne = en l'air
func animate(delta: float, speed: float, airborne := false) -> void:
	if _legs.is_empty():
		return
	_phase += speed * delta * 2.2
	var swing := sin(_phase) * clampf(speed / 4.0, 0.0, 1.0) * 0.7
	if airborne:
		swing = 0.35
	_legs[0].rotation.x = swing
	_legs[1].rotation.x = -swing
	_arms[0].rotation.x = -swing * 0.8
	_arms[1].rotation.x = swing * 0.8

class_name TrafficVehicle
extends AnimatableBody3D
## Vehicule de la circulation (conduit par l'ordinateur, voir traffic.gd). Il suit les routes sans
## physique (plus leger) ; s'il est vole ou percute, il devient un vehicule physique (Car).

var def := {}
var color := Color.WHITE
var model: VehicleModel
var length := 4.2
var width := 1.8
# position sur le reseau
var ei := -1
var dir := 1
var s := 0.0
var v := 0.0
var lane := 0.0
var lane_vis := 0.0
var next_ei := -1
var next_dir := 1
# conduite
var factor := 1.0
var reckless := false
var ignore_rule := false
var wait := 0.0
var stopped_at := -1
var stop_hold := 0.0
var lock_node := -1
var honk_t := 0.0
var driver := -1
var dead := false
# bus
var is_bus := false
var route_i := 0
var stop_t := 0.0
var stop_done := -1
# affichage
var yaw_vis := 0.0
var yoff := 0.0
var yoff_vis := 0.0


func setup(d: Dictionary, c: Color) -> void:
	def = d
	color = c
	var dims: Array = d.get("dims", [4.2, 1.8, 1.5])
	length = float(dims[0])
	width = float(dims[1])


func _ready() -> void:
	collision_layer = 2
	collision_mask = 0
	sync_to_physics = false
	var dims: Array = def.get("dims", [4.2, 1.8, 1.5])
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var h := float(dims[2])
	box.size = Vector3(width * 0.95, h * 0.8, length * 0.97)
	col.shape = box
	col.position = Vector3(0, h * 0.5, 0)
	add_child(col)
	model = VehicleModel.new(def, color)
	add_child(model)
	if def.get("livree", "") == "gendarmerie":
		model.set_beacons(false)


func display_name() -> String:
	return String(def.get("nom", "Vehicule"))

class_name StatBars
extends Control
## Barres de vie, d'endurance et de faim (sous la mini-carte, facon GTA).

const BARS := [["VIE", Color(0.25, 0.8, 0.3)], ["ENDURANCE", Color(0.3, 0.7, 1.0)], ["FAIM", Color(1.0, 0.62, 0.15)]]


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _process(_d: float) -> void:
	queue_redraw()


func _draw() -> void:
	var vals := [Game.health / Game.max_health, Game.stamina / 200.0, Game.hunger / 100.0]
	var caps := [1.0, Game.max_stamina / 200.0, 1.0]
	var font := get_theme_default_font()
	var w := size.x
	var h := 7.0
	var gap := (size.y - h * 3.0) / 3.0
	for i in 3:
		var y := i * (h + gap) + gap
		var col: Color = BARS[i][1]
		if i == 0 and vals[0] < 0.3:
			col = Color(0.95, 0.2, 0.15) if int(Time.get_ticks_msec() / 300) % 2 == 0 else Color(0.6, 0.1, 0.08)
		draw_rect(Rect2(0, y, w, h), Color(0, 0, 0, 0.75))
		# partie "pas encore entrainee" de l'endurance : grisee
		draw_rect(Rect2(w * caps[i], y, w * (1.0 - caps[i]), h), Color(0.25, 0.25, 0.25, 0.8))
		draw_rect(Rect2(1, y + 1, maxf((w - 2) * clampf(vals[i], 0.0, 1.0), 0.0), h - 2), col)
		draw_string(font, Vector2(2, y - 1), BARS[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.85))

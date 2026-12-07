extends Control

const TEAL := Color("#9ddcd2")
const CREAM := Color("#ffda92")
const RED := Color("#ff806e")
const FLANK := Color("#ffd45d")
const COVER := Color("#a2e1da")
const INK := Color("#222e2f")
const BLAST := Color("#f3ae62")
const ALLY_ALERT := Color("#ff817d")

var ground := preload("res://ground_markers.gd").new()
var mission: Node3D
var screen_origin: Vector2
var screen_x: Vector2
var screen_y: Vector2
var screen_z: Vector2

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ground.name = "GroundMarkings"
	mission.add_child(ground)
	visibility_changed.connect(refresh_board)

func _project(point: Vector3) -> Vector2:
	return screen_origin + screen_x * point.x + screen_y * point.y + screen_z * point.z

func refresh_board() -> void:
	if not is_instance_valid(ground) or not ground.is_inside_tree() or mission.figures.size() != 6:
		return
	ground.visible = is_visible_in_tree() and mission.hud.modal_type.is_empty()
	if ground.visible:
		var choosing: bool = not mission.locked and mission.battle.side == "player"
		ground.update_board(mission, choosing, mission.shown_blast() if choosing else {})
	queue_redraw()

func _draw() -> void:
	if not is_instance_valid(mission) or mission.figures.size() != 6 or not ground.visible:
		return
	# The camera is orthographic. All world-space glyphs share the same four projections.
	screen_origin = mission.camera.unproject_position(Vector3.ZERO)
	screen_x = mission.camera.unproject_position(Vector3.RIGHT) - screen_origin
	screen_y = mission.camera.unproject_position(Vector3.UP) - screen_origin
	screen_z = mission.camera.unproject_position(Vector3.BACK) - screen_origin
	var choosing: bool = not mission.locked and mission.battle.side == "player"
	var blast: Dictionary = mission.shown_blast() if choosing else {}
	for unit: Dictionary in mission.battle.units:
		if mission.display_hp[unit.id] > 0:
			_draw_unit(unit, blast)
	if choosing:
		if mission.aim_mode == "shot":
			_draw_target(mission.aim_target, mission.aim_data)
		elif mission.aim_mode in ["", "carbine"] and not mission.hover_shot.is_empty():
			_draw_target(mission.hover_unit, mission.hover_shot)
		if mission.aim_mode in ["", "move"] and not mission.route.is_empty():
			for shot: Dictionary in mission.move_shots:
				var id: int = shot.target
				var position: Vector3 = mission.label_origin(id)
				var text := "%d%%" % shot.chance if shot.legal else String(shot.reason)
				_caption(_project(position + Vector3.UP * 1.78) - Vector2(0, 18),
					text, FLANK if shot.flanked else CREAM)
	if mission.result_time > 0 and mission.result_text != "":
		var at := _project(mission.world_cell(mission.result_cell) + Vector3.UP * 1.84)
		_caption(at - Vector2(0, 17), mission.result_text, mission.result_color)

func _draw_unit(unit: Dictionary, blast: Dictionary) -> void:
	var id: int = unit.id
	var selected: bool = id == mission.selected and mission.battle.side == "player"
	var endangered: bool = not blast.is_empty() and id in blast.units
	var hp_shown: int = mission.display_hp[id]
	var mark := _project(mission.label_origin(id) + Vector3.UP * 1.78)
	var tint := RED if unit.hostile else (CREAM if selected else TEAL)
	var left := mark - Vector2(11, 3)
	draw_rect(Rect2(left - Vector2(2, 2), Vector2(26, 8)), INK)
	var spacing: float = 22.0 / unit.max_hp
	for hp in unit.max_hp:
		draw_rect(Rect2(left.x + hp * spacing, left.y, spacing - 0.8, 4), tint if hp < hp_shown else Color("#68706a"))
	if unit.grenades > 0:
		_grenade_pip(mark + Vector2(18, -1), tint)
	if endangered:
		var words := "−%d" % blast.damage if unit.hostile else "Ally  −%d" % blast.damage
		_caption(mark - Vector2(0, 16), words, RED if unit.hostile else ALLY_ALERT)

func _grenade_pip(p: Vector2, tint: Color) -> void:
	draw_circle(p, 5.6, INK)
	draw_circle(p + Vector2(0, 0.6), 2.75, tint)
	draw_line(p + Vector2(-0.6,-2), p + Vector2(0,-4), tint, 1.7, true)
	draw_line(p + Vector2(0,-3.6), p + Vector2(2.6,-2.5), tint, 1.2, true)

func _draw_target(id: int, shot: Dictionary) -> void:
	if shot.is_empty() or id < 0 or mission.display_hp[id] <= 0:
		return
	var pos: Vector3 = mission.label_origin(id)
	var p := _project(pos + Vector3.UP * 0.99)
	var tint := FLANK if shot.flanked else RED
	var radius := clampf(screen_y.length() * 0.40, 9, 23)
	var size := radius * 0.42
	for offset: Vector2 in [Vector2(-1,-1), Vector2(1,-1), Vector2(1,1), Vector2(-1,1)]:
		var corner := p + offset * radius
		var bracket := PackedVector2Array([corner - Vector2(offset.x * size, 0), corner, corner - Vector2(0, offset.y * size)])
		draw_polyline(bracket, INK, 4.4, true)
		draw_polyline(bracket, tint, 2.1, true)
	var words := "%d%%  ·  %s" % [shot.chance, shot.reason] if shot.legal else String(shot.reason)
	_caption(_project(pos + Vector3.UP * 1.78) - Vector2(0, 16), words, tint)

func _caption(center: Vector2, words: String, tint: Color) -> void:
	var font := ThemeDB.fallback_font
	const FONT_SIZE := 13
	var width := ceilf(font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x)
	var box := Rect2(center.x - width * 0.5 - 6, center.y - 9, width + 12, 18)
	draw_rect(box, Color(INK, 0.97))
	draw_rect(Rect2(box.position, Vector2(2, box.size.y)), tint)
	draw_string(font, Vector2(box.position.x + 6, center.y + 4.5), words, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE, tint)

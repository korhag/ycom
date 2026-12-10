extends Node3D

const Battle := preload("res://battle.gd")
const Depot := preload("res://depot.gd")
const Figure := preload("res://figure.gd")
const Hud := preload("res://hud.gd")
const Overlay := preload("res://board_overlay.gd")
const TILE := 1.6
const JOG_SPEED := 2.9
const RUN_ACCELERATION := 10.0
const RUN_BRAKING := 8.5
const CREW_PACE: Array[float] = [1.04, 0.90, 0.98]
const OPENING_HEADINGS: Array[Vector3] = [
	Vector3(0.05, 0, -1), Vector3(0.36, 0, -1), Vector3(-0.48, 0, -1),
	Vector3(-0.20, 0, 1), Vector3(0.34, 0, 1), Vector3(-0.10, 0, 1),
]
const ANGLE := Vector3(0.76, 0.95, 1.34)
const INVALID := Vector2i(-99, -99)
const QUALITY_BALANCED := 0
const QUALITY_PERFORMANCE := 1
const QUALITY_NATIVE := 2
const QUALITY_LABELS := ["720p cap", "540p cap", "Native"]
const QUALITY_PREFERENCES := ["720p", "540p", "native"]
const RESOLUTION_KEY := "battlefield_resolution"
var battle := Battle.new()
var depot := Depot.new()
var hud := Hud.new()
var overlay := Overlay.new()
var camera := Camera3D.new()
var sun: DirectionalLight3D
var figures: Array = []
var display_hp: Array[int] = []
var gears: Array = [
	{"head":0,"helmet":0,"pack":0,"color":1},
	{"head":1,"helmet":0,"pack":2,"color":0},
	{"head":2,"helmet":2,"pack":1,"color":2}
]
var selected := 0
var locked := false
var quality := QUALITY_NATIVE
var focus := Vector3(10.4, 0.0, 7.1)
var zoom_goal := 17.8
var hover_panel := Battle.NO_EDGE
var aim_panel_edge := Battle.NO_EDGE
var hover_cell := INVALID
var hover_unit := -1
var aim_mode := ""
var equipment_hover := ""
var aim_target := -1
var aim_cell := INVALID
var aim_data := {}
var hover_shot := {}
var hover_blast := {}
var hover_screen := Vector2.INF
var result_cell := INVALID
var result_text := ""
var result_color := Color.WHITE
var result_time := 0.0
var feedback_color := Hud.PAPER
var canister := MeshInstance3D.new()
var route: Array = []
var move_costs: Dictionary = {}
var move_shots: Array = []
var dragging := false
var last_modal := ""
var feedback := ""
var feedback_time := 0.0
var check_mode := false
var preferences := ConfigFile.new()
var sfx := {}
var sound_player := AudioStreamPlayer.new()
var tracer := MeshInstance3D.new()

func world_cell(cell: Vector2i) -> Vector3:
	return world_point(Vector2(cell))

func world_point(p: Vector2) -> Vector3:
	return Vector3(p.x * TILE, 0, p.y * TILE)

func board_point(world: Vector3) -> Vector2:
	return Vector2(world.x, world.z) / TILE

func label_origin(id: int) -> Vector3:
	var figure: Figure = figures[id]
	var center := figure.chest_position()
	return Vector3(center.x, figure.position.y, center.z)

func _ready() -> void:
	check_mode = "--check-mission" in OS.get_cmdline_user_args()
	if not check_mode:
		_load_preferences()
	var afternoon := preload("res://late_afternoon.gd")
	var environment := WorldEnvironment.new()
	environment.environment = afternoon.sky(Color("#39464a"))
	add_child(environment)
	sun = afternoon.sun()
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 74
	add_child(sun)
	add_child(depot)
	depot.build(battle)
	add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = zoom_goal
	camera.near = 0.2
	camera.far = 108
	camera.current = true
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_spawn_figures()
	var cues := CanvasLayer.new()
	cues.layer = 0
	add_child(cues)
	overlay.mission = self
	cues.add_child(overlay)
	add_child(hud)
	hud.set_outfits(gears)
	hud.squad_chosen.connect(select_unit)
	hud.hostile_chosen.connect(_choose_list_target)
	hud.turn_ended.connect(end_turn)
	hud.action_requested.connect(_interface_action)
	hud.equipment_hovered.connect(_equipment_hovered)
	hud.gear_changed.connect(_change_gear)
	add_child(sound_player)
	sound_player.volume_db = -15
	_prepare_sounds()
	_prepare_tracer()
	_update_camera()
	get_window().size_changed.connect(_resize_battlefield)
	_set_quality(quality)
	_refresh()
	if check_mode:
		var verifier = load("res://mission_check.gd").new()
		add_child(verifier)
		verifier.call_deferred("run", self)

func _spawn_figures() -> void:
	for u in battle.units:
		var model := Figure.new()
		model.name = u.name
		model.character_id = u.id
		model.battlefield_detail = true
		add_child(model)
		var kit: Dictionary = gears[u.id] if not u.hostile else {"head":u.id-3,"helmet":[1,2,1][u.id-3],"pack":u.id-3,"color":2}
		model.configure(kit, u.hostile)
		model.position = world_cell(u.cell)
		model.face_direction(OPENING_HEADINGS[u.id])
		_set_terrain_stance(model, u.cell)
		model.footfall.connect(_sound.bind("step"))
		figures.append(model)
		display_hp.append(u.hp)

func _load_preferences() -> void:
	if preferences.load("user://crew.cfg") != OK:
		return
	var saved_choice := QUALITY_PREFERENCES.find(preferences.get_value("display", RESOLUTION_KEY, ""))
	if saved_choice >= 0:
		quality = saved_choice
	elif not preferences.has_section_key("display", RESOLUTION_KEY) and (
		preferences.get_value("display", "battlefield_quality", QUALITY_NATIVE) == QUALITY_PERFORMANCE
	):
		# The legacy 540p value was opt-in. The legacy 720p value could have been the default.
		quality = QUALITY_PERFORMANCE
	for i in 3:
		for k in gears[i]:
			gears[i][k] = clampi(int(preferences.get_value("crew_%d" % i, k, gears[i][k])), 0, 2)

func _save_preferences() -> void:
	if check_mode:
		return
	preferences.set_value("display", RESOLUTION_KEY, QUALITY_PREFERENCES[quality])
	for i in 3:
		for k in gears[i]:
			preferences.set_value("crew_%d" % i, k, gears[i][k])
	if preferences.save("user://crew.cfg") != OK:
		_announce("Your outfit is active for this session. Settings could not be saved.")

static func battlefield_scale(window_pixels: Vector2i, quality_mode: int) -> float:
	if quality_mode == QUALITY_NATIVE or window_pixels.x <= 0 or window_pixels.y <= 0:
		return 1.0
	var limit := Vector2(960, 540) if quality_mode == QUALITY_PERFORMANCE else Vector2(1280, 720)
	return minf(1.0, minf(limit.x / window_pixels.x, limit.y / window_pixels.y))

func battlefield_render_size() -> Vector2i:
	var scaled := Vector2(get_window().size) * get_viewport().scaling_3d_scale
	return Vector2i(scaled).clamp(Vector2i.ONE, Vector2i(16384, 16384))

func _resize_battlefield() -> void:
	get_viewport().scaling_3d_scale = battlefield_scale(get_window().size, quality)
	if hud.modal_type == "menu":
		hud.set_quality(QUALITY_LABELS[quality], battlefield_render_size())

func _set_quality(value: int) -> void:
	quality = value
	sun.shadow_enabled = quality != QUALITY_PERFORMANCE
	_resize_battlefield()

func _set_terrain_stance(figure: Figure, cell: Vector2i) -> void:
	var edge := Vector2i.ZERO
	var strongest := 0
	var edges := battle.cover_edges(cell)
	for direction: Vector2i in edges:
		if edges[direction] > strongest:
			strongest = edges[direction]
			edge = direction
	var jamb := battle.jamb_at(cell)
	if not jamb.is_empty():
		edge = jamb.normal
	figure.set_cover(strongest, Vector3(edge.x, 0, edge.y), world_point(jamb.get("offset", Vector2.ZERO)))

func _update_camera() -> void:
	hover_screen = Vector2.INF
	focus.x = clampf(focus.x, -1, 22)
	focus.z = clampf(focus.z, -1, 16)
	camera.position = focus + ANGLE.normalized() * 43.0
	camera.look_at(focus, Vector3.UP)
	_update_cutaway()
	overlay.refresh_board()

func _update_cutaway() -> void:
	var positions: Array = []
	for u in battle.units:
		if display_hp[u.id] > 0 and not u.hostile:
			positions.append(label_origin(u.id))
	if figures.size() == 6:
		depot.update_cutaway(camera, positions)

func _process(delta: float) -> void:
	if hud.modal_type != last_modal:
		last_modal = hud.modal_type
		dragging = false
		_reset_hover()
		overlay.refresh_board()
	if hud.modal_type != "":
		return
	var pan := Vector2(
		float(Input.is_physical_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_physical_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT)),
		float(Input.is_physical_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN)) - float(Input.is_physical_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP))
	)
	var camera_dirty := false
	if pan.length_squared() > 0.0:
		_pan(pan.normalized() * delta * camera.size * 0.65)
		camera_dirty = true
	if absf(camera.size - zoom_goal) > 0.008:
		camera.size = lerpf(camera.size, zoom_goal, 1.0 - exp(-12.0 * delta))
		camera_dirty = true
	if camera_dirty:
		_update_camera()
	# The mission check sends pointer events through the viewport. Polling the
	# desktop cursor between those events would replace its inspected tile.
	if not check_mode and not locked and battle.side == "player":
		var gui := get_viewport().gui_get_hovered_control()
		if gui == null or gui == overlay or gui == hud.root:
			_hover(get_viewport().get_mouse_position())
		else:
			_reset_hover()
	if result_time > 0:
		result_time -= delta
		if result_time <= 0:
			result_text = ""
			overlay.refresh_board()
	if feedback_time > 0:
		feedback_time -= delta
		if feedback_time <= 0:
			_status()

func _pan(distance: Vector2) -> void:
	var right := camera.global_transform.basis.x
	var along := Vector3(-right.z, 0, right.x)
	focus += right * distance.x + along * distance.y

func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		if aim_mode != "" and hud.modal_type == "" and not locked:
			_cancel_aim()
			get_viewport().set_input_as_handled()
			return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE and not event.pressed:
		dragging = false
	if event is InputEventMouseMotion and dragging and hud.modal_type == "":
		_pan(-event.relative * camera.size / get_viewport().get_visible_rect().size.y)
		_update_camera()
		get_viewport().set_input_as_handled()
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_F11:
			var w := get_window()
			w.mode = Window.MODE_WINDOWED if w.mode == Window.MODE_FULLSCREEN else Window.MODE_FULLSCREEN
			get_viewport().set_input_as_handled()
			return
		if event.keycode == KEY_ESCAPE:
			if hud.modal_type in ["gear", "menu", "confirm"]:
				hud.close_modal()
			elif aim_mode != "" and not locked:
				_cancel_aim()
			elif not locked and hud.modal_type == "":
				hud.show_menu(QUALITY_LABELS[quality], battlefield_render_size())
			get_viewport().set_input_as_handled()
			return
		if hud.modal_type != "" or locked:
			return
		match event.keycode:
			KEY_1, KEY_2, KEY_3: select_unit(event.keycode - KEY_1)
			KEY_TAB: _cycle()
			KEY_ENTER, KEY_KP_ENTER:
				if aim_mode != "":
					_commit_aim()
				else:
					end_turn()
			KEY_G: _interface_action("grenade")
			KEY_F: _interface_action("gear")
			KEY_EQUAL, KEY_PLUS, KEY_KP_ADD: _zoom(1.15)
			KEY_MINUS, KEY_KP_SUBTRACT: _zoom(1.0 / 1.15)
			_: return
		get_viewport().set_input_as_handled()

func _zoom(factor: float) -> void:
	if factor > 0:
		zoom_goal = clampf(zoom_goal / factor, 6.4, 28.0)

func _unhandled_input(event: InputEvent) -> void:
	if hud.modal_type == "":
		if event is InputEventMagnifyGesture:
			_zoom(event.factor)
			return
		if event is InputEventPanGesture:
			_pan(event.delta * camera.size * 0.027)
			_update_camera()
			return
	if event is InputEventMouseMotion and not locked and not dragging and hud.modal_type == "" and battle.side == "player":
		_hover(event.position)
		return
	if hud.modal_type != "" or not (event is InputEventMouseButton and event.pressed):
		return
	match event.button_index:
		MOUSE_BUTTON_WHEEL_UP: _zoom(1.15)
		MOUSE_BUTTON_WHEEL_DOWN: _zoom(1.0 / 1.15)
		MOUSE_BUTTON_MIDDLE: dragging = true
		MOUSE_BUTTON_LEFT:
			if not locked and battle.side == "player":
				_hover(event.position)
				click_tile(hover_cell, hover_unit, hover_panel)

func _hover(screen: Vector2) -> void:
	if aim_mode == "move" or screen == hover_screen:
		return
	hover_screen = screen
	var origin := camera.project_ray_origin(screen)
	var direction := camera.project_ray_normal(screen)
	var point = Plane(Vector3.UP, 0).intersects_ray(origin, direction)
	if point == null:
		_reset_hover()
		return
	var tile := Vector2i(roundi(point.x / TILE), roundi(point.z / TILE))
	var unit := -1
	var nearest := 999999.0
	for u in battle.units:
		if not u.alive:
			continue
		var foot: Vector2 = camera.unproject_position(label_origin(u.id))
		var head: Vector2 = camera.unproject_position(label_origin(u.id) + Vector3.UP * 1.8)
		var height := foot.distance_to(head)
		var segment := Geometry2D.get_closest_point_to_segment(screen, foot.lerp(head, 0.18), head)
		var d := screen.distance_to(segment)
		if d < maxf(9, height*0.21) and d < nearest:
			nearest = d
			unit = u.id
	var panel := Battle.NO_EDGE
	if unit < 0:
		var prop := depot.pick_target(origin, direction, aim_mode == "grenade")
		if prop.has("edge"):
			panel = prop.edge
			tile = battle.panel_landing(selected, panel)
		elif prop.has("cell"):
			tile = prop.cell
		else:
			unit = battle.unit_at(tile)
	if unit >= 0:
		tile = battle.units[unit].cell
	if tile == hover_cell and unit == hover_unit and panel == hover_panel:
		return
	hover_panel = panel
	hover_cell = tile
	hover_unit = unit
	if aim_mode == "" and unit < 0 and move_costs.has(tile):
		_preview_destination(tile, battle.path_to(selected, tile), false)
	else:
		_clear_destination()
	hover_shot = battle.shot_info(selected, unit) if unit >= 3 and aim_mode != "grenade" else {}
	hover_blast = {}
	if aim_mode == "grenade" or battle.blocks.get(tile) == "drum":
		hover_blast = battle.blast_preview(selected, tile, "grenade" if aim_mode == "grenade" else "drum", hover_panel)
	if aim_mode == "grenade" and aim_cell == INVALID:
		_show_aim()
	overlay.refresh_board()
	_status()

func _reset_hover() -> void:
	hover_screen = Vector2.INF
	if aim_mode == "move":
		return
	if hover_cell != INVALID or hover_unit != -1:
		hover_cell = INVALID
		hover_unit = -1
		hover_panel = Battle.NO_EDGE
		hover_shot = {}
		hover_blast = {}
		_clear_destination()
		if aim_mode == "grenade" and aim_cell == INVALID:
			_show_aim()
		overlay.refresh_board()
		_status()

func _preview_destination(tile: Vector2i, path: Array, pinned: bool) -> void:
	var unit: Dictionary = battle.units[selected]
	var cost: int = move_costs[tile]
	route = path
	move_shots = battle.shots_from_tile(selected, tile)
	var edges := battle.cover_edges(tile).values()
	var cover := "Open ground"
	if 2 in edges:
		cover = "Full cover edge"
	elif 1 in edges:
		cover = "Half cover edge"
	hud.set_destination_preview(unit.name, cost, unit.ap - cost, path.size(), cover, move_shots, pinned, false, not battle.jamb_at(unit.cell).is_empty())

func _choose_list_target(id: int) -> void:
	if not locked and aim_mode == "" and battle.units[selected].ap > 0:
		click_tile(battle.units[id].cell, id)

func _show_current_position() -> void:
	var unit: Dictionary = battle.units[selected]
	if locked or hud.modal_type != "" or battle.side != "player" or not unit.alive or aim_mode != "":
		return
	if battle.jamb_at(unit.cell).is_empty():
		return
	move_shots = battle.shots_from_tile(selected, unit.cell)
	hud.set_destination_preview(unit.name, 0, unit.ap, 0, "Full cover at jamb", move_shots, false, true)

func _clear_destination() -> void:
	route = []
	move_shots = []
	hud.clear_destination_preview()

func _status() -> void:
	if locked:
		return
	if route.is_empty() and not hud.move_panel.visible:
		_show_current_position()
	var u: Dictionary = battle.units[selected]
	if battle.side != "player":
		return
	if aim_mode == "move":
		hud.set_status("Move · 2 AP or Enter to commit    ·    Esc or right-click to cancel")
	elif aim_mode == "carbine":
		hud.set_status("Select a hostile or fuel drum to inspect the shot    ·    Esc to cancel")
	elif aim_mode != "":
		hud.set_status("Choose a landing tile or a wall panel." if aim_mode == "grenade" and aim_cell == INVALID else "Enter to confirm   ·   Esc or right-click to cancel")
	elif not hover_shot.is_empty():
		var foe: Dictionary = battle.units[hover_unit]
		var odds := "%d%%   ·   %s" % [hover_shot.chance, hover_shot.reason] if hover_shot.legal else String(hover_shot.reason)
		var kit := "   ·   %d grenade" % foe.grenades if hover_unit == 4 else ""
		hud.set_status("%s   /   %d HP%s   ·   %s   ·   Click to inspect" % [foe.name, foe.hp, kit, odds], Hud.GOLD if hover_shot.flanked else Hud.RUST)
	elif battle.blocks.get(hover_cell) == "drum":
		hud.set_status("Fuel drum   ·   Click to inspect the chain reaction" if not hover_blast.is_empty() else "Fuel drum   ·   No available shot", Hud.RUST)
	elif feedback_time > 0:
		hud.set_status(feedback, feedback_color)
	elif not route.is_empty():
		var cost: int = move_costs.get(hover_cell, 0)
		var action := "Click to pin destination" if cost == 2 else "Click to move"
		hud.set_status("%s    ·    %d tiles    ·    %d AP    ·    %s" % [u.name, route.size(), cost, action], Hud.GOLD)
	elif u.ap == 0:
		hud.set_status("%s is out of actions. Select another squadmate or end your turn." % u.name)
	elif u.ap == 2:
		hud.set_status("Solid teal  ·  1 AP       Dashed amber  ·  2 AP       Hover a destination to see shots from that tile.")
	else:
		hud.set_status("Solid amber  ·  last AP       Hover a tile to preview, or select a hostile to inspect a shot.")

func _refresh() -> void:
	hud.update_state(battle, display_hp, selected, locked)
	move_costs = battle.movement_options(selected) if battle.side == "player" and not locked else {}
	if aim_mode != "move":
		_clear_destination()
	_reset_hover()
	overlay.refresh_board()
	_status()

func _announce(message: String, color := Hud.PAPER) -> void:
	feedback = message
	feedback_color = color
	feedback_time = 2.1
	hud.set_status(message, color)

func select_unit(id: int) -> void:
	if locked or hud.modal_type != "" or battle.side != "player" or id < 0 or id >= 3 or not battle.units[id].alive:
		return
	_clear_aim()
	selected = id
	feedback_time = 0
	_sound("select")
	_refresh()

func _cycle() -> void:
	for i in range(1, 4):
		var next := (selected + i) % 3
		if battle.units[next].alive and battle.units[next].ap > 0:
			select_unit(next)
			return

func _equipment_hovered(command: String, hovering: bool) -> void:
	if hovering:
		equipment_hover = command
	elif equipment_hover == command:
		equipment_hover = ""
	overlay.refresh_board()

func _interface_action(action: String) -> void:
	match action:
		"commit", "confirm_move": _commit_aim()
		"cancel", "cancel_move": _cancel_aim()
		"carbine", "grenade":
			var u: Dictionary = battle.units[selected]
			if locked or hud.modal_type != "" or battle.side != "player" or not u.alive or u.ap <= 0:
				return
			if (action == "grenade" and u.grenades <= 0) or (action == "carbine" and u.carbines <= 0):
				return
			_clear_aim()
			aim_mode = action
			_refresh()
			_show_aim()
		"menu":
			_cancel_aim()
			hud.show_menu(QUALITY_LABELS[quality], battlefield_render_size())
		"gear":
			if not locked and battle.side == "player" and battle.units[selected].alive:
				_cancel_aim()
				hud.show_gear(battle.units[selected].full_name, gears[selected], selected)
		"quality":
			_set_quality((quality + 1) % QUALITY_LABELS.size())
			_save_preferences()
		"confirm_restart": hud.confirm_restart()
		"restart": get_tree().reload_current_scene()
		"quit": get_tree().quit()

func _change_gear(key: String) -> void:
	gears[selected][key] = (int(gears[selected][key]) + 1) % 3
	figures[selected].configure(gears[selected], false)
	_set_terrain_stance(figures[selected], battle.units[selected].cell)
	hud.update_gear(gears[selected])
	hud.set_outfits(gears)
	hud.preview_figure.rotation.y = 2.8 if key == "pack" else 0.0
	_save_preferences()

func _clear_aim() -> void:
	if aim_mode == "shot" and selected < figures.size():
		var actor: Figure = figures[selected]
		actor.set_aiming(false)
		actor.set_peek(Vector3.ZERO)
	aim_panel_edge = Battle.NO_EDGE
	aim_mode = ""
	aim_target = -1
	aim_cell = INVALID
	aim_data = {}
	_clear_destination()
	hud.aim_panel.hide()
	hover_screen = Vector2.INF

func _cancel_aim() -> void:
	if locked or aim_mode == "":
		return
	_clear_aim()
	_refresh()

func shown_blast() -> Dictionary:
	if aim_mode in ["shot", "move"]:
		return {}
	return aim_data if aim_cell != INVALID else hover_blast

func _show_aim() -> void:
	if aim_mode == "carbine":
		hud.target_panel("Carbine", "Select a target", "Choose a hostile or fuel drum.    ·    1 AP", Hud.GOLD, "Fire", false)
		return
	if aim_mode == "shot":
		var target: Dictionary = battle.units[aim_target]
		var title := "%s   /   %d HP" % [target.name, target.hp]
		if aim_target == 4:
			title += "   ·   %d grenade" % target.grenades
		var tint := Overlay.FLANK if aim_data.flanked else Overlay.RED
		if not aim_data.legal:
			hud.target_panel(title, aim_data.reason, "Move to another firing position.", tint, "Fire", false)
			return
		var factors := "85 base"
		if aim_data.range_penalty > 0:
			factors += "   −%d range" % aim_data.range_penalty
		if aim_data.cover > 0:
			factors += "   −%d cover" % (20 * int(aim_data.cover))
		if aim_data.flanked:
			factors += "   +10 flank"
		var detail := "%d damage on a hit   ·   1 AP\n%s" % [aim_data.damage, factors]
		if aim_data.via_doorway:
			detail = "Via doorway\n" + detail
		hud.target_panel(title, "%d%%   %s" % [aim_data.chance, aim_data.reason], detail, tint, "Fire", true)
		return
	var blast := shown_blast()
	var grenade := aim_mode == "grenade"
	var title := "Ivo   /   Grenade" if grenade else "Fuel drum"
	var action := "Throw" if grenade else "Fire"
	if blast.is_empty():
		var text := "Choose a landing tile" if grenade and aim_cell == INVALID else "Target unavailable"
		var detail := "Up to 5 tiles   ·   1 AP\nAim at the ground or a wall in sight." if grenade else "Check sight, range and action points."
		hud.target_panel(title, text, detail, Hud.GOLD, action, false)
		return
	var allies := PackedStringArray()
	var hostiles := PackedStringArray()
	for id: int in blast.units:
		var unit: Dictionary = battle.units[id]
		if unit.hostile:
			hostiles.append(unit.name)
		else:
			allies.append(unit.name)
	var detail := "%d panels   ·   %d props   ·   %d blast %s" % [blast.panels.size(), blast.destroyed.size(), blast.centers.size(), "centers" if blast.centers.size() != 1 else "center"]
	if not hostiles.is_empty():
		detail += "\nHostiles: " + ", ".join(hostiles)
	if not allies.is_empty():
		detail += "\nAllies in blast: " + ", ".join(allies)
	if blast.units.is_empty():
		detail += "\nNo soldiers in blast"
	hud.target_panel(title, "3 blast damage", detail, Hud.RUST if not allies.is_empty() else Hud.GOLD, action, aim_cell != INVALID)

func click_tile(tile: Vector2i, id: int, panel := Battle.NO_EDGE) -> void:
	if locked or hud.modal_type != "" or battle.side != "player":
		return
	if aim_mode == "move":
		return
	elif aim_mode == "grenade":
		aim_cell = tile
		aim_panel_edge = panel
		aim_data = battle.blast_preview(selected, tile, aim_mode, panel)
	elif id >= 0 and id < 3:
		select_unit(id)
		return
	elif id >= 3 and battle.units[id].alive:
		_clear_aim()
		aim_mode = "shot"
		aim_target = id
		aim_cell = battle.units[id].cell
		aim_data = battle.shot_info(selected, id)
		if aim_data.legal and aim_data.via_doorway:
			_pose_shot(selected, id, aim_data)
	elif battle.blocks.get(tile) == "drum":
		_clear_aim()
		aim_mode = "drum"
		aim_cell = tile
		aim_target = -1
		aim_data = battle.blast_preview(selected, tile, aim_mode)
	elif aim_mode == "":
		var path := battle.path_to(selected, tile)
		if path.is_empty():
			return
		if move_costs.get(tile, 0) == 2:
			aim_mode = "move"
			aim_cell = tile
			hover_cell = tile
			hover_unit = -1
			hover_shot = {}
			hover_blast = {}
			feedback_time = 0
			_preview_destination(tile, path, true)
			_status()
			overlay.refresh_board()
		else:
			await _take_move(tile, path)
		return
	else:
		return
	_clear_destination()
	feedback_time = 0
	_show_aim()
	_status()
	overlay.refresh_board()

func _take_move(tile: Vector2i, path: Array) -> void:
	if not battle.move_unit(selected, tile):
		_cancel_aim()
		return
	_lock_actions()
	await _animate_move(selected, path)
	_unlock_actions()

func _commit_aim() -> void:
	if locked or hud.modal_type != "" or aim_cell == INVALID:
		return
	if aim_mode == "move":
		var path := battle.path_to(selected, aim_cell)
		if path != route or path.is_empty() or battle.movement_options(selected).get(aim_cell, 0) != 2:
			_cancel_aim()
			return
		await _take_move(aim_cell, path)
		return
	if aim_data.is_empty():
		return
	var target := aim_target
	var cell := aim_cell
	var mode := aim_mode
	if mode == "shot":
		var result := battle.attack(selected, target)
		if result.is_empty():
			return
		_lock_actions()
		await _animate_attack(selected, target, result)
	else:
		var blast := battle.commit_blast(selected, cell, mode, aim_panel_edge)
		if blast.is_empty():
			return
		_lock_actions()
		await _animate_blast(selected, blast)
	_unlock_actions()

func _lock_actions() -> void:
	_clear_aim()
	locked = true
	feedback_time = 0
	_refresh()

func _unlock_actions() -> void:
	locked = false
	if battle.side == "player" and not battle.units[selected].alive:
		for id in 3:
			if battle.units[id].alive:
				selected = id
				if battle.units[id].ap > 0:
					break
	_refresh()
	if battle.side in ["won", "lost"]:
		hud.show_outcome(battle.side == "won", battle.round_number)

func _animate_move(id: int, path: Array) -> void:
	var f = figures[id]
	hud.set_status("%s is moving…" % battle.units[id].name)
	var track := _movement_curve(f.position, path)
	var length := track.get_baked_length()
	var initial_heading: Vector3 = world_cell(path.front()) - f.position
	var origin_cell := Vector2i(board_point(f.position).round())
	var old_jamb := battle.jamb_at(origin_cell)
	var dest_jamb := battle.jamb_at(path.back())
	var dest_offset := world_point(dest_jamb.get("offset", Vector2.ZERO))
	var dest_facing := Vector3.ZERO
	if not dest_jamb.is_empty():
		dest_facing = Figure.jamb_facing(world_point(Vector2(dest_jamb.normal)).normalized(), dest_offset)
	f.set_cover(0, Vector3.ZERO, world_point(old_jamb.get("offset", Vector2.ZERO)))
	while not f.stance_ready():
		await get_tree().process_frame
	f.face_direction(initial_heading)
	var walking := path.size() == 1
	var pace := (1.68 if walking else JOG_SPEED) * (CREW_PACE[id] if id < CREW_PACE.size() else 1.0)
	f.begin_route(track, walking, dest_offset, dest_facing)
	var distance := 0.0
	var speed := 0.0
	# Transfer weight to the supporting foot before pushing off.
	await get_tree().create_timer(0.095).timeout
	while distance < length:
		await get_tree().process_frame
		var dt := get_process_delta_time()
		var remaining := length - distance
		var current := track.sample_baked(distance)
		var incoming := (current - track.sample_baked(maxf(0.0, distance - 0.18))).normalized()
		var outgoing := (track.sample_baked(minf(length, distance + 0.40)) - current).normalized()
		var corner := 0.0
		if not incoming.is_zero_approx():
			corner = clampf(1.0 - incoming.dot(outgoing), 0.0, 1.0)
		var stopping_pace := pace * lerpf(0.52, 1.0, smoothstep(0.0, 1.6, remaining))
		var limit := minf(minf(pace * (1.0 - 0.42 * corner), stopping_pace), sqrt(2.0 * RUN_BRAKING * remaining))
		speed = move_toward(speed, limit, dt * (RUN_ACCELERATION if limit > speed else RUN_BRAKING))
		distance = minf(length, distance + speed * dt)
		f.position = track.sample_baked(distance)
		var behind := track.sample_baked(maxf(0.0, distance - 0.06))
		var look_ahead := track.sample_baked(minf(length, distance + 0.26))
		f.face_direction(look_ahead - behind)
		f.advance_route(distance, speed / JOG_SPEED)
		if not battle.units[id].hostile:
			_update_cutaway()
		overlay.refresh_board()
	f.position = world_cell(path.back())
	f.finish_route()
	_set_terrain_stance(f, battle.units[id].cell)
	while not f.stance_ready():
		await get_tree().process_frame

func _movement_curve(origin: Vector3, path: Array) -> Curve3D:
	var track := Curve3D.new()
	track.bake_interval = 0.06
	track.add_point(origin)
	var previous := origin
	# Round only the corner inside the tile the rules already allow us to enter.
	var open_radius := TILE * 0.26
	for i in range(path.size() - 1):
		var corner := world_cell(path[i])
		var incoming := (corner - previous).normalized()
		var outgoing := (world_cell(path[i + 1]) - corner).normalized()
		if incoming != outgoing:
			var near_wall := false
			for direction: Vector2i in battle.DIRECTIONS:
				if battle.wall_edges.has(battle.edge_key(path[i], path[i] + direction)):
					near_wall = true
					break
			var radius := TILE * 0.10 if near_wall else open_radius
			track.add_point(corner - incoming * radius, Vector3.ZERO, incoming * radius * 0.5523)
			track.add_point(corner + outgoing * radius, -outgoing * radius * 0.5523)
		previous = corner
	track.add_point(world_cell(path.back()))
	return track

func _use_sight_points(shooter: int, target: int, shot: Dictionary) -> bool:
	return shot.via_doorway or not battle.jamb_at(battle.units[shooter].cell).is_empty() or not battle.jamb_at(battle.units[target].cell).is_empty()

func _shot_endpoint(shooter: int, target: int, shot: Dictionary) -> Vector3:
	var victim: Figure = figures[target]
	if _use_sight_points(shooter, target, shot):
		return world_point(shot.target_point) + Vector3.UP * victim.chest_position().y
	return victim.chest_position()

func _pose_shot(id: int, target: int, shot: Dictionary) -> void:
	var actor: Figure = figures[id]
	var endpoint := _shot_endpoint(id, target, shot)
	actor.set_peek(world_point(shot.source_lean))
	if _use_sight_points(id, target, shot):
		var origin := world_point(shot.source_point) + Vector3.UP * actor.chest_position().y
		actor.aim_from_line(origin, endpoint)
	else:
		actor.face_direction(endpoint - actor.position)
		actor.aim_at(endpoint)

func _animate_attack(id: int, target: int, result: Dictionary) -> void:
	var f: Figure = figures[id]
	var victim: Figure = figures[target]
	victim.set_peek(world_point(result.target_lean))
	_pose_shot(id, target, result)
	hud.set_status("%s is aiming at %s…" % [battle.units[id].name, battle.units[target].name])
	while not f.aim_ready() or not f.peek_ready() or not victim.peek_ready():
		await get_tree().process_frame
	var from := f.muzzle_position()
	var to := _shot_endpoint(id, target, result)
	if not result.hit:
		to += camera.global_transform.basis.x * 0.86 + Vector3.UP * 0.22
		var wall := battle.first_wall_hit(board_point(from), board_point(to))
		if wall.is_finite():
			var distance := board_point(from).distance_to(board_point(to))
			var clipped := board_point(from).distance_to(wall) / maxf(distance, 0.001)
			to = from.lerp(to, clampf(clipped, 0.0, 1.0))
	display_hp[target] = battle.units[target].hp
	_trace(from, to)
	f.play_attack()
	_sound("shot")
	if result.hit:
		_show_hit(target, f.position)
	var cue := "HIT  −%d" % result.damage if result.hit else "MISS"
	if result.flanked:
		cue = "Flanked  ·  " + cue
	result_color = Overlay.FLANK if result.flanked else Overlay.RED
	result_text = cue
	result_cell = battle.units[target].cell
	result_time = 1.3
	overlay.refresh_board()
	hud.update_state(battle, display_hp, selected, true)
	_announce("%s → %s   ·   %s   ·   %d%% shot" % [battle.units[id].name, battle.units[target].name, cue, result.chance], result_color)
	await get_tree().create_timer(0.075).timeout
	tracer.hide()
	if not battle.units[target].alive:
		while not victim.fall_settled:
			await get_tree().process_frame
		_update_cutaway()
	await get_tree().create_timer(0.15).timeout
	f.set_aiming(false)
	f.set_peek(Vector3.ZERO)
	if not victim.fallen:
		victim.set_peek(Vector3.ZERO)
	while not f.peek_ready() or (not victim.fallen and not victim.peek_ready()):
		await get_tree().process_frame

func _trace(from: Vector3, to: Vector3) -> void:
	tracer.position = (from + to) * 0.5
	tracer.look_at(to)
	tracer.scale.z = from.distance_to(to)
	tracer.show()

func _animate_blast(id: int, blast: Dictionary) -> void:
	var f = figures[id]
	var destination := world_cell(blast.cell) + Vector3.UP * 0.6
	if blast.get("panel", Battle.NO_EDGE) != Battle.NO_EDGE:
		var midpoint := world_point(battle.edge_center(blast.panel))
		destination = midpoint + midpoint.direction_to(world_cell(blast.cell)) * 0.21 + Vector3.UP * 0.58
	f.face_direction(destination - f.position)
	if blast.mode == "drum":
		if blast.get("via_doorway", false) or not battle.jamb_at(battle.units[id].cell).is_empty():
			f.set_peek(world_point(blast.source_lean))
			f.aim_from_line(world_point(blast.source_point) + Vector3.UP * f.chest_position().y, destination)
		else:
			f.aim_at(destination)
		while not f.aim_ready():
			await get_tree().process_frame
		_trace(f.muzzle_position(), destination)
		f.play_attack()
		_sound("shot")
	else:
		hud.set_status("%s throws a grenade." % battle.units[id].name, Hud.GOLD)
		var windup: float = f.start_throw()
		await get_tree().create_timer(windup).timeout
		var origin: Vector3 = f.throw_origin()
		canister.position = origin
		canister.show()
		var time := 0.0
		while time < 1.0:
			await get_tree().process_frame
			time = minf(time + get_process_delta_time() / 0.46, 1.0)
			canister.position = origin.lerp(destination, time) + Vector3.UP * (7.0 * time * (1.0 - time))
		canister.hide()
	depot.break_terrain(blast.destroyed, blast.panels)
	depot.play_blast(blast.centers)
	_sound("blast")
	var affected := PackedStringArray()
	for victim: int in blast.units:
		affected.append(battle.units[victim].name)
		display_hp[victim] = battle.units[victim].hp
		var closest: Vector3 = destination
		for center: Vector2i in blast.centers:
			var source := world_cell(center)
			if source.distance_squared_to(figures[victim].position) < closest.distance_squared_to(figures[victim].position):
				closest = source
		_show_hit(victim, closest)
	for u in battle.units:
		if u.alive:
			_set_terrain_stance(figures[u.id], u.cell)
	hud.update_state(battle, display_hp, selected, true)
	_update_cutaway()
	overlay.refresh_board()
	var hit_list := "   ·   −3 HP: " + ", ".join(affected) if not affected.is_empty() else ""
	_announce("%s   ·   %d terrain pieces destroyed%s" % ["Chain reaction" if blast.centers.size() > 1 else "Blast", blast.destroyed.size() + blast.panels.size(), hit_list], Hud.GOLD)
	await get_tree().create_timer(0.07).timeout
	tracer.hide()
	f.set_aiming(false)
	await get_tree().create_timer(0.60).timeout

func _show_hit(id: int, source: Vector3) -> void:
	var figure: Node3D = figures[id]
	figure.play_hit()
	if battle.units[id].alive or figure.fallen:
		return
	var away := (figure.position - source).slide(Vector3.UP).normalized()
	if away.is_zero_approx():
		away = figure.basis.z
	# Try the impact direction first, then either side. At a wall or map edge,
	# the hips can shift slightly as the knees buckle to give the head clearance.
	for shift: float in [0.0, -0.14, 0.14, -0.26, 0.26]:
		for bearing in 16:
			var angle := ceili(bearing / 2.0) * PI / 8.0 * (-1.0 if bearing % 2 else 1.0)
			var course := away.rotated(Vector3.UP, angle)
			var center := figure.position + course * shift + Vector3.UP * 0.23
			if _body_fits(center - course * 0.78, center + course * 0.93):
				figure.collapse(course, shift)
				return
	figure.collapse(away)

func _body_fits(boots: Vector3, head: Vector3) -> bool:
	const GIRTH := 0.18
	var floor_bounds := Rect2(Vector2(-0.5, -0.5) * TILE, Vector2(battle.WIDTH, battle.HEIGHT) * TILE).grow(-GIRTH)
	if not floor_bounds.has_point(Vector2(boots.x, boots.z)) or not floor_bounds.has_point(Vector2(head.x, head.z)):
		return false
	if depot.tram_bounds.grow(GIRTH).intersects_segment(boots, head) != null:
		return false
	for piece in depot.pieces.values() + depot.panels.values():
		if not piece.broken and piece.pick_bounds.grow(GIRTH).intersects_segment(boots, head) != null:
			return false
	return true

func end_turn() -> void:
	if locked or hud.modal_type != "" or battle.side != "player":
		return
	_lock_actions()
	battle.end_player_turn()
	hud.set_status("Depot security is taking its turn.", Hud.RUST)
	await get_tree().create_timer(0.32).timeout
	while battle.side == "enemy":
		var action := battle.next_enemy_action()
		if action.is_empty():
			break
		if action.kind == "move":
			await _animate_move(action.id, action.path)
		elif action.kind == "blast":
			await _animate_blast(action.id, action)
		else:
			await _animate_attack(action.id, action.target, action)
		hud.update_state(battle, display_hp, selected, true)
	feedback_time = 0
	_unlock_actions()

func _prepare_tracer() -> void:
	var line := BoxMesh.new()
	line.size = Vector3(0.032, 0.032, 1.0)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color("#ffe1a2")
	line.material = material
	tracer.mesh = line
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tracer.hide()
	add_child(tracer)
	var body := SphereMesh.new()
	body.radius = 0.13
	body.height = 0.26
	body.radial_segments = 6
	body.rings = 2
	body.material = material
	canister.mesh = body
	canister.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	canister.hide()
	add_child(canister)

func _prepare_sounds() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 101
	for key in ["select", "shot", "step", "blast"]:
		var stream := AudioStreamWAV.new()
		stream.format = AudioStreamWAV.FORMAT_16_BITS
		stream.mix_rate = 22050
		var duration := 0.18 if key == "shot" else 0.07
		if key == "blast":
			duration = 0.4
		var count := int(duration * stream.mix_rate)
		var bytes := PackedByteArray()
		bytes.resize(count * 2)
		for i in count:
			var t := float(i) / stream.mix_rate
			var noise := rng.randf_range(-1, 1)
			var sample := sin(TAU * 620 * t) * 0.23
			if key == "shot":
				sample = noise*0.65 + sin(TAU*95*t)*0.30
			elif key == "blast":
				sample = noise * 0.42 + sin(TAU * (73 - 65 * t) * t) * 0.55
			elif key == "step":
				sample = noise*0.19 + sin(TAU*70*t)*0.24
			bytes.encode_s16(i * 2, int(sample * exp(-5.0 * t / duration) * 32000))
		stream.data = bytes
		sfx[key] = stream

func _sound(key: String) -> void:
	sound_player.stream = sfx[key]
	sound_player.play()

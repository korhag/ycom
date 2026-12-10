extends Node
## Opt-in acceptance check for desktop exports: Switchyard -- --check-mission

const FRAME_BUDGET_MS := 1000.0 / 60.0
const BENCHMARK_SIZE := Vector2i(1280, 720)
const BENCHMARK_P95_MS := 16.7
const BENCHMARK_P99_MS := 25.0
const BENCHMARK_MIN_FRAMES := 30
const RESTART_CHECK := &"depot_acceptance_restart"
var mission
var failures := 0
var checks := 0
var headless := false
var capture_dir := ""
var benchmark_pixels := Vector2i.ZERO
var benchmark_passed := true
var phase := ""
var previous_tick := 0
var samples := {"pan": [], "movement": [], "combat": [], "blast_pan": []}
var captured_flank := false
var was_unfocused := false
var injecting_input := false
var observed_move: MoveObservation


func run(game: Node) -> void:
	mission = game
	process_mode = PROCESS_MODE_ALWAYS
	headless = DisplayServer.get_name() == "headless"
	if headless:
		# Fixed-FPS tests advance faster than the dummy audio mixer can drain.
		for cue in mission.sfx:
			mission.sfx[cue] = null
	var args := OS.get_cmdline_user_args()
	if not headless and ("--benchmark-720p" in args or "--benchmark-540p" in args):
		var performance := "--benchmark-540p" in args
		benchmark_pixels = Vector2i(960, 540) if performance else BENCHMARK_SIZE
		mission._set_quality(mission.QUALITY_PERFORMANCE if performance else mission.QUALITY_BALANCED)
	for arg in args:
		if arg.begins_with("--capture-dir="):
			capture_dir = arg.trim_prefix("--capture-dir=")
	if get_tree().has_meta(RESTART_CHECK):
		var previous: Dictionary = get_tree().get_meta(RESTART_CHECK)
		checks = previous.checks
		benchmark_passed = previous.benchmark_passed
		get_tree().remove_meta(RESTART_CHECK)
		await _inspect_restart()
		if failures == 0:
			await preload("res://doorway_check.gd").new().run(self, mission)
		_finish(false)
		return
	if benchmark_pixels != Vector2i.ZERO:
		if get_window().mode != Window.MODE_WINDOWED:
			get_window().mode = Window.MODE_WINDOWED
			await get_tree().process_frame
		if get_window().size != BENCHMARK_SIZE:
			get_window().size = BENCHMARK_SIZE
	if not capture_dir.is_empty() and not headless:
		if not _check(capture_dir.is_absolute_path() and DirAccess.make_dir_recursive_absolute(capture_dir) == OK, "capture directory is writable"):
			_finish()
			return
	await get_tree().create_timer(0.5 if benchmark_pixels == Vector2i.ZERO else 2.0).timeout
	_check(mission.battle.side == "player" and mission.figures.size() == 6, "six figures joined a new player turn")
	_check(mission.selected == 0, "Mira is selected when the mission opens")
	_check_squad_loadout(1)
	await _inspect_equipment_ranges()
	for unit in mission.battle.units:
		var figure = mission.figures[unit.id]
		if not _check(figure.bones.has_all([&"FootL", &"FootR", &"Stock", &"Muzzle", &"PalmL", &"Foregrip", &"Carrier"]),
				"%s rig has both feet, hand, chest and weapon anchors" % figure.name):
			_finish()
			return
		_check(figure.pieces.has_all([&"CrewJacket", &"GuardJacket"]) and
			figure.pieces[&"GuardJacket"].visible == unit.hostile and figure.pieces[&"CrewJacket"].visible != unit.hostile,
			"%s wears the correct jacket for their side" % figure.name)
		if not unit.hostile:
			var stock := _bone_point(figure, &"Stock")
			var carry_direction := stock.direction_to(figure.muzzle_position())
			_check(carry_direction.y < -0.17 and carry_direction.y > -0.81,
				"%s carries the carbine down before aiming" % figure.name)
		_check_stance(figure, _cover_tier(unit.cell))
	_check_builds()
	var sentry = mission.figures[3]
	var mixed_edges: Dictionary = mission.battle.cover_edges(mission.battle.units[3].cell)
	var cover_edge := Vector2i(roundi(sentry.cover_direction.x), roundi(sentry.cover_direction.z))
	_check(1 in mixed_edges.values() and mixed_edges.get(cover_edge, 0) == 2,
		"Sentry uses the tram edge of the mixed-height cover tile")
	var chest_yaw: float = sentry.rig.get_bone_pose_rotation(sentry.bones[&"Chest"]).get_euler().y
	var edge_yaw := atan2(-float(cover_edge.x), -float(cover_edge.y))
	_check(absf(chest_yaw) > deg_to_rad(4) and absf(chest_yaw) < deg_to_rad(22)
		and signf(chest_yaw) == signf(angle_difference(sentry.rotation.y, edge_yaw)),
		"Sentry angles the upright upper body toward the tall cover edge")
	await _capture("depot")
	await _inspect_outfit()
	await _inspect_quality("--900p" in args)
	await _exercise_camera()
	if failures == 0:
		await _play_mission()
	if failures:
		_finish()
		return
	await _play_again()


func _play_again() -> void:
	var play_again: Button
	for control in mission.hud.modal_box.get_children():
		if control is Button and control.text == "Play again":
			play_again = control
			break
	if not _check(is_instance_valid(play_again), "victory offers Play again"):
		_finish()
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if not headless:
		_report_frame_times()
	# The new scene creates a fresh verifier. Carry the completed checks across
	# the reload and start the restart leg instead of replaying the entire run.
	var tree := get_tree()
	tree.set_meta(RESTART_CHECK, {"checks": checks, "benchmark_passed": benchmark_passed})
	_button(play_again)
	if is_inside_tree():
		tree.remove_meta(RESTART_CHECK)
		_check(false, "Play again reloads the mission")
		_finish(false)


func _inspect_restart() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var battle = mission.battle
	var panel := Vector3i(9, 5, 1)
	var drum := Vector2i(8, 6)
	_check(battle.side == "player" and battle.round_number == 1 and mission.hud.modal_type.is_empty(), "restart returns to a fresh player turn")
	_check_squad_loadout(1)
	for unit in battle.units:
		var figure = mission.figures[unit.id]
		_check(unit.alive and unit.hp == unit.max_hp and mission.display_hp[unit.id] == unit.max_hp and figure.visible and not figure.fallen, "restart restores " + unit.name)
	var section = mission.depot.panels[panel]
	_check(battle.wall_edges.has(panel) and not section.broken and section.node.mesh != section.rubble,
		"restart restores the intact southern workshop panel")
	for cell: Vector2i in [drum, Vector2i(7, 5), Vector2i(7, 4)]:
		var piece = mission.depot.pieces[cell]
		_check(battle.blocks.has(cell) and not piece.broken and piece.node.mesh != piece.rubble, "restart restores visible terrain at " + str(cell))
	_check(battle.units[2].grenades == 1 and battle.units[4].grenades == 1 and battle.shot_info(2, 4).reason == "No line of sight", "restarted grenade inventories and intact wall sight line")

	_key(KEY_3)
	var point: Vector2 = mission.camera.unproject_position(mission.world_cell(drum) + Vector3.UP * 0.6)
	_click(point)
	if not _check(mission.aim_mode == "drum" and mission.aim_cell == drum and mission.aim_data.get("centers", []).size() == 2, "Ivo can target the restored two-drum chain"):
		return
	await get_tree().process_frame
	await get_tree().process_frame
	_button(mission.hud.confirm_button)
	if not _check(mission.locked, "Fire confirms the drum shot"):
		return
	await _await_action()
	_check(battle.units[2].ap == 1 and battle.units[2].grenades == 1, "shooting the drum spends one AP and preserves Ivo's grenade")
	_check_squad_loadout(1)
	_check(not battle.wall_edges.has(panel) and section.broken and section.node.mesh == section.rubble,
		"restored drum chain breaches the south panel")
	for cell: Vector2i in [drum, Vector2i(7, 5)]:
		var piece = mission.depot.pieces[cell]
		_check(not battle.blocks.has(cell) and piece.broken and piece.node.mesh == piece.rubble, "confirmed drum shot destroys " + str(cell))
	_motion(_tile_screen(Vector2i(9, 8)))
	var ground = mission.overlay.ground
	_check(_mesh_has_color(ground.range_mesh.mesh, ground.FAR) and not _mesh_has_color(ground.range_mesh.mesh, ground.NEAR),
		"the remaining action's movement boundary is yellow")
	_check(_mesh_has_color(ground.preview_mesh.mesh, ground.FAR), "the remaining action's route is yellow")
	await _capture("last-ap-movement")
	await _move_to(Vector2i(9, 8))
	_check_squad_loadout(1)
	_check(mission.hud.card_ap[2].text == "0/2 AP" and mission.hud.grenade_button.disabled,
		"Ivo keeps his carried grenade when movement spends his last AP")
	_key(KEY_1)
	await _confirm_dash(Vector2i(2, 3), false)
	_key(KEY_2)
	await _confirm_dash(Vector2i(2, 4), true)
	if failures == 0:
		await _walk_onto_body()


# A separate round of the restarted mission exercises two figures on one tile
# through normal combat, movement and picking, after the victory checks finish.
func _walk_onto_body() -> void:
	var battle = mission.battle
	battle.rng.seed = 2
	_button(mission.hud.end_button)
	await _await_action()
	_key(KEY_1)
	await _attack_target(3)
	await _attack_target(3)
	var sentry = mission.figures[3]
	if not _check(not battle.units[3].alive and sentry.fall_settled, "Sentry falls on the approach to the tram"):
		return
	_key(KEY_2)
	var tile: Vector2i = battle.units[3].cell
	await _move_to(tile)
	var vale = mission.figures[1]
	_check(sentry.visible and sentry.position.is_equal_approx(vale.position) and battle.unit_at(tile) == 1,
		"Vale can occupy the tile while the fallen guard remains visible")
	_key(KEY_3)
	_click(_soldier_screen(1))
	_check(mission.selected == 1 and mission.aim_mode.is_empty() and mission.overlay.ground.rings[1].visible and not mission.overlay.ground.rings[3].visible,
		"clicking the shared tile's living soldier selects Vale and shows only Vale's ring")
	if not headless:
		# Allow the last selection sound to drain before the verifier quits.
		await get_tree().create_timer(0.3).timeout


func _check(ok: bool, description: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("MISSION CHECK FAILED: ", description)
	return ok


# This driver exists only in an opt-in playtest. A physical mouse move must
# not become part of the synthetic middle-drag or click an unrelated soldier.
func _input(_event: InputEvent) -> void:
	if not injecting_input:
		get_viewport().set_input_as_handled()


func _send_event(event: InputEvent) -> void:
	injecting_input = true
	get_viewport().push_input(event, true)
	injecting_input = false


func _motion(point: Vector2, relative := Vector2.ZERO) -> void:
	var event := InputEventMouseMotion.new()
	event.position = point
	event.global_position = point
	event.relative = relative
	_send_event(event)


func _mouse(point: Vector2, button: MouseButton, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = button
	event.pressed = pressed
	_send_event(event)


func _click(point: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	_motion(point)
	_mouse(point, button, true)
	_mouse(point, button, false)


func _button(button: Button) -> void:
	_click(button.get_global_transform_with_canvas() * (button.size * 0.5))


func _mesh_has_color(mesh: Mesh, color: Color) -> bool:
	if mesh == null:
		return false
	var colors: PackedColorArray = mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	for actual: Color in colors:
		if actual.is_equal_approx(color):
			return true
	return false


func _inspect_equipment_ranges() -> void:
	var hud = mission.hud
	var ground = mission.overlay.ground
	var initial_rng: int = mission.battle.rng.state
	var initial_ap: int = mission.battle.units[0].ap
	_motion(hud.grenade_button.get_global_transform_with_canvas() * (hud.grenade_button.size * 0.5))
	await get_tree().process_frame
	_check(not ground.equipment_range_mesh.visible, "an unavailable grenade has no hover range")
	_motion(hud.carbine_button.get_global_transform_with_canvas() * (hud.carbine_button.size * 0.5))
	await get_tree().process_frame
	var ring: MeshInstance3D = ground.equipment_range_mesh
	_check(ring.visible and ring.mesh != null and is_equal_approx(ring.mesh.get_aabb().size.x, mission.battle.SHOT_RANGE * mission.TILE * 2),
		"hovering the carbine shows its circular range")
	await _capture("carbine-range")
	_motion(_tile_screen(Vector2i(0, 0)))
	await get_tree().process_frame
	_check(not ring.visible, "leaving the equipment slot hides the range")
	_key(KEY_3)
	await get_tree().process_frame
	_motion(hud.grenade_button.get_global_transform_with_canvas() * (hud.grenade_button.size * 0.5))
	await get_tree().process_frame
	_check(ring.visible and ring.mesh != null and is_equal_approx(ring.mesh.get_aabb().size.x, mission.battle.GRENADE_RANGE * mission.TILE * 2),
		"hovering the carried grenade shows its circular throw range")
	await _capture("grenade-range")
	_check(mission.aim_mode.is_empty() and mission.battle.units[0].ap == initial_ap and mission.battle.rng.state == initial_rng,
		"equipment hover does not select an action or spend resources")
	_motion(_tile_screen(Vector2i(0, 0)))
	_key(KEY_1)


func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.physical_keycode = code
		event.pressed = down
		_send_event(event)


func _capture(stem: String) -> void:
	if headless or capture_dir.is_empty():
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var screenshot := get_viewport().get_texture().get_image()
	if _check(screenshot != null and not screenshot.is_empty(), "rendered image for " + stem):
		var path := capture_dir.path_join(stem + ".png")
		_check(screenshot.save_png(path) == OK, "wrote " + path)


func _check_squad_loadout(ivo_grenades: int) -> void:
	var hud = mission.hud
	for i in 3:
		var unit: Dictionary = mission.battle.units[i]
		var count: int = ivo_grenades if i == 2 else 0
		var carbine: Label = hud.card_carbine_counts[i]
		var grenade: Label = hud.card_grenade_counts[i]
		_check(unit.carbines == 1 and unit.grenades == count and carbine.text == "×1" and grenade.text == "×%d" % count
			and carbine.is_visible_in_tree() and grenade.is_visible_in_tree(), "visible card quantities match the carried gear for " + unit.name)
		_check((grenade.get_parent().modulate == Color.WHITE) == (count > 0), "empty grenade count is muted for " + unit.name)
	var selected: Dictionary = mission.battle.units[mission.selected]
	_check(hud.grenade_quantity.text == "×%d  ·  1 AP" % selected.grenades and hud.carbine_quantity.text == "×%d  ·  1 AP" % selected.carbines,
		"selected equipment agrees with the squad cards")


func _build_measurements(figure) -> Vector2:
	var shoulder_width: float = figure.rest[&"ArmL"].distance_to(figure.rest[&"ArmR"])
	return Vector2(shoulder_width, figure.rest[&"Head"].y)


func _check_builds() -> void:
	var builds: Array[Vector2] = []
	for figure in mission.figures:
		builds.append(_build_measurements(figure))
	_check(builds[0].y < builds[1].y and builds[1].y < builds[2].y, "Mira, Vale and Ivo have successively taller rigs")
	_check(builds[1].x > maxf(builds[0].x, builds[2].x), "Vale has the broadest shoulders of the crew")
	for i in 3:
		_check(_build_measurements(mission.hud.portrait_models[i]).is_equal_approx(builds[i]),
			"the equipped portrait uses the battlefield build of " + mission.battle.units[i].name)
		_check(builds[i + 3].is_equal_approx(builds[(i + 1) % 3]),
			"the guard roster uses its assigned build for " + mission.battle.units[i + 3].name)


func _inspect_outfit() -> void:
	var hud = mission.hud
	for id in 3:
		var unit: Dictionary = mission.battle.units[id]
		_check(hud.card_names[id].text == unit.full_name and hud.card_ap[id].text == "2/2 AP" and "6/6" in hud.card_health[id].text,
			"roster gives the full name, AP and HP for " + unit.name)
		_check(hud.card_portraits[id].texture != null and not hud.portrait_keys[id].is_empty(), "roster has an equipped portrait for " + unit.name)
		var card_bounds: Rect2 = hud.cards[id].get_global_rect()
		for label: Label in [hud.card_names[id], hud.card_health[id], hud.card_ap[id]]:
			var font := label.get_theme_font("font")
			var width := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x
			_check(card_bounds.encloses(label.get_global_rect()) and width <= label.size.x + 1.0, "card fits " + label.text)
		for label: Label in [hud.card_carbine_counts[id], hud.card_grenade_counts[id]]:
			var group := label.get_parent() as HBoxContainer
			var icon := group.get_child(0) as TextureRect
			_check(card_bounds.encloses(group.get_global_rect()) and icon.texture != null and icon.mouse_filter == Control.MOUSE_FILTER_IGNORE,
				"the card contains a non-intercepting equipment icon for " + unit.name)
	if not headless and not capture_dir.is_empty():
		for slot in 3:
			_button(hud.cards[slot])
			_button(hud.gear_button)
			await _capture(["mira-outfit", "vale-outfit", "ivo-outfit"][slot])
			_key(KEY_ESCAPE)
	var grenade_icon: TextureRect = hud.card_grenade_counts[2].get_parent().get_child(0)
	_click(grenade_icon.get_global_rect().get_center())
	_check(mission.selected == 2 and mission.aim_mode.is_empty(), "the grenade icon on Ivo's card selects Ivo")
	_check_squad_loadout(1)
	var carbine_icon: TextureRect = hud.card_carbine_counts[1].get_parent().get_child(0)
	_click(carbine_icon.get_global_rect().get_center())
	_check(mission.selected == 1 and mission.aim_mode.is_empty(), "the carbine icon on Vale's card selects Vale")
	_check_squad_loadout(1)
	_button(hud.gear_button)
	if not _check(hud.modal_type == "gear" and is_instance_valid(hud.preview_figure), "outfit panel shows a 3D preview"):
		return
	await get_tree().process_frame
	await get_tree().process_frame
	var vale_build := _build_measurements(mission.figures[1])
	_check_stance(hud.preview_figure, 0)
	for key in ["head", "helmet", "pack", "color"]:
		var before: int = mission.gears[1][key]
		var previous_portrait: String = hud.portrait_keys[1]
		var button: Button = hud.gear_buttons[key]
		var previous_text := button.text
		_button(button)
		_check(mission.gears[1][key] == (before + 1) % 3 and previous_text != button.text, "outfit updates " + key)
		_check(previous_portrait != hud.portrait_keys[1], "equipped portrait tracks the changed " + key)
		for model in [mission.figures[1], hud.preview_figure, hud.portrait_models[1]]:
			_check(_build_measurements(model).is_equal_approx(vale_build), "Vale retains the same build after changing " + key)
	await _capture("outfit")
	_key(KEY_ESCAPE)
	_check(hud.modal_type.is_empty(), "Escape returns to the mission")
	await get_tree().process_frame


func _inspect_quality(use_900p: bool) -> void:
	var initial: int = mission.quality
	if benchmark_pixels == Vector2i.ZERO:
		_check(initial == mission.QUALITY_NATIVE and mission.battlefield_render_size() == get_window().size
			and is_equal_approx(get_viewport().scaling_3d_scale, 1.0), "fresh mission starts at the full window resolution")
	_check(is_equal_approx(mission.battlefield_scale(Vector2i(1920, 1080), mission.QUALITY_BALANCED), 2.0 / 3.0),
		"720p quality caps a 1080p window")
	_check(is_equal_approx(mission.battlefield_scale(Vector2i(3440, 1440), mission.QUALITY_BALANCED), 1280.0 / 3440.0),
		"720p quality respects the width cap on ultrawide monitors")
	_check(is_equal_approx(mission.battlefield_scale(Vector2i(800, 450), mission.QUALITY_PERFORMANCE), 1.0),
		"quality presets render smaller windows at native resolution")
	mission._set_quality(mission.QUALITY_BALANCED)
	_key(KEY_ESCAPE)
	if not _check(mission.hud.modal_type == "menu", "Escape opens operations menu"):
		return
	await get_tree().process_frame
	await get_tree().process_frame
	_button(mission.hud.quality_button)
	_check(mission.quality == mission.QUALITY_PERFORMANCE and not mission.sun.shadow_enabled
		and is_equal_approx(get_viewport().scaling_3d_scale, mission.battlefield_scale(get_window().size, mission.QUALITY_PERFORMANCE)),
		"540p preset applies the battlefield cap and disables real-time shadows")
	_button(mission.hud.quality_button)
	_check(mission.quality == mission.QUALITY_NATIVE and mission.sun.shadow_enabled
		and is_equal_approx(get_viewport().scaling_3d_scale, 1.0), "native battlefield scale")
	var pixels := get_window().size
	_check("Native (%d × %d)" % [pixels.x, pixels.y] in mission.hud.quality_button.text,
		"the resolution menu shows the native render dimensions")
	_button(mission.hud.quality_button)
	_check(mission.quality == mission.QUALITY_BALANCED and mission.sun.shadow_enabled
		and is_equal_approx(get_viewport().scaling_3d_scale, mission.battlefield_scale(get_window().size, mission.QUALITY_BALANCED)),
		"720p preset restores the battlefield cap and real-time shadows")
	mission._set_quality(initial)
	if use_900p and benchmark_pixels == Vector2i.ZERO:
		get_viewport().scaling_3d_scale = 5.0 / 6.0
	_key(KEY_ESCAPE)
	await get_tree().process_frame


func _exercise_camera() -> void:
	var center := get_viewport().get_visible_rect().size * 0.5
	var original_focus: Vector3 = mission.focus
	var original_zoom: float = mission.zoom_goal
	_key(KEY_EQUAL)
	_check(mission.zoom_goal < original_zoom, "keyboard zooms in")
	_key(KEY_MINUS)
	var pinch := InputEventMagnifyGesture.new()
	pinch.position = center
	pinch.factor = 1.2
	_send_event(pinch)
	_check(mission.zoom_goal < original_zoom - 0.5, "trackpad pinch zooms in")
	pinch.factor = 1.0 / 1.2
	_send_event(pinch)
	_check(is_equal_approx(mission.zoom_goal, original_zoom), "pinch returns to original zoom")
	_click(center, MOUSE_BUTTON_WHEEL_UP)
	await get_tree().create_timer(0.25).timeout
	_check(mission.camera.size < original_zoom - 0.1, "wheel zoom changes projection")
	_click(center, MOUSE_BUTTON_WHEEL_DOWN)
	await get_tree().create_timer(0.3).timeout
	_check(is_equal_approx(mission.zoom_goal, original_zoom), "wheel zoom returns to original view")
	_mouse(center, MOUSE_BUTTON_MIDDLE, true)
	_begin_phase("pan")
	var reached_new_focus := false
	var half_pass := 48 if benchmark_pixels == Vector2i.ZERO else 120
	var drag_step := Vector2(96, 24) / float(half_pass)
	for frame in range(half_pass * 2):
		var delta := drag_step if frame < half_pass else -drag_step
		_motion(center, delta)
		await get_tree().process_frame
		if frame == half_pass - 1:
			reached_new_focus = original_focus.distance_to(mission.focus) > 0.2
	_end_phase()
	_mouse(center, MOUSE_BUTTON_MIDDLE, false)
	_check(reached_new_focus and original_focus.distance_to(mission.focus) < 0.04, "middle drag pans across the map and back")


func _play_mission() -> void:
	mission.battle.rng.seed = 69
	_key(KEY_1)
	if not _check(mission.selected == 0, "keyboard selects Mira"):
		return
	await _inspect_move_planning()
	if failures:
		return
	await _inspect_cancelled_shot(3, true)
	await _inspect_cancelled_shot(5, false)
	_key(KEY_2)
	await _move_to(Vector2i(7, 6))
	_key(KEY_3)
	await _breach_workshop()
	_key(KEY_1)
	await _move_to(Vector2i(3, 4))
	await _attack_target(4)
	_key(KEY_2)
	await _attack_target(4)
	_key(KEY_3)
	await _attack_target(4)
	await _end_turn(2)
	if failures:
		return
	_check(mission.battle.units[4].grenades == 0 and not mission.battle.units[1].alive, "Warden spent a grenade and security finished its first turn")
	await _inspect_fallen(1, true)
	_key(KEY_1)
	await _attack_target(4)
	await _inspect_fallen(4, false)
	await _attack_target(3)
	_key(KEY_3)
	await _move_to(Vector2i(8, 6))
	await _attack_target(5)
	await _end_turn(3)
	if failures:
		return
	_key(KEY_3)
	await _attack_target(5)
	await _attack_target(3)
	_check(mission.battle.side == "won" and mission.hud.modal_type == "outcome", "completed the breached depot mission and showed the outcome")


func _soldier_screen(id: int) -> Vector2:
	return mission.camera.unproject_position(mission.label_origin(id) + Vector3.UP * 0.9)


func _tile_screen(cell: Vector2i) -> Vector2:
	return mission.camera.unproject_position(mission.world_cell(cell))


func _inspect_move_planning() -> void:
	var hud = mission.hud
	var battle = mission.battle
	var unit: Dictionary = battle.units[0]
	var original := unit.duplicate(true)
	var rng_before: int = battle.rng.state
	var target := Vector2i(2, 3)
	var screen := _tile_screen(target)
	var shots: Array = battle.shots_from_tile(0, target)
	_motion(screen)
	if not _check(mission.hover_cell == target and mission.move_shots == shots and hud.move_panel.visible, "hover presents the hypothetical shot list for a reachable tile"):
		return
	var ground = mission.overlay.ground
	_check(ground.range_mesh.visible and ground.range_mesh.mesh != null and ground.preview_mesh.mesh != null
		and not ground.material.no_depth_test, "movement limits and projected route use depth-tested world geometry")
	_check("Sentry" in hud.move_odds.text and "95%" in hud.move_odds.text and "Lookout" in hud.move_odds.text and "out of range" in hud.move_odds.text.to_lower(),
		"destination panel lists both legal odds and visible out-of-range enemies")
	_click(screen)
	if not _check(mission.aim_mode == "move" and mission.aim_cell == target and not mission.locked, "first far click pins a destination"):
		return
	var pinned: Array = mission.route.duplicate()
	_motion(_tile_screen(Vector2i(3, 4)))
	_check(mission.route == pinned and mission.move_shots == shots and hud.move_confirm_button.is_visible_in_tree(), "pin keeps route, odds and confirmation while the pointer moves away")
	await _capture("move-preview")
	if not headless and not capture_dir.is_empty():
		var original_focus: Vector3 = mission.focus
		var original_zoom: float = mission.zoom_goal
		mission.focus = Vector3(8.8, 0.35, 7.0)
		mission.zoom_goal = 13.5
		mission.camera.size = mission.zoom_goal
		mission._update_camera()
		await _capture("move-close")
		mission.focus = original_focus
		mission.zoom_goal = original_zoom
		mission.camera.size = original_zoom
		mission._update_camera()
	_key(KEY_ESCAPE)
	_check(mission.aim_mode.is_empty() and not hud.move_confirm_button.is_visible_in_tree(), "Escape dismisses the pinned destination")
	_click(screen)
	_click(screen, MOUSE_BUTTON_RIGHT)
	_check(mission.aim_mode.is_empty(), "right-click dismisses the pinned destination")
	_click(screen)
	await get_tree().process_frame
	await get_tree().process_frame
	_button(hud.move_cancel_button)
	_check(mission.aim_mode.is_empty() and unit == original and battle.rng.state == rng_before and battle.round_number == 1 and battle.side == "player",
		"hovering, pinning and canceling a route preserve the mission and RNG")


func _confirm_dash(cell: Vector2i, use_keyboard: bool) -> void:
	var id: int = mission.selected
	var actor: Dictionary = mission.battle.units[id]
	var previous: Vector2i = actor.cell
	var screen := _tile_screen(cell)
	_click(screen)
	if not _check(mission.aim_mode == "move" and mission.aim_cell == cell and actor.cell == previous and actor.ap == 2,
		"pinning a two-action route preserves both AP and the actor's cell"):
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if use_keyboard:
		_key(KEY_ENTER)
	else:
		_button(mission.hud.move_confirm_button)
	if not _check(mission.locked and actor.cell == cell and actor.ap == 0, "confirm spends exactly two AP on the pinned destination"):
		return
	await _await_action()
	await _check_plant(mission.figures[id], cell)
	_check(mission.aim_mode.is_empty() and mission.move_costs.is_empty() and mission.hud.card_ap[id].text == "0/2 AP",
		"the landing clears movement options and updates the selected roster card")
	_check_squad_loadout(1)


func _inspect_fallen(id: int, capture: bool) -> void:
	var unit: Dictionary = mission.battle.units[id]
	var figure = mission.figures[id]
	_check(not unit.alive and figure.visible and figure.fallen and figure.fall_settled and figure.scale.is_equal_approx(Vector3.ONE),
		"lethal hit leaves " + unit.name + " on the ground at full scale")
	var head := _bone_point(figure, &"Head")
	var feet := (_bone_point(figure, &"FootL") + _bone_point(figure, &"FootR")) * 0.5
	var span := Vector2(head.x - feet.x, head.z - feet.z).length()
	_check(head.y > 0.0 and head.y < 0.75 and feet.y > 0.0 and span > 0.75, "fallen head and boots span the ground in a prone pose")
	_check(not mission.overlay.ground.rings[id].visible, "a fallen unit loses its tactical ring")
	if id < 3:
		_check(mission.hud.cards[id].disabled and "down" in mission.hud.card_health[id].text.to_lower(), "downed crew card remains identifiable and cannot be selected")
	_check(mission.battle.unit_at(unit.cell) == -1 and not mission.battle.shot_info(mission.selected, id).legal, "fallen figure no longer occupies ground or offers a target")
	if capture:
		var previous_zoom: float = mission.zoom_goal
		var previous_focus: Vector3 = mission.focus
		mission.focus = mission.world_cell(unit.cell) + Vector3(0, 0.35, -1.7)
		mission.zoom_goal = 11.5
		mission.camera.size = mission.zoom_goal
		mission._update_camera()
		_motion(_tile_screen(unit.cell))
		_check(mission.hover_unit != id, "pointer can inspect the ground under the fallen unit")
		_check(mission.move_costs.has(unit.cell) and not mission.route.is_empty() and mission.route.back() == unit.cell,
			"the underlying ground can be previewed as a movement destination")
		await _capture("fallen-unit")
		mission.focus = previous_focus
		mission.zoom_goal = previous_zoom
		mission.camera.size = previous_zoom
		mission._update_camera()


func _inspect_cancelled_shot(id: int, legal: bool) -> void:
	if failures:
		return
	var rng_state: int = mission.battle.rng.state
	var ap: int = mission.battle.units[mission.selected].ap
	var point := _soldier_screen(id)
	_motion(point)
	if legal:
		_check("45%" in mission.hud.status.text, "hover previews the half-cover shot at 45 percent")
		_button(mission.hud.carbine_button)
		_check(mission.aim_mode == "carbine", "carbine slot enters explicit target selection")
	_click(point)
	if not _check(mission.hud.aim_panel.visible and not mission.aim_data.is_empty(), "click locks the inspected target"):
		return
	var words := _aim_words()
	_check(mission.hud.confirm_button.disabled != legal, "Fire availability follows line of sight")
	if legal:
		_check("45%" in words and "half" in words.to_lower(), "locked frontal shot explains half cover and chance")
		await _capture("aim-half-cover")
		_key(KEY_ESCAPE)
	else:
		_check("no line of sight" in words.to_lower(), "the obstructed shot explains the intact wall")
		_click(point, MOUSE_BUTTON_RIGHT)
	_check(not mission.hud.aim_panel.visible and mission.hud.modal_type.is_empty(), "cancel returns to moving the same soldier")
	_check(mission.battle.rng.state == rng_state and mission.battle.units[mission.selected].ap == ap, "inspecting and cancelling consumes no AP or roll")


func _aim_words() -> String:
	return "%s %s %s" % [mission.hud.aim_title.text, mission.hud.aim_value.text, mission.hud.aim_detail.text]


func _breach_workshop() -> void:
	if failures:
		return
	var battle = mission.battle
	var drum := Vector2i(8, 6)
	var panel := Vector3i(9, 5, 1)
	var landing: Vector2i = battle.panel_landing(2, panel)
	var ap: int = battle.units[2].ap
	var state: int = battle.rng.state
	var observation_tile := Vector2i(11, 7)
	_motion(_tile_screen(observation_tile))
	_check(mission.hover_cell == observation_tile and mission.hud.move_panel.visible and not "Warden" in mission.hud.move_odds.text,
		"intact workshop hides the Warden from the proposed destination")
	var drum_point: Vector2 = mission.camera.unproject_position(mission.world_cell(drum) + Vector3.UP * 0.6)
	_click(drum_point)
	if not _check(mission.aim_cell == drum and mission.aim_data.get("centers", []).size() == 2, "a drum shot previews both linked fuel drums"):
		return
	_click(drum_point, MOUSE_BUTTON_RIGHT)
	_check(battle.units[2].ap == ap and battle.rng.state == state and battle.blocks.has(drum), "cancelling a drum shot leaves fuel, AP, and RNG intact")

	_key(KEY_G)
	var wall_point: Vector2 = mission.camera.unproject_position(mission.world_point(battle.edge_center(panel)) + Vector3.UP * 0.45)
	_click(wall_point)
	_key(KEY_ESCAPE)
	_check(mission.aim_mode.is_empty() and battle.units[2].ap == ap, "cancelling a targeted throw preserves Ivo's action")
	_check_squad_loadout(1)
	_button(mission.hud.grenade_button)
	_click(wall_point)
	if not _check(mission.aim_cell == landing and mission.aim_data.get("panel") == panel and mission.aim_data.get("centers", []).size() == 3, "targeting the wall previews the grenade and both drums"):
		return
	var preview: Dictionary = mission.aim_data.duplicate(true)
	_check(preview.units == [1] and preview.cells.has(battle.units[1].cell), "preview includes Vale in the overlapping blast zones")
	_check(preview.panels.has(panel) and preview.destroyed.has(drum) and preview.destroyed.has(Vector2i(7, 4)), "preview includes wall, crate and drums")
	_check("Vale" in _aim_words(), "blast confirmation names the friendly casualty risk")
	await _capture("breach-preview")
	await get_tree().process_frame
	await get_tree().process_frame
	var center := get_viewport().get_visible_rect().size * 0.5
	var old_focus: Vector3 = mission.focus
	var hp: int = battle.units[1].hp
	var vale = mission.figures[1]
	var planted_boot := _bone_point(vale, &"FootR")
	var maximum_drift := 0.0
	var saw_knee_rise := false
	var release := {}
	var record_release := func():
		var thrower = mission.figures[2]
		var palm := _bone_point(thrower, &"PalmL")
		release["palm_error"] = mission.canister.global_position.distance_to(palm)
		release["left_grip"] = palm.distance_to(_bone_point(thrower, &"Foregrip"))
	mission.canister.visibility_changed.connect(record_release, CONNECT_ONE_SHOT)
	_begin_phase("blast_pan")
	# Warm up the interval before the button press so its first full frame is sampled too.
	await get_tree().process_frame
	await get_tree().process_frame
	_button(mission.hud.confirm_button)
	if not _check(mission.locked, "confirm starts the throw animation"):
		_end_phase()
		return
	_check_squad_loadout(0)
	_check(battle.units[2].ap == ap - 1 and not mission.depot.panels[panel].broken and mission.display_hp[1] == hp,
		"confirm updates the thrower's AP and inventory before the visible blast")
	_mouse(center, MOUSE_BUTTON_MIDDLE, true)
	var frame := 0
	var elapsed := 0.0
	var panned_at_impact := false
	var deadline := Time.get_ticks_msec() + 5000
	while mission.locked and Time.get_ticks_msec() < deadline:
		var drag := Vector2(84, 18) * get_process_delta_time()
		_motion(center, drag if fmod(elapsed, 1.0) < 0.5 else -drag)
		await get_tree().process_frame
		frame += 1
		elapsed += get_process_delta_time()
		maximum_drift = maxf(maximum_drift, planted_boot.distance_to(_bone_point(vale, &"FootR")))
		var rear_knee_height: float = _bone_point(vale, &"ShinL").y - vale.global_position.y
		if vale.crouch > 0.1 and vale.crouch < 0.9 and rear_knee_height > 0.09:
			saw_knee_rise = true
		if mission.depot.panels[panel].broken and mission.focus.distance_to(old_focus) > 0.02:
			panned_at_impact = true
	_mouse(center, MOUSE_BUTTON_MIDDLE, false)
	_end_phase()
	if mission.canister.visibility_changed.is_connected(record_release):
		mission.canister.visibility_changed.disconnect(record_release)
	if _check(not release.is_empty(), "grenade leaves the hand during the throw"):
		_check(release.palm_error < 0.02 and release.left_grip > 0.10, "grenade starts at the free left palm after it leaves the foregrip")
	_check(not mission.locked and frame > 2 and panned_at_impact, "camera pans across the largest chain through detonation")
	_check(battle.units[1].hp == hp - 3 and mission.display_hp[1] == hp - 3, "three overlapping blasts apply and display exactly three damage")
	_check(battle.units[2].grenades == 0 and battle.units[2].ap == ap - 1, "the throw consumes one grenade and action")
	for cell: Vector2i in preview.destroyed:
		var piece = mission.depot.pieces[cell]
		_check(not battle.blocks.has(cell) and piece.broken and piece.node.mesh == piece.rubble, "broken cover is replaced by walkable rubble at " + str(cell))
	for edge: Vector3i in preview.panels:
		var section = mission.depot.panels[edge]
		_check(not battle.wall_edges.has(edge) and section.broken and section.node.mesh == section.rubble,
			"breached panel matches its highlighted edge at " + str(edge))
	_check(battle.cover_edges(Vector2i(7, 6)).is_empty() and battle.can_cross(landing, Vector2i(9, 5)) and not battle.path_to(1, landing).is_empty(),
		"removed cover opens the previewed edge into the workshop")
	_check(saw_knee_rise and maximum_drift < 0.01,
		"Vale rises from the destroyed drums with the front boot planted (%.1f mm drift)" % (1000.0 * maximum_drift))
	_check_stance(vale, 0)
	_check(battle.shot_info(2, 4).legal, "Ivo gains a line of sight on the Warden")
	mission.focus = old_focus
	mission._update_camera()
	_motion(_tile_screen(observation_tile))
	_check(mission.hover_cell == observation_tile and mission.move_shots == battle.shots_from_tile(2, observation_tile) and "Warden" in mission.hud.move_odds.text,
		"revisiting the same tile after the breach displays the newly visible guard")
	await _capture("breach")


func _move_to(cell: Vector2i) -> void:
	if failures:
		return
	var id: int = mission.selected
	var screen: Vector2 = mission.camera.unproject_position(mission.world_cell(cell))
	_motion(screen)
	if not _check(mission.hover_cell == cell and mission.route.size() > 0 and mission.route.back() == cell, "pointer previews route to " + str(cell)):
		return
	if cell == Vector2i(7, 6):
		_check(mission.battle.cover_edges(cell).size() == 2, "the destination preview has shields on both protected edges")
		await _capture("cover-edges")
	var tile_count: int = mission.route.size()
	var actor: Dictionary = mission.battle.units[id]
	var ap_before: int = actor.ap
	var projected: Array = mission.move_shots.duplicate(true)
	_check(mission.move_costs.get(cell, 0) == 1 and projected == mission.battle.shots_from_tile(id, cell) and
		not mission.hud.move_confirm_button.is_visible_in_tree() and "%d AP left" % (ap_before - 1) in mission.hud.move_detail.text,
		"near tile preview shows one-action reach, projected odds and remaining AP")
	observed_move = MoveObservation.new(mission.figures[id])
	var previous_cell: Vector2i = mission.battle.units[id].cell
	for i in range(tile_count - 1):
		var step: Vector2i = mission.route[i]
		if step - previous_cell != mission.route[i + 1] - step:
			observed_move.corner = mission.world_cell(step)
			break
		previous_cell = step
	_begin_phase("movement")
	_click(screen)
	if _check(mission.locked and mission.battle.units[id].cell == cell, "pointer commits movement to " + str(cell)):
		await _await_action()
	_end_phase()
	_check_move_observation()
	if tile_count == 1:
		_check(observed_move.footfalls.size() >= 2 and observed_move.peak_speed < 2.5, "one-tile move uses short steps and stays below running speed")
	elif cell == Vector2i(3, 4):
		_check(observed_move.peak_speed > 2.65, "four clear tiles give Mira room to run")
		for foot in observed_move.toe_off_flexion:
			var flexion: float = observed_move.toe_off_flexion[foot]
			_check(flexion < 35.0, "Mira extends %s through toe-off (%.1f degrees)" % [foot, flexion])
		var steps := observed_move.footfalls
		if _check(steps.size() >= 5, "clear run contains several full strides"):
			# Average the middle contacts to exclude push-off, braking and frame quantization.
			var step_time := (steps[-2] - steps[1]) / (steps.size() - 3)
			_check(step_time >= 0.28 and step_time <= 0.40, "steady running steps take around a third of a second (%.3f s)" % step_time)
	_stop_observing_move()
	_check(actor.ap == ap_before - 1 and mission.aim_mode.is_empty() and mission.hud.card_ap[id].text == "%d/2 AP" % actor.ap,
		"one click commits a near move and consumes one AP")
	if actor.ap > 0:
		for row in projected:
			var actual: Dictionary = mission.battle.shot_info(id, row.target)
			_check(actual.legal == row.legal and actual.reason == row.reason and actual.chance == row.chance,
				"post-move shot matches the preview for " + row.name)
	await _check_plant(mission.figures[id], cell)


func _bone_point(figure, bone: StringName) -> Vector3:
	return figure.rig.to_global(figure.rig.get_bone_global_pose(figure.bones[bone]).origin)


func _cover_tier(cell: Vector2i) -> int:
	var tiers: Array = mission.battle.cover_edges(cell).values()
	return 0 if tiers.is_empty() else int(tiers.max())


func _check_stance(figure, expected_tier: int) -> void:
	_check(figure.cover_tier == expected_tier, "%s adopts the strongest adjacent cover edge" % figure.name)
	var hip := _bone_point(figure, &"ThighR")
	var knee := _bone_point(figure, &"ShinR")
	var ankle := _bone_point(figure, &"FootR")
	var rear_knee := _bone_point(figure, &"ShinL")
	var right_flexion := rad_to_deg((knee - hip).angle_to(ankle - knee))
	var floor_y: float = figure.global_position.y
	var pelvis: Vector3 = figure.to_local(_bone_point(figure, &"Hips"))
	var front: Vector3 = figure.to_local(ankle)
	var rear: Vector3 = figure.to_local(rear_knee if expected_tier == 1 else _bone_point(figure, &"FootL"))
	var shoulders := (_bone_point(figure, &"ArmL") + _bone_point(figure, &"ArmR")) * 0.5
	_check(rear.x < pelvis.x and pelvis.x < front.x and front.z < pelvis.z and pelvis.z < rear.z
		and _bone_point(figure, &"Hips").direction_to(shoulders).y > 0.92,
		"%s carries the chest upright over the base of support" % figure.name)
	_check(absf(ankle.y - floor_y - figure.rest[&"FootR"].y) < 0.01, "%s has a grounded front boot" % figure.name)
	if expected_tier == 1:
		var clearance := _rear_knee_cloth_height(figure)
		_check(absf(clearance) < 0.005 and knee.y - rear_knee.y > 0.24,
			"%s kneels on the rear trouser knee (%.1f mm to floor) with the front knee up" % [figure.name, clearance * 1000.0])
	else:
		_check(right_flexion >= 10.0 and right_flexion <= 20.0 and rear_knee.y - floor_y > 0.30,
			"%s stands upright on a nearly straight supporting leg (%.1f degrees)" % [figure.name, right_flexion])


# Measure the cloth at the knee after skinning. A joint center above the ground
# can otherwise pass while the visible trouser knee floats or clips the floor.
func _rear_knee_cloth_height(figure) -> float:
	var clothing: MeshInstance3D = figure.pieces[&"FieldUniform"]
	var skin := clothing.skin
	var pose: Array[Transform3D] = []
	for i in skin.get_bind_count():
		var bone: int = figure.bones[skin.get_bind_name(i)]
		pose.append(figure.rig.get_bone_global_pose(bone) * skin.get_bind_pose(i))
	var surface := clothing.mesh.surface_get_arrays(0)
	var points: PackedVector3Array = surface[Mesh.ARRAY_VERTEX]
	var joints: PackedInt32Array = surface[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = surface[Mesh.ARRAY_WEIGHTS]
	var rest_knee: Vector3 = figure.rest[&"ShinL"]
	var lowest := INF
	for i in points.size():
		if points[i].distance_squared_to(rest_knee) > 0.14 * 0.14:
			continue
		var point := Vector3.ZERO
		for j in 4:
			var slot := i * 4 + j
			point += (pose[joints[slot]] * points[i]) * weights[slot]
		lowest = minf(lowest, figure.rig.to_global(point).y - figure.global_position.y)
	return lowest


# Read the actual leg solution after the actor updates, when its root and bones
# describe the same frame. Compare the whole flat-foot contact, so small amounts
# of skating on each successive frame cannot add up unnoticed.
class MoveObservation:
	var figure
	var first_contact := {}
	var contact_roots := {}
	var support_travel := {&"FootL": 0.0, &"FootR": 0.0}
	var toe_off_flexion := {&"FootL": INF, &"FootR": INF}
	var worst_slip := 0.0
	var worst_grip := 0.0
	var peak_speed := 0.0
	var corner := Vector3.INF
	var closest_to_corner := INF
	var corner_speed := 0.0
	var footfalls := PackedFloat32Array()
	var elapsed := 0.0
	var last_root: Vector3

	func _init(actor) -> void:
		figure = actor
		last_root = actor.global_position
		actor.footfall.connect(_record_step)

	func _record_step() -> void:
		footfalls.append(elapsed)

	func sample(delta: float) -> void:
		elapsed += delta
		var root_position: Vector3 = figure.global_position
		var speed := root_position.distance_to(last_root) / delta
		peak_speed = maxf(peak_speed, speed)
		last_root = root_position
		if not figure.move_target:
			first_contact.clear()
			return
		var corner_distance := root_position.distance_squared_to(corner)
		if corner_distance < closest_to_corner:
			closest_to_corner = corner_distance
			corner_speed = speed
		var palm: Vector3 = figure.rig.get_bone_global_pose(figure.bones[&"PalmL"]).origin
		var grip: Vector3 = figure.rig.get_bone_global_pose(figure.bones[&"Foregrip"]).origin
		worst_grip = maxf(worst_grip, palm.distance_to(grip))
		var contacts: Dictionary = figure.planted_foot_positions()
		for foot in [&"FootL", &"FootR"]:
			if speed > 2.55:
				_observe_toe_off(foot)
			if not contacts.has(foot):
				first_contact.erase(foot)
				continue
			if not first_contact.has(foot):
				first_contact[foot] = contacts[foot]
				contact_roots[foot] = root_position
			worst_slip = maxf(worst_slip, contacts[foot].distance_to(first_contact[foot]))
			support_travel[foot] = maxf(support_travel[foot], root_position.distance_to(contact_roots[foot]))

	func _observe_toe_off(foot: StringName) -> void:
		var foot_pose: Transform3D = figure.rig.get_bone_global_pose(figure.bones[foot])
		var toe := foot_pose * Vector3(0.0, -float(figure.rest[foot].y), -0.145)
		# A raised heel and a grounded toe identify a loaded push-off, even
		# though the ankle is moving as the boot rolls around the toe.
		if -foot_pose.basis.z.y > -0.06 or absf(toe.y) > 0.01:
			return
		var side := "R" if foot == &"FootR" else "L"
		var hip: Vector3 = figure.rig.get_bone_global_pose(figure.bones["Thigh" + side]).origin
		var knee: Vector3 = figure.rig.get_bone_global_pose(figure.bones["Shin" + side]).origin
		var flexion := rad_to_deg((knee - hip).angle_to(foot_pose.origin - knee))
		toe_off_flexion[foot] = minf(toe_off_flexion[foot], flexion)


func _check_move_observation() -> void:
	var who: String = observed_move.figure.name
	_check(observed_move.support_travel[&"FootL"] > 0.08 and observed_move.support_travel[&"FootR"] > 0.08,
		"%s bears weight on each planted foot during travel" % who)
	_check(observed_move.worst_slip < 0.035, "%s planted foot stays in place during travel (%.1f mm drift)" % [who, observed_move.worst_slip * 1000])
	_check(observed_move.worst_grip < 0.04, "%s keeps the supporting hand on the foregrip throughout the move" % who)
	if observed_move.corner.is_finite():
		_check(observed_move.corner_speed < observed_move.peak_speed * 0.95 and observed_move.closest_to_corner < 0.25,
			"%s rounds the route corner below straight-line speed" % who)


func _stop_observing_move() -> void:
	observed_move.figure.footfall.disconnect(observed_move._record_step)
	observed_move = null


func _foot_positions(figure) -> PackedVector3Array:
	var feet := PackedVector3Array()
	for bone in [&"FootL", &"FootR"]:
		feet.append(_bone_point(figure, bone))
	return feet


func _check_plant(figure, cell: Vector2i) -> void:
	var endpoint: Vector3 = figure.global_position
	_check(endpoint.distance_to(mission.world_cell(cell)) < 0.01, "figure arrived at previewed cell")
	_check(figure.stance_ready() and is_equal_approx(figure.walk, 0.0), "feet settled before movement unlocked")
	_check_stance(figure, _cover_tier(cell))
	var at_rest := _foot_positions(figure)
	await get_tree().process_frame
	await get_tree().process_frame
	var later := _foot_positions(figure)
	_check(figure.global_position.distance_to(endpoint) < 0.001 and at_rest[0].distance_to(later[0]) < 0.008 and at_rest[1].distance_to(later[1]) < 0.008, "root and planted feet stay in position during idle")


func _attack_target(id: int) -> void:
	if failures:
		return
	var target: Dictionary = mission.battle.units[id]
	var hp: int = target.hp
	var actor: Dictionary = mission.battle.units[mission.selected]
	var ap: int = actor.ap
	var rng_state: int = mission.battle.rng.state
	var screen := _soldier_screen(id)
	_motion(screen)
	if not _check(mission.hover_unit == id, "pointer identifies hostile " + str(id)):
		return
	var shooter = mission.figures[actor.id]
	_check(not mission.tracer.visible and mission.display_hp[id] == hp, "target and tracer start ready for a new shot")
	_click(screen)
	if not _check(mission.hud.aim_panel.visible and mission.aim_data.get("legal", false), "click locks a legal shot on " + str(id)):
		return
	var info: Dictionary = mission.aim_data.duplicate()
	var label := "%d%%" % info.chance
	_check(label in _aim_words() and not mission.hud.confirm_button.disabled, "locked target shows the rules percentage and enables Fire")
	_check(actor.ap == ap and mission.battle.rng.state == rng_state and target.hp == hp, "locking the target spends no actions and makes no roll")
	var die := RandomNumberGenerator.new()
	die.state = rng_state
	var expect_hit: bool = die.randi_range(1, 100) <= info.chance
	var expected_hp := maxi(0, hp - int(info.damage)) if expect_hit else hp
	if info.flanked and not captured_flank:
		_check("flank" in _aim_words().to_lower(), "confirmation identifies a flanked target")
		await _capture("aim-flanked")
		captured_flank = true
	await get_tree().process_frame
	await get_tree().process_frame
	var shot := {}
	var observe_flash := func():
		var target_chest := _bone_point(mission.figures[id], &"Carrier")
		var aim_origin: Vector3 = shooter.position
		if info.via_doorway or not mission.battle.jamb_at(actor.cell).is_empty() or not mission.battle.jamb_at(target.cell).is_empty():
			aim_origin = mission.world_point(info.source_point)
			target_chest = mission.world_point(info.target_point) + Vector3.UP * target_chest.y
		var heading := Vector3.FORWARD.rotated(Vector3.UP, shooter.rotation.y + shooter.upper_turn)
		shot["facing_error"] = heading.angle_to((target_chest - aim_origin).slide(Vector3.UP))
		shot["aimed"] = shooter.aim_ready()
		var muzzle := _bone_point(shooter, &"Muzzle")
		shot["barrel_error"] = _bone_point(shooter, &"Stock").direction_to(muzzle).angle_to(muzzle.direction_to(target_chest))
		shot["muzzle_error"] = mission.tracer.to_global(Vector3(0, 0, 0.5)).distance_to(muzzle)
		shot["chest_error"] = mission.tracer.to_global(Vector3(0, 0, -0.5)).distance_to(target_chest)
		shot["grip_error"] = _bone_point(shooter, &"PalmL").distance_to(_bone_point(shooter, &"Foregrip"))
	mission.tracer.visibility_changed.connect(observe_flash, CONNECT_ONE_SHOT)
	_begin_phase("combat")
	_button(mission.hud.confirm_button)
	if _check(mission.locked, "Fire starts the confirmed shot"):
		var deadline := Time.get_ticks_msec() + 3000
		while shot.is_empty() and mission.locked and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		if _check(not shot.is_empty(), "shot produced a tracer"):
			_check(shot.aimed and shot.facing_error < deg_to_rad(3.1), "soldier finished turning and aiming before firing")
			_check(shot.barrel_error < deg_to_rad(12), "raised barrel points toward the selected target")
			_check(shot.muzzle_error < 0.02, "tracer originates at the animated weapon muzzle")
			_check(shot.grip_error < 0.04, "supporting hand meets the foregrip while firing")
			_check(mission.display_hp[id] == expected_hp, "discharge displays the hit roll predicted from the HUD")
			_check(shooter.recoil > 0.0, "firing animates weapon recoil")
			if expect_hit:
				_check(shot.chest_error < 0.02, "a successful shot reaches the target on the resolved sight line")
				_check(mission.figures[id].impact > 0.0, "a landed shot animates a hit reaction")
			else:
				_check("miss" in mission.hud.status.text.to_lower(), "a missed shot clearly reports the miss")
			if info.flanked:
				_check("flank" in mission.hud.status.text.to_lower(), "the shot result retains the flank cue")
		await _await_action()
	_end_phase()
	_check(target.hp == expected_hp and mission.battle.rng.state == die.state and actor.ap == ap - 1, "Fire resolves the displayed odds with exactly one roll and action")
	if mission.tracer.visibility_changed.is_connected(observe_flash):
		mission.tracer.visibility_changed.disconnect(observe_flash)


func _end_turn(expected_round: int) -> void:
	if failures:
		return
	_begin_phase("combat")
	if expected_round == 2:
		# The seeded Sentry takes two corners through the yard before firing.
		observed_move = MoveObservation.new(mission.figures[3])
		observed_move.corner = mission.world_cell(Vector2i(2, 2))
	_button(mission.hud.end_button)
	if _check(mission.battle.side == "enemy" and mission.locked, "end-turn button starts security turn"):
		await _await_action()
		_check(mission.battle.side == "player" and mission.battle.round_number == expected_round, "security completed its turn (expected round %d, got %s round %d)" % [expected_round, mission.battle.side, mission.battle.round_number])
	_end_phase()
	if observed_move:
		_check_move_observation()
		_stop_observing_move()
		await _check_plant(mission.figures[3], mission.battle.units[3].cell)


func _await_action() -> void:
	var deadline := Time.get_ticks_msec() + 25000
	while mission.locked and Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
	_check(not mission.locked, "animation finished and released controls")


func _begin_phase(name_of_phase: String) -> void:
	phase = name_of_phase
	# Skip the first partial frame when entering a measured interval.
	previous_tick = 0


func _end_phase() -> void:
	phase = ""
	previous_tick = 0


func _process(delta: float) -> void:
	if observed_move and delta > 0:
		observed_move.sample(delta)
	if headless or phase.is_empty():
		return
	var now := Time.get_ticks_usec()
	if previous_tick > 0:
		samples[phase].append((now - previous_tick) / 1000.0)
	previous_tick = now
	if not get_window().has_focus():
		was_unfocused = true


func _stats(frames: Array) -> Dictionary:
	if frames.is_empty():
		return {"frames": 0}
	var sorted := frames.duplicate()
	sorted.sort()
	var elapsed_ms := 0.0
	var over := 0
	var over_25 := 0
	var over_33 := 0
	for ms in sorted:
		elapsed_ms += ms
		if ms > FRAME_BUDGET_MS:
			over += 1
		if ms > 25.0:
			over_25 += 1
		if ms > 2.0 * FRAME_BUDGET_MS:
			over_33 += 1
	return {
		"frames": sorted.size(), "elapsed_ms": snappedf(elapsed_ms, 0.01),
		"mean_fps": snappedf(1000.0 * sorted.size() / elapsed_ms, 0.01),
		"p50_ms": sorted[ceili(sorted.size() * 0.50) - 1],
		"p95_ms": sorted[ceili(sorted.size() * 0.95) - 1],
		"p99_ms": sorted[ceili(sorted.size() * 0.99) - 1],
		"over_16_667_ms": over,
		"over_25_ms": over_25, "over_33_333_ms": over_33, "max_ms": sorted.back(),
	}


func _report_frame_times() -> void:
	var window_pixels := get_window().size
	var battlefield_pixels: Vector2i = mission.battlefield_render_size()
	var display := {
		"os": OS.get_name(), "display": DisplayServer.get_name(),
		"screen_pixels": str(DisplayServer.screen_get_size(get_window().current_screen)),
		"window_pixels": str(window_pixels), "scale_3d": get_viewport().scaling_3d_scale,
		"battlefield_pixels": str(battlefield_pixels),
		"adapter": RenderingServer.get_video_adapter_name(), "renderer": RenderingServer.get_current_rendering_method(),
		"window_unfocused_during_samples": was_unfocused,
	}
	var all: Array = []
	for category in samples:
		all.append_array(samples[category])
		display[category] = _stats(samples[category])
	display["all"] = _stats(all)
	print("MISSION FRAME TIMES ", JSON.stringify(display))
	if benchmark_pixels != Vector2i.ZERO:
		var issues := PackedStringArray()
		if window_pixels != BENCHMARK_SIZE or battlefield_pixels != benchmark_pixels:
			issues.append("unexpected window or battlefield resolution")
		if was_unfocused:
			issues.append("window lost focus during sampling")
		if Engine.max_fps != 0 or DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED:
			issues.append("benchmark requires uncapped FPS and disabled VSync")
		for category in samples:
			if samples[category].size() < BENCHMARK_MIN_FRAMES:
				issues.append("%s has fewer than %d samples" % [category, BENCHMARK_MIN_FRAMES])
		var slow_phases := PackedStringArray()
		if issues.is_empty():
			for category in samples:
				var metrics: Dictionary = display[category]
				if metrics.p95_ms > BENCHMARK_P95_MS or metrics.p99_ms > BENCHMARK_P99_MS:
					slow_phases.append(category)
		benchmark_passed = issues.is_empty() and slow_phases.is_empty()
		print("MISSION BENCHMARK ", JSON.stringify({
			"status": "pass" if benchmark_passed else ("fail" if issues.is_empty() else "invalid"),
			"issues": issues, "slow_phases": slow_phases,
			"target_p95_ms": BENCHMARK_P95_MS, "target_p99_ms": BENCHMARK_P99_MS,
		}))

func _finish(report_frames := true) -> void:
	if headless:
		print("MISSION HEADLESS: gameplay checks only; rendering metrics unavailable.")
	elif report_frames:
		_report_frame_times()
	print("MISSION CHECK: %d passed, %d failed" % [checks - failures, failures])
	get_tree().quit(0 if failures == 0 and benchmark_passed else 1)

extends RefCounted
## Exercises the same target list, actor and firing code used by a playable encounter.
const Battle := preload("res://battle.gd")

var mission
var verifier

func run(checks, game) -> void:
	mission = game
	verifier = checks
	mission.hud.close_modal()
	mission._clear_aim()
	for actor in mission.figures:
		mission.remove_child(actor)
		actor.queue_free()
	mission.figures.clear()
	mission.display_hp.clear()
	mission.battle = Battle.new()
	mission.depot.build(mission.battle)
	mission._spawn_figures()
	mission.selected = 2
	mission.locked = false
	mission._refresh()
	# A guard on the far side of each frame should be hittable by the
	# same sight line when the opposing side returns fire.
	for pair in [
		[Vector2i(8,1), Vector2i(11,2)], [Vector2i(8,3), Vector2i(11,2)],
		[Vector2i(9,1), Vector2i(6,2)], [Vector2i(9,3), Vector2i(6,2)],
		[Vector2i(9,6), Vector2i(11,2)], [Vector2i(12,6), Vector2i(11,2)],
		[Vector2i(9,5), Vector2i(11,9)], [Vector2i(12,5), Vector2i(11,9)],
	]:
		await _play_jamb(pair[0], pair[1])
		if verifier.failures:
			return
	# This direct shot grazes the south frame from its exposed side.
	mission.battle._start_side("player")
	_place(2, Vector2i(9,6))
	_place(5, Vector2i(4,5))
	mission.select_unit(2)
	await _settle()
	var direct: Dictionary = mission.battle.shot_info(2, 5)
	if not verifier._check(direct.legal and not direct.via_doorway, "direct jamb shot uses the plain shot label"):
		return
	mission._pose_shot(2, 5, direct)
	await _settle()
	var muzzle: Vector2 = mission.board_point(mission.figures[2].muzzle_position())
	verifier._check(not mission.battle.first_wall_hit(muzzle, direct.target_point).is_finite(),
		"direct muzzle line from the jamb clears the end post")
	mission.figures[2].set_aiming(false)
	# The east wall has no authored opening. Strike an individual face, then
	# play the same corner only after the indicated panels have fallen.
	mission.battle._start_side("player")
	_place(2, Vector2i(13, 3))
	_place(5, Vector2i(11, 2))
	mission.select_unit(2)
	var wall := Vector3i(12, 3, 0)
	var blocked: Dictionary = mission.battle.sight_line(Vector2i(8, 0), Vector2i(9, 1))
	verifier._check(blocked.is_empty(), "no peek through the sealed northwest corner")
	mission._interface_action("grenade")
	mission.click_tile(Vector2i(13, 3), -1, wall)
	var highlighted: Array = mission.aim_data.panels.duplicate()
	verifier._check(highlighted.size() == 3 and mission.aim_data.destroyed.is_empty(),
		"east wall impact previews a panel-only breach on the struck side")
	mission._commit_aim()
	await verifier._await_action()
	for edge: Vector3i in highlighted:
		verifier._check(mission.depot.panels[edge].broken and not mission.battle.wall_edges.has(edge),
			"edge highlight matches the live breach at %s" % edge)
	await _play_jamb(Vector2i(13,1), Vector2i(11,2))

func _place(id: int, cell: Vector2i) -> void:
	var unit: Dictionary = mission.battle.units[id]
	unit.cell = cell
	unit.hp = unit.max_hp
	mission.display_hp[id] = unit.hp
	var actor = mission.figures[id]
	actor.position = mission.world_cell(cell)
	actor.set_aiming(false)
	actor.set_peek(Vector3.ZERO)
	mission._set_terrain_stance(actor, cell)

func _settle() -> void:
	await mission.get_tree().create_timer(0.6).timeout

func _play_jamb(cell: Vector2i, hostile: Vector2i) -> void:
	var board = mission.battle
	var jamb: Dictionary = board.jamb_at(cell)
	var threshold: Vector2i = cell + jamb.tangent
	var far_side: Vector2i = threshold + jamb.normal
	board._start_side("player")
	_place(2, threshold)
	_place(5, hostile)
	mission.select_unit(2)
	await _settle()
	var options: Dictionary = board.movement_options(2)
	var predicted: Array = board.shots_from_tile(2, cell)
	var expected: Dictionary = {}
	for shot: Dictionary in predicted:
		if shot.target == 5:
			expected = shot
	if not verifier._check(options.get(cell) == 1 and expected.get("via_doorway", false)
		and not expected.source_lean.is_zero_approx(), "jamb preview requires a lean at %s" % cell):
		return
	mission._preview_destination(cell, board.path_to(2, cell), false)
	await mission.get_tree().process_frame
	await mission.get_tree().process_frame
	verifier._check(mission.hud.move_panel.size.y < 320, "destination shot list sizes to its content")
	mission.click_tile(cell, -1)
	await verifier._await_action()
	var actor = mission.figures[2]
	await mission.get_tree().process_frame
	await mission.get_tree().process_frame
	var feet: PackedVector3Array = verifier._foot_positions(actor)
	var row: Button = mission.hud.target_rows[2]
	if not verifier._check(row.is_visible_in_tree() and not row.disabled and "Via doorway" in row.text
		and board.units[2].ap == 1 and mission.hud.move_panel.visible and mission.hud.move_panel.size.x >= 325, "arrival shows a selectable doorway shot at %s" % cell):
		return
	var rng_state: int = board.rng.state
	verifier._button(row)
	await _settle()
	var at_aim: PackedVector3Array = verifier._foot_positions(actor)
	verifier._check(mission.aim_target == 5 and mission.aim_data.chance == expected.chance and actor.peek_ready()
		and "Via doorway" in mission.hud.aim_detail.text, "target selection uses the forecast and plays the lean at %s" % cell)
	var target := Vector2(expected.target_point)
	var origin: Vector2 = mission.board_point(actor.muzzle_position())
	var wall: Vector2 = board.first_wall_hit(origin, target)
	var stock: Vector2 = mission.board_point(verifier._bone_point(actor, &"Stock"))
	verifier._check(not wall.is_finite() and not board.first_wall_hit(stock, origin).is_finite(),
		"stock, barrel and sight line clear the jamb at %s (stock %s, muzzle %s toward %s)" % [cell, stock, origin, target])
	verifier._key(KEY_ESCAPE)
	await _settle()
	var rested: PackedVector3Array = verifier._foot_positions(actor)
	var slip := 0.0
	for i in 2:
		slip = maxf(slip, maxf(feet[i].distance_to(at_aim[i]), feet[i].distance_to(rested[i])))
	verifier._check(slip < 0.012 and actor.peek_ready() and board.units[2].cell == cell and board.units[2].ap == 1
		and board.rng.state == rng_state, "cancel preserves both boots, tile, AP and roll at %s (%.1f mm)" % [cell, slip * 1000.0])
	verifier._button(row)
	# Choose a deterministic hit so successful tracer clearance is exercised in both directions.
	board.rng.seed = 1
	while true:
		var state: int = board.rng.state
		if board.rng.randi_range(1, 100) <= expected.chance:
			board.rng.state = state
			break
	var tracer_sample := {}
	var on_flash := func():
		var start: Vector3 = mission.tracer.to_global(Vector3(0,0,0.5))
		var end: Vector3 = mission.tracer.to_global(Vector3(0,0,-0.5))
		tracer_sample["clear"] = not board.first_wall_hit(mission.board_point(start), mission.board_point(end)).is_finite()
		tracer_sample["muzzle"] = start.distance_to(actor.muzzle_position())
	mission.tracer.visibility_changed.connect(on_flash, CONNECT_ONE_SHOT)
	mission._commit_aim()
	await verifier._await_action()
	verifier._check(tracer_sample.get("clear", false) and tracer_sample.get("muzzle", INF) < 0.02
		and board.units[5].hp == board.units[5].max_hp - expected.damage
		and board.units[2].ap == 0 and mission.hud.move_panel.visible and row.disabled,
		"shot clears the jamb at its forecast odds and keeps 0 AP intel at %s" % cell)
	board._start_side("enemy")
	var reverse: Dictionary = board.shot_info(5, 2)
	if not verifier._check(reverse.legal and reverse.cover == 2 and reverse.target_point == expected.source_point
		and reverse.source_point == expected.target_point, "return fire sees the same opening with full cover at %s" % cell):
		return
	var reply: Dictionary = board.attack(5, 2)
	mission._lock_actions()
	await mission._animate_attack(5, 2, reply)
	mission._unlock_actions()
	verifier._check(reply.chance == reverse.chance and board.units[2].cell == cell and actor.peek_ready(),
		"guard returns fire with the displayed modifier at %s" % cell)
	board._start_side("player")
	mission.select_unit(2)
	var crossing: Array = board.path_to(2, far_side)
	verifier._check(crossing == [threshold, far_side], "route turns through the opening at %s" % cell)
	var last_joints := _clearance_points(actor)
	mission.click_tile(far_side, -1)
	var clips := false
	var frames := 0
	var deadline := Time.get_ticks_msec() + 20000
	while mission.locked and Time.get_ticks_msec() < deadline:
		await mission.get_tree().process_frame
		var current := _clearance_points(actor)
		for i in current.size():
			if board.first_wall_hit(last_joints[i], current[i]).is_finite():
				clips = true
		last_joints = current
		frames += 1
	verifier._check(not clips and frames > 0 and not mission.locked, "boots and shoulders clear the frame during the turn at %s" % cell)
	verifier._check(board.units[2].cell == far_side and board.units[2].ap == 1, "crossing charges the displayed AP at %s" % cell)


func _clearance_points(actor) -> PackedVector2Array:
	var points := PackedVector2Array()
	for joint: StringName in [&"FootL", &"FootR", &"ArmL", &"ArmR"]:
		var world: Vector3 = verifier._bone_point(actor, joint)
		points.append(mission.board_point(world))
	return points

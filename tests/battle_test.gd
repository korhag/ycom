extends SceneTree
## Run with: godot --headless --script res://tests/battle_test.gd

const Battle = preload("res://battle.gd")
var failures := 0
var checks := 0


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _initialize() -> void:
	test_paths()
	test_cover_and_sight()
	test_doorway_rules()
	test_destination_intel()
	test_rolls()
	test_blasts()
	test_enemy_blast_choices()
	test_mission_victory()
	test_mission_defeat()
	print("Battle checks: %d passed, %d failed" % [checks - failures, failures])
	quit(0 if failures == 0 else 1)


func test_paths() -> void:
	var battle = Battle.new()
	var reachable: Array = battle.reachable(0)
	var costs: Dictionary = battle.movement_options(0)
	check(not reachable.is_empty() and not reachable.has(Vector2i(3, 8)), "reachable destinations exclude origin")
	check(not battle.move_unit(0, Vector2i(4, 6)), "low cover blocks movement")
	check(not battle.move_unit(0, Vector2i(6, 8)), "living figures block movement")
	check(not battle.move_unit(0, Vector2i(-1, 8)), "out of bounds is unreachable")
	check(not battle.move_unit(0, Vector2i(0, 2)), "movement cannot exceed eight steps")
	check(not battle.move_unit(0, Vector2i(3, 8)), "origin is not a movement action")
	check(not battle.move_unit(3, Vector2i(3, 2)), "opponent cannot move on player turn")
	check(battle.units[0].ap == 2, "failed moves preserve actions")
	for destination: Vector2i in reachable:
		var path: Array = battle.path_to(0, destination)
		check(path.size() > 0 and path.size() <= 8 and path.back() == destination, "preview reaches highlighted tile")
		check(costs[destination] == (1 if path.size() <= 4 else 2), "preview charges the walked distance")
		var previous := Vector2i(3, 8)
		for step: Vector2i in path:
			var span := (step - previous).abs()
			check(span.x + span.y == 1 and battle.can_cross(previous, step) and battle.unit_at(step) < 0, "preview gives traversable adjacent steps")
			previous = step
	check(battle.move_unit(0, Vector2i(3, 4)), "yard approach is reachable")
	check(battle.units[0].ap == 1 and battle.unit_at(Vector2i(3, 4)) == 0, "move costs one action")
	check(not 2 in battle.movement_options(0).values(), "one AP leaves only the first movement tier")
	check(battle.move_unit(0, Vector2i(2, 2)), "second move is available")
	check(battle.reachable(0).is_empty() and battle.attack_preview(0, 3).is_empty(), "exhausted operative cannot move or shoot")
	check(Battle.new().unit_at(Vector2i(3, 8)) == 0, "restart restores original positions")
	for x in [5, 6, 9, 10]:
		battle = Battle.new()
		battle.units[0].cell = Vector2i(1, 9)
		var end := Vector2i(x, 9)
		var expected_cost := 1 if x == 5 else 2
		check(battle.movement_options(0).get(end, 0) == (0 if x == 10 else expected_cost), "exact four/five/eight/nine step range")
		check(battle.move_unit(0, end) == (x < 10) and battle.units[0].ap == (2 if x == 10 else 2 - expected_cost), "movement commit charges the advertised tier")
	battle = Battle.new()
	var detour := Vector2i(7, 8)
	check(battle.path_to(0, detour).size() == 6 and battle.movement_options(0)[detour] == 2, "occupied lane turns a four-tile separation into a six-step dash")
	battle.units[0].ap = 1
	check(not battle.move_unit(0, detour) and battle.units[0].ap == 1, "stale dash cannot commit with one remaining AP")
	battle._hurt(1, 6)
	check(battle.unit_at(Vector2i(6, 8)) == -1 and battle.move_unit(0, detour) and battle.units[0].ap == 0, "a fallen squadmate opens the direct four-step route")
	battle.end_player_turn()
	check(not 2 in battle.movement_options(3).values(), "guard AI plans one action per move")


func test_cover_and_sight() -> void:
	var battle = Battle.new()
	var guard_cell := Vector2i(4, 2)
	check(battle.cover_edges(guard_cell) == {Vector2i.UP: 2, Vector2i.DOWN: 1}, "tram and barrier protect different edges of the Sentry")
	check(battle.cover_edges(Vector2i(4, 3)).is_empty(), "obstacle cells cannot be occupied for cover")
	check(battle.cover_edges(Vector2i(-1, 0)).is_empty(), "outside cells never show shields")
	var frontal: Dictionary = battle.shot_info(0, 3)
	check(frontal.legal and frontal.cover == 1 and frontal.chance == 45 and frontal.damage == 3, "seven-tile frontal shot pays 20 for range and 20 for half cover")
	check(not frontal.flanked and not frontal.exposed and frontal.reason == "Half cover", "the target marker has one consistent state")
	check(battle.attack_preview(2, 3).is_empty(), "out-of-range targets are unavailable")
	check(battle.attack_preview(0, 1).is_empty(), "cannot shoot a friendly soldier")
	check(not battle.shot_info(-1, -1).legal, "absent target cannot be fired at")
	battle.units[0].carbines = 0
	check(battle.attack(0, 3).is_empty() and battle.blast_preview(0, Vector2i(7, 5), "drum").is_empty() and battle.units[0].ap == 2,
		"firing at a guard or a drum requires a carried carbine")
	battle.units[0].carbines = 1

	battle.units[0].cell = Vector2i(10, 2)
	var flank: Dictionary = battle.shot_info(0, 3)
	check(flank.legal and flank.flanked and not flank.exposed and flank.cover == 0 and flank.chance == 80, "workshop doorway bypasses both protected Sentry edges")
	battle.units[0].cell = Vector2i(9, 7)
	battle.units[5].cell = Vector2i(11, 5)
	var grazing: Dictionary = battle.shot_info(0, 5)
	check(grazing.legal and grazing.cover == 0 and grazing.chance == 80 and grazing.via_doorway, "soldier standing in the two-tile threshold is exposed across the opening")
	battle.units[0].cell = Vector2i(6, 5)
	check(battle.shot_info(0, 5).reason == "No line of sight", "shooting directly through the workshop wall reports blocked sight")

	battle.units[0].cell = Vector2i(3, 5)
	battle.units[5].cell = Vector2i(3, 7)
	var exposed: Dictionary = battle.shot_info(0, 5)
	check(exposed.exposed and not exposed.flanked and exposed.chance == 85, "open ground has no flank bonus")
	battle.units[5].cell = Vector2i(3, 4)
	battle.units[0].cell = Vector2i(2, 4)
	check(battle.shot_info(0, 5).chance == 95, "close flanking shot reaches 95 percent")


func test_doorway_rules() -> void:
	var battle = Battle.new()
	# The occupied tile map has only props. Both cells beside each panel
	# stand on the grid, and the edge blocks a step in either direction.
	check(not "wall" in battle.blocks.values() and battle.wall_edges.size() == 15, "the workshop has 15 individually addressable wall panels")
	for edge: Vector3i in battle.wall_edges:
		var a := Vector2i(edge.x, edge.y)
		var b := a + (Vector2i.RIGHT if edge.z == 0 else Vector2i.DOWN)
		check(not battle.can_cross(a, b) and not battle.can_cross(b, a), "intact edge blocks both directions " + str(edge))
		if not battle.blocks.has(a) and not battle.blocks.has(b):
			check(battle.cover_edges(a).get(b-a, 0) == 2 and battle.cover_edges(b).get(a-b, 0) == 2, "full shields on both sides of " + str(edge))
	for pair in [[Vector2i(8, 2), Vector2i(9, 2)], [Vector2i(10, 5), Vector2i(10, 6)], [Vector2i(11, 5), Vector2i(11, 6)]]:
		for side in 2:
			battle = Battle.new()
			var a: Vector2i = pair[side]
			var b: Vector2i = pair[1 - side]
			battle.units[0].cell = a
			check(battle.can_cross(a, b) and battle.path_to(0, b) == [b], "opening crosses in one previewed step")
			check(battle.move_unit(0, b) and battle.units[0].ap == 1, "opening consumes exact advertised AP")
	battle = Battle.new()
	# The opposite cell at (9,4) contains the cabinet. Use the panel one
	# step north, where a route can go around the western doorway instead.
	battle.units[0].cell = Vector2i(8, 3)
	check(battle.path_to(0, Vector2i(9, 3)) == [Vector2i(8, 2), Vector2i(9, 2), Vector2i(9, 3)], "opposite jamb face takes the three-step doorway detour")
	var positions := [
		[Vector2i(8, 1), Vector2i(11, 2)], [Vector2i(8, 3), Vector2i(11, 2)],
		[Vector2i(9, 1), Vector2i(6, 2)], [Vector2i(9, 3), Vector2i(6, 2)],
		[Vector2i(9, 6), Vector2i(11, 2)], [Vector2i(12, 6), Vector2i(11, 2)],
		[Vector2i(9, 5), Vector2i(11, 8)], [Vector2i(12, 5), Vector2i(11, 8)],
		[Vector2i(8, 3), Vector2i(9, 3)],
	]
	for pair in positions:
		battle = Battle.new()
		var a: Vector2i = pair[0]
		var b: Vector2i = pair[1]
		battle.units[0].cell = a
		battle.units[5].cell = b
		var before := battle.rng.state as int
		var preview := intel_for(battle, 0, a, 5)
		var outgoing: Dictionary = battle.attack(0, 5)
		check(preview.get("via_doorway", false) and outgoing.get("chance") == preview.get("chance") and outgoing.get("source_lean", Vector2.ZERO) != Vector2.ZERO, "peek preview matches shot at " + str(a))
		if outgoing.is_empty():
			continue
		check(battle.first_wall_hit(outgoing.source_point, outgoing.target_point) == Vector2.INF, "exposed segment clears physical panel")
		check(battle.first_wall_hit(outgoing.source_point - outgoing.source_lean, outgoing.target_point) != Vector2.INF, "resting sight is blocked before lean")
		check(battle.units[0].cell == a and battle.units[0].ap == 1 and battle.rng.state != before, "shot leaves original tile and charges one AP")
		battle.end_player_turn()
		var incoming: Dictionary = battle.shot_info(5, 0)
		check(incoming.legal and incoming.cover == 2 and incoming.via_doorway, "return fire uses full cover at " + str(a))
		check(incoming.source_point == outgoing.target_point and incoming.target_point == outgoing.source_point and incoming.target_lean == outgoing.source_lean, "same doorway sight line in reverse")
	battle = Battle.new()
	battle.units[5].cell = Vector2i(9, 6)
	battle.units[0].cell = Vector2i(9, 8)
	check(battle.shot_info(0, 5).flanked and not battle.shot_info(0, 5).via_doorway, "friendly on exposed side flanks the jamb")
	check(battle.sight_line(Vector2i(8, 0), Vector2i(9, 1)).is_empty(), "sealed northwest corner blocks even a diagonal")
	check(battle.sight_line(Vector2i(8, 4), Vector2i(10, 4)).is_empty(), "a continuous panel never grants a lean")
	battle = Battle.new()
	var edge := Vector3i(12, 3, 0)
	battle.units[2].cell = Vector2i(11, 3)
	check(battle.panel_landing(2, edge) == Vector2i(12, 3), "grenade against inside face lands on inside tile")
	battle.units[2].cell = Vector2i(13, 3)
	check(battle.panel_landing(2, edge) == Vector2i(13, 3), "outside face lands on outside tile")
	var snapshot: Dictionary = battle.wall_edges.duplicate()
	var preview: Dictionary = battle.blast_preview(2, Vector2i(13, 3), "grenade", edge)
	check(preview.panels == [Vector3i(12, 2, 0), edge, Vector3i(12, 4, 0)] and battle.wall_edges == snapshot and preview.destroyed.is_empty(), "panel-only blast highlights precisely three edges and preserves terrain")
	var result: Dictionary = battle.commit_blast(2, preview.cell, "grenade", edge)
	check(result == preview and battle.can_cross(Vector2i(12, 3), Vector2i(13, 3)), "panel-only blast opens the selected crossing")
	for key: Vector3i in snapshot:
		check(battle.wall_edges.has(key) == (key not in result.panels), "blast removes exactly its previewed panels")
	battle.units[0].cell = Vector2i(13, 1)
	battle.units[5].cell = Vector2i(11, 2)
	var breach: Dictionary = battle.shot_info(0, 5)
	check(breach.via_doorway and breach.source_lean != Vector2.ZERO and battle.jamb_at(Vector2i(13, 1)).edge == Vector3i(12, 1, 0), "fresh opening supplies a new intact jamb for peeking")
	check(Battle.new().sight_line(Vector2i(13, 1), Vector2i(11, 2)).is_empty(), "restart seals the new opening")


func intel_for(battle, id: int, cell: Vector2i, target: int) -> Dictionary:
	for row in battle.shots_from_tile(id, cell):
		if row.target == target:
			return row
	return {}


func test_destination_intel() -> void:
	var battle = Battle.new()
	var dest := Vector2i(3, 4)
	var units_before: Array = battle.units.duplicate(true)
	var blocks_before: Dictionary = battle.blocks.duplicate()
	var rng_before: int = battle.rng.state
	var preview := intel_for(battle, 0, dest, 3)
	check(preview.legal and preview.distance == 3 and preview.cover == 1 and preview.chance == 65, "destination uses its own direction and range against the guard")
	check(battle.units == units_before and battle.blocks == blocks_before and battle.rng.state == rng_before and battle.side == "player", "inspection preserves actors, AP, terrain, turn and rolls")
	check(battle.move_unit(0, dest), "arrive at the inspected one-AP destination")
	var actual: Dictionary = battle.shot_info(0, 3)
	for key in actual:
		check(preview[key] == actual[key], "post-move shot matches destination intel for " + key)
	battle.units[0].ap = 0
	check(not battle.shot_info(0, 3).legal and intel_for(battle, 0, dest, 3).chance == preview.chance, "exhausted crew can inspect geometry without receiving a free shot")
	battle.units[5].cell = Vector2i(13, 9)
	var distant := intel_for(battle, 0, Vector2i(0, 9), 5)
	check(distant.visible and not distant.legal and distant.reason == "Out of range" and distant.distance == 13 and distant.chance == 0, "a visible distant guard retains distance and has no odds")
	battle._hurt(5, 5)
	check(intel_for(battle, 0, Vector2i(0, 9), 5).is_empty(), "a fallen guard vanishes from targeting intel")
	check(battle.shots_from_tile(0, Vector2i(-1, 2)).is_empty() and battle.shots_from_tile(0, Vector2i(9, 4)).is_empty(), "off-board cells and bulky props have no destination intel")
	check(battle.shots_from_tile(0, battle.units[3].cell).is_empty(), "a living guard occupies its own cell")
	battle = Battle.new()
	var ivo_cell: Vector2i = battle.units[2].cell
	check(intel_for(battle, 2, ivo_cell, 4).is_empty(), "opaque workshop panels hide a guard")
	battle.commit_blast(2, Vector2i(8, 5), "grenade")
	check(intel_for(battle, 2, ivo_cell, 4).chance == battle.shot_info(2, 4).chance and battle.shot_info(2, 4).legal, "a breach immediately reveals the guard at the real shot odds")
	var flank := intel_for(battle, 0, Vector2i(10, 2), 3)
	check(flank.flanked and flank.chance == 80, "hypothetical shot from doorway sees the Sentry's unprotected side")


func set_next_roll(battle: RefCounted, value: int) -> void:
	# Find a generator state whose real next die value exercises this boundary.
	for i in 10000:
		var state: int = battle.rng.state
		if battle.rng.randi_range(1, 100) == value:
			battle.rng.state = state
			return
	check(false, "could not find roll %d" % value)


func test_rolls() -> void:
	for value in [45, 46]:
		var battle = Battle.new()
		battle.rng.seed = 8924
		set_next_roll(battle, value)
		var state: int = battle.rng.state
		var expected := RandomNumberGenerator.new()
		expected.state = state
		expected.randi_range(1, 100)
		var hp: int = battle.units[3].hp
		for i in 4:
			battle.attack_preview(0, 3)
			battle.shot_info(0, 3)
			battle.attack(0, 0)
		check(battle.rng.state == state and battle.units[0].ap == 2, "preview, cancellation, and illegal shots spend no roll or action")
		var result: Dictionary = battle.attack(0, 3)
		check(result.roll == value and result.hit == (value <= result.chance), "trigger uses exactly the shown percentage on roll %d" % value)
		check(battle.units[0].ap == 1 and battle.rng.state == expected.state, "one legal trigger spends one action and one roll")
		check(battle.units[3].hp == hp - (3 if value == 45 else 0), "hits apply displayed damage and misses do no damage")


func test_blasts() -> void:
	var battle = Battle.new()
	var unit: Dictionary = battle.units[2]
	check(unit.grenades == 1 and battle.units[4].grenades == 1 and battle.units[0].grenades == 0, "only Ivo and Warden carry grenades")
	check(battle.move_unit(1, Vector2i(7, 6)), "Vale enters the overlapping blast zones")
	battle.units[3].cell = Vector2i(6, 5)
	var panel := Vector3i(9, 5, 1)
	var wall: Vector2i = battle.panel_landing(2, panel)
	var initial_walls: Dictionary = battle.wall_edges.duplicate()
	var initial_blocks: Dictionary = battle.blocks.duplicate()
	var initial_rng: int = battle.rng.state
	var preview: Dictionary = battle.blast_preview(2, wall, "grenade", panel)
	check(preview.centers.size() == 3 and preview.centers.front() == wall, "direct panel aim reaches both fuel drums")
	check(preview.units.size() == 2 and preview.units.has(1) and preview.units.has(3), "friendly and hostile appear exactly once in blast preview")
	check(preview.panels.has(panel) and preview.destroyed.has(Vector2i(7, 4)), "wall and nearby crate are previewed for destruction")
	check(unit.ap == 2 and unit.grenades == 1 and battle.blocks == initial_blocks and battle.wall_edges == initial_walls and battle.rng.state == initial_rng, "blast preview leaves terrain, ammunition, AP and RNG untouched")
	check(battle.commit_blast(0, wall, "grenade").is_empty(), "unit without grenade cannot throw")
	check(battle.commit_blast(2, Vector2i(-1, 0), "grenade").is_empty(), "out-of-bounds grenade is rejected")
	check(battle.commit_blast(2, Vector2i(3, 9), "grenade").is_empty(), "cannot throw farther than five tiles")
	var result: Dictionary = battle.commit_blast(2, wall, "grenade", panel)
	check(result == preview and unit.grenades == 0 and unit.ap == 1, "one action resolves the exact preview and expends one grenade")
	check(battle.units[1].hp == 3 and battle.units[3].hp == 2, "overlapping chain damages both sides exactly once")
	for cell in result.destroyed:
		check(not battle.blocks.has(cell), "destroyed terrain leaves the occupancy map")
	check(not battle.cover_edges(Vector2i(7, 6)).has(Vector2i.RIGHT), "the destroyed drum's shield disappears immediately")
	check(battle.can_cross(wall, Vector2i(9, 5)) and not battle.path_to(1, wall).is_empty(), "the destroyed wall can be traversed immediately")
	check(battle.commit_blast(2, wall, "grenade").is_empty() and unit.ap == 1, "cannot spend the same grenade twice")

	battle = Battle.new()
	check(battle.blocks == initial_blocks and battle.wall_edges == initial_walls and battle.units[2].grenades == 1, "restart restores all terrain and grenades")
	# A separate fixture cuts a straight line through the eastern workshop entrance.
	battle.units[0].cell = Vector2i(9, 8)
	battle.units[5].cell = Vector2i(9, 3)
	check(not battle.shot_info(0, 5).legal, "intact wall blocks direct fire along the column")
	var breach: Dictionary = battle.commit_blast(2, Vector2i(9, 6), "grenade", panel)
	check(not breach.is_empty() and battle.shot_info(0, 5).legal, "destroying the panel opens the same line of sight")
	battle = Battle.new()
	battle.units[2].cell = Vector2i(3, 2)
	var train_blast: Dictionary = battle.commit_blast(2, Vector2i(3, 1), "grenade")
	check(not train_blast.is_empty() and battle.blocks.get(Vector2i(3, 1)) == "tram" and not train_blast.destroyed.has(Vector2i(3, 1)), "tram survives a direct blast")
	battle = Battle.new()
	var drum := Vector2i(7, 5)
	check(battle.blast_preview(0, drum, "drum").centers.size() == 2, "a visible drum previews both linked explosions")
	battle.commit_blast(0, drum, "drum")
	check(battle.units[0].ap == 1 and battle.commit_blast(0, drum, "drum").is_empty(), "shooting a drum costs one AP and it cannot detonate again")
	battle = Battle.new()
	for id in 6:
		battle.units[id].cell = [Vector2i(6,4), Vector2i(6,5), Vector2i(7,6), Vector2i(9,7), Vector2i(8,7), Vector2i(6,6)][id]
		battle.units[id].hp = 3
	battle.commit_blast(0, drum, "drum")
	check(battle.side == "lost", "simultaneous elimination of everyone is a loss")
	check(battle.blast_preview(0, drum, "drum").is_empty(), "game-over locks explosives")


func test_enemy_blast_choices() -> void:
	var battle = Battle.new()
	battle.units[0].cell = Vector2i(7, 6)
	battle.units[1].cell = Vector2i(9, 6)
	battle.end_player_turn()
	var action: Dictionary = battle.next_enemy_action()
	check(action.kind == "blast" and action.mode == "drum" and action.units.has(0) and action.units.has(1), "security shoots a drum when it hits two crew")
	battle = Battle.new()
	battle.end_player_turn()
	battle.units[3].ap = 0
	battle.units[0].cell = Vector2i(7, 2)
	# Put the Warden and adjacent guards near a lone target, with the target in a
	# clear adjacent tile. Every blast in the best rifle shot's vicinity would
	# expose guards. A cheap safe throw elsewhere is still allowed by the rules.
	battle.units[3].cell = Vector2i(6, 2)
	battle.units[5].cell = Vector2i(8, 2)
	action = battle.next_enemy_action()
	if action.kind == "blast":
		check(action.units.all(func(id): return id < 3), "enemy seeks a blast placement that spares friendly guards")
	else:
		check(battle.units[4].grenades == 1, "Warden retains grenade when a blast would hit friendly guards")


func finish_enemy_phase(battle: RefCounted) -> Array:
	var actions: Array = []
	battle.end_player_turn()
	while battle.side == "enemy" and actions.size() < 7:
		var action: Dictionary = battle.next_enemy_action()
		if action.is_empty():
			break
		actions.append(action)
	check(battle.side != "enemy" and actions.size() <= 6, "opponent phase always terminates within its AP budget")
	return actions


func test_mission_victory() -> void:
	var battle = Battle.new()
	battle.rng.seed = 69
	check(battle.move_unit(1, Vector2i(7, 6)), "Vale approaches the drum yard")
	check(battle.commit_blast(2, Vector2i(9, 6), "grenade", Vector3i(9, 5, 1)).units == [1], "Ivo opens the workshop, catching Vale")
	check(battle.move_unit(0, Vector2i(3, 4)), "Mira advances into cover")
	var hits := 0
	for id in 3:
		if battle.attack(id, 4).hit:
			hits += 1
	check(hits == 1 and battle.units[4].hp == 2, "round one resolves the seeded attacks")
	var actions := finish_enemy_phase(battle)
	check(actions.any(func(action): return action.kind == "blast" and action.mode == "grenade"), "Warden uses his grenade")
	check(battle.round_number == 2 and battle.units[0].ap == 2, "new round restores living squad actions")
	check(battle.attack(0, 4).hit and battle.attack(0, 3).hit, "Mira trades shots across the yard")
	check(battle.move_unit(2, Vector2i(8, 6)) and battle.attack(2, 5).hit, "Ivo crosses a destroyed drum tile and fires")
	finish_enemy_phase(battle)
	check(battle.attack(2, 5).hit and battle.attack(2, 3).hit, "Ivo secures the depot")
	check(battle.side == "won" and battle.next_enemy_action().is_empty(), "victory locks enemy interactions")
	check(battle.reachable(2).is_empty() and battle.attack_preview(2, 3).is_empty(), "victory locks squad actions")
	battle.end_player_turn()
	check(battle.side == "won", "end turn cannot restart a completed encounter")


func test_mission_defeat() -> void:
	var battle = Battle.new()
	battle.rng.seed = 1
	for round_index in range(12):
		if battle.side != "player":
			break
		finish_enemy_phase(battle)
	check(battle.side == "lost", "a squad which never acts eventually loses the mission")
	check(battle.next_enemy_action().is_empty(), "AI stops after defeat")

extends RefCounted
## Rules for the depot encounter. Coordinates use (column, row).

const WIDTH := 14
const HEIGHT := 10
const MOVE_STEPS := 4
const SHOT_RANGE := 8
const ACTIONS := 2
const GRENADE_RANGE := 5
const BLAST_DAMAGE := 3
const DRUM_CELLS := [Vector2i(7, 5), Vector2i(8, 6)]
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]

const NO_EDGE := Vector3i(-1, -1, -1)
# Geometry in tile units. A panel is 0.42 m thick on the 1.6 m grid.
const WALL_HALF_DEPTH := 0.13125
const WALL_HALF_LENGTH := 0.522
const JAMB_LEAN := 0.19

var blocks: Dictionary = {}
# The footprint includes the original openings. Removing a live panel creates
# another aperture on this same footprint, including after a chained blast.
var wall_edges: Dictionary[Vector3i, bool] = {}
var _wall_shapes: Dictionary[Vector3i, AABB] = {}
var _tram_shape := AABB()
var units: Array = []
var round_number := 1
var side := "player"
var rng := RandomNumberGenerator.new()


func _init() -> void:
	rng.randomize()
	for x in range(8):
		for z in range(2):
			blocks[Vector2i(x, z)] = "tram"
	_tram_shape = AABB(Vector3(-0.5, -1, -0.5), Vector3(8, 2, 2))
	for row in range(1, 6):
		_add_panel(Vector3i(8, row, 0), row != 2)
		_add_panel(Vector3i(12, row, 0), true)
	for col in range(9, 13):
		_add_panel(Vector3i(col, 0, 1), true)
		_add_panel(Vector3i(col, 5, 1), col not in [10, 11])
	blocks[Vector2i(10, 1)] = "bench"
	for cell in [Vector2i(12, 1), Vector2i(9, 4)]:
		blocks[cell] = "cabinet"
	for cell in [Vector2i(3, 3), Vector2i(4, 3), Vector2i(4, 6), Vector2i(5, 6)]:
		blocks[cell] = "barrier"
	for cell in [Vector2i(7, 4), Vector2i(1, 5), Vector2i(10, 7)]:
		blocks[cell] = "crate"
	for cell in DRUM_CELLS:
		blocks[cell] = "drum"
	_add_unit("Mira", Vector2i(3, 8), false, 0, "Mira “Switch” Voss")
	_add_unit("Vale", Vector2i(6, 8), false, 0, "Vale Ortiz")
	_add_unit("Ivo", Vector2i(10, 8), false, 1, "Ivo “Relay” Marin")
	_add_unit("Sentry", Vector2i(4, 2), true)
	_add_unit("Warden", Vector2i(7, 3), true, 1)
	_add_unit("Lookout", Vector2i(11, 2), true)


func _add_unit(display_name: String, cell: Vector2i, hostile: bool, grenades := 0, full_name := "") -> void:
	var health := 5 if hostile else 6
	units.append({
		"id": units.size(), "name": display_name, "cell": cell, "hostile": hostile,
		"full_name": display_name if full_name.is_empty() else full_name,
		"carbines": 1, "grenades": grenades,
		"max_hp": health, "hp": health, "alive": true, "ap": 0 if hostile else ACTIONS,
	})


static func edge_key(a: Vector2i, b: Vector2i) -> Vector3i:
	var low := a.min(b)
	return Vector3i(low.x, low.y, 0 if a.y == b.y else 1)


static func edge_center(edge: Vector3i) -> Vector2:
	return Vector2(edge.x + 0.5, edge.y) if edge.z == 0 else Vector2(edge.x, edge.y + 0.5)


func _add_panel(edge: Vector3i, intact: bool) -> void:
	var center := edge_center(edge)
	var half := Vector2(WALL_HALF_DEPTH, WALL_HALF_LENGTH) if edge.z == 0 else Vector2(WALL_HALF_LENGTH, WALL_HALF_DEPTH)
	_wall_shapes[edge] = AABB(Vector3(center.x - half.x, -1.0, center.y - half.y), Vector3(2 * half.x, 2, 2 * half.y))
	if intact:
		wall_edges[edge] = true


func can_cross(a: Vector2i, b: Vector2i) -> bool:
	return _distance(a, b) == 1 and _on_board(a) and _on_board(b) and not blocks.has(a) and not blocks.has(b) and not wall_edges.has(edge_key(a, b))


func jamb_at(cell: Vector2i) -> Dictionary:
	if not _on_board(cell) or blocks.has(cell):
		return {}
	for normal: Vector2i in DIRECTIONS:
		var panel := edge_key(cell, cell + normal)
		if not wall_edges.has(panel):
			continue
		var along := Vector2i.DOWN if panel.z == 0 else Vector2i.RIGHT
		for tangent: Vector2i in [-along, along]:
			var opening := panel + Vector3i(tangent.x, tangent.y, 0)
			if _wall_shapes.has(opening) and not wall_edges.has(opening):
				return {"edge": panel, "opening": opening, "normal": normal, "tangent": tangent,
					"offset": Vector2(normal) * 0.16 + Vector2(tangent) * 0.34}
	return {}


func unit_at(cell: Vector2i) -> int:
	for unit in units:
		if unit.alive and unit.cell == cell:
			return unit.id
	return -1


func cover_edges(cell: Vector2i) -> Dictionary:
	var edges := {}
	if not _on_board(cell) or blocks.has(cell):
		return edges
	for direction: Vector2i in DIRECTIONS:
		var neighbor := cell + direction
		if wall_edges.has(edge_key(cell, neighbor)):
			edges[direction] = 2
		elif blocks.has(neighbor):
			edges[direction] = 2 if _opaque(neighbor) else 1
	return edges


func is_cover(cell: Vector2i) -> bool:
	return not cover_edges(cell).is_empty()


func _on_board(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < WIDTH and cell.y < HEIGHT


func _can_act(id: int) -> bool:
	if id < 0 or id >= units.size() or side not in ["player", "enemy"]:
		return false
	var unit: Dictionary = units[id]
	return unit.alive and unit.ap > 0 and unit.hostile == (side == "enemy")


# One breadth-first traversal yields both the AP tiers and the shortest paths
# around occupied cells. Enemy actions plan one move at a time.
func _movement_tree(id: int, parents: Dictionary) -> Dictionary[Vector2i, int]:
	var costs: Dictionary[Vector2i, int] = {}
	if not _can_act(id):
		return costs
	var origin: Vector2i = units[id].cell
	parents[origin] = origin
	var frontier: Array[Vector2i] = [origin]
	var budget: int = 1 if units[id].hostile else units[id].ap
	for distance in range(1, budget * MOVE_STEPS + 1):
		var cost := ceili(float(distance) / MOVE_STEPS)
		var next_frontier: Array[Vector2i] = []
		for cell in frontier:
			for direction: Vector2i in DIRECTIONS:
				var neighbor := cell + direction
				if parents.has(neighbor) or not can_cross(cell, neighbor) or unit_at(neighbor) >= 0:
					continue
				parents[neighbor] = cell
				costs[neighbor] = cost
				next_frontier.append(neighbor)
		frontier = next_frontier
	return costs


func movement_options(id: int) -> Dictionary[Vector2i, int]:
	return _movement_tree(id, {})


func reachable(id: int) -> Array:
	return movement_options(id).keys()


func path_to(id: int, dest: Vector2i) -> Array:
	var parents := {}
	if not _movement_tree(id, parents).has(dest):
		return []
	var path: Array[Vector2i] = []
	var cell := dest
	while cell != units[id].cell:
		path.append(cell)
		cell = parents[cell]
	path.reverse()
	return path


func move_unit(id: int, dest: Vector2i) -> bool:
	var cost: int = movement_options(id).get(dest, 0)
	if cost == 0:
		return false
	units[id].cell = dest
	units[id].ap -= cost
	return true


func _distance(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


func _opaque(cell: Vector2i) -> bool:
	return blocks.get(cell, "") == "tram"


static func _on_floor(p: Vector2) -> Vector3:
	return Vector3(p.x, 0, p.y)


# Returns the first face hit. Visual misses use the same panel thickness and
# end caps as visibility, so a wide miss can leave a mark on the jamb.
func first_wall_hit(start: Vector2, finish: Vector2) -> Vector2:
	var a := _on_floor(start)
	var b := _on_floor(finish)
	var closest := INF
	var hit := Vector2.INF
	for edge: Vector3i in wall_edges:
		var intersection = _wall_shapes[edge].intersects_segment(a, b)
		if intersection != null:
			var distance := a.distance_squared_to(intersection)
			if distance < closest:
				hit = Vector2(intersection.x, intersection.z)
				closest = distance
	return hit


func _clear_segment(a: Vector2, b: Vector2, endpoint_on_tram := false, impact_panel := NO_EDGE) -> bool:
	var start := _on_floor(a)
	var finish := _on_floor(b)
	var tram_hit = _tram_shape.intersects_segment(start, finish)
	if tram_hit != null:
		if not endpoint_on_tram:
			return false
		# A direct grenade can reach the first tram cell in its path.
		if absf(tram_hit.x - b.x) > 0.5001 or absf(tram_hit.z - b.y) > 0.5001:
			return false
	for edge: Vector3i in wall_edges:
		if edge != impact_panel and _wall_shapes[edge].intersects_segment(start, finish) != null:
			return false
	return true


func _crosses_aperture(a: Vector2, b: Vector2, opening: Vector3i) -> bool:
	var center := edge_center(opening)
	var axis := opening.z
	# Intersect the plane strictly between the two endpoints. Exclude a ray
	# running along the wall, and a ray that only touches the corner post.
	var da := a[axis] - center[axis]
	var db := b[axis] - center[axis]
	if da * db >= 0.0:
		return false
	var crossing := a.lerp(b, da / (da - db))
	return absf(crossing[1 - axis] - center[1 - axis]) <= 0.5


func sight_line(from: Vector2i, to: Vector2i) -> Dictionary:
	# Always break ties with the same map ordering, including when the
	# opposing side returns fire from the other end of this exact segment.
	var reverse := from.x > to.x or (from.x == to.x and from.y > to.y)
	var first := to if reverse else from
	var last := from if reverse else to
	var jamb_a := jamb_at(first)
	var jamb_b := jamb_at(last)
	var rest_a := Vector2(first) + Vector2(jamb_a.get("offset", Vector2.ZERO))
	var rest_b := Vector2(last) + Vector2(jamb_b.get("offset", Vector2.ZERO))
	for mask in 4:
		var lean_a := Vector2.ZERO
		var lean_b := Vector2.ZERO
		if mask & 1:
			if jamb_a.is_empty():
				continue
			lean_a = Vector2(jamb_a.tangent) * JAMB_LEAN
		if mask & 2:
			if jamb_b.is_empty():
				continue
			lean_b = Vector2(jamb_b.tangent) * JAMB_LEAN
		var a := rest_a + lean_a
		var b := rest_b + lean_b
		if not _clear_segment(a, b):
			continue
		if mask & 1 and not _crosses_aperture(a, b, jamb_a.opening):
			continue
		if mask & 2 and not _crosses_aperture(a, b, jamb_b.opening):
			continue
		var via := mask != 0
		if not via:
			for opening: Vector3i in _wall_shapes:
				if not wall_edges.has(opening) and _crosses_aperture(a, b, opening):
					via = true
					break
		return {"source_point": b if reverse else a, "target_point": a if reverse else b,
			"source_lean": lean_b if reverse else lean_a, "target_lean": lean_a if reverse else lean_b,
			"via_doorway": via}
	return {}


func _cover_towards(edges: Dictionary, approach: Vector2i) -> int:
	var tier := 0
	if absi(approach.x) >= absi(approach.y):
		tier = edges.get(Vector2i(signi(approach.x), 0), 0)
	if absi(approach.y) >= absi(approach.x):
		tier = maxi(tier, edges.get(Vector2i(0, signi(approach.y)), 0))
	return tier


func _target_cover(cell: Vector2i, source: Vector2i, sight: Dictionary, edges: Dictionary) -> int:
	var prop_edges := {}
	for direction: Vector2i in edges:
		var edge := edge_key(cell, cell + direction)
		if not wall_edges.has(edge):
			prop_edges[direction] = edges[direction]
			continue
		# A grazing shot may see the exposed shoulder even though the
		# masonry masks the center. A bypass from the open side can flank.
		var from := _on_floor(sight.source_point)
		if _wall_shapes[edge].intersects_segment(from, _on_floor(Vector2(cell))) != null:
			return 2
	return _cover_towards(prop_edges, source - cell)


func _unavailable(reason: String) -> Dictionary:
	return {"visible": false, "legal": false, "reason": reason, "chance": 0, "damage": 0, "cover": 0, "covered": false, "flanked": false, "exposed": false}


func _shot_from(id: int, from: Vector2i, target: int) -> Dictionary:
	if units[id].carbines <= 0:
		return _unavailable("No carbine")
	var to: Vector2i = units[target].cell
	var distance := _distance(from, to)
	var sight := sight_line(from, to)
	if sight.is_empty():
		return _unavailable("No line of sight")
	var in_range := distance <= SHOT_RANGE
	var edges := cover_edges(to)
	var cover := _target_cover(to, from, sight, edges)
	var flanked := cover == 0 and not edges.is_empty()
	var range_penalty := 5 * maxi(0, distance - 3)
	var chance := clampi(85 - range_penalty - 20 * cover + (10 if flanked else 0), 10, 95)
	var damage := 2 if units[id].hostile else 3
	var reason: String = "Flanked" if flanked else ["Exposed", "Half cover", "Full cover"][cover]
	return {
		"visible": true, "legal": in_range, "reason": reason if in_range else "Out of range",
		"cover_status": reason,
		"chance": chance if in_range else 0, "damage": damage if in_range else 0,
		"cover": cover, "covered": cover > 0, "flanked": flanked, "exposed": edges.is_empty(),
		"range_penalty": range_penalty, "distance": distance,
	}.merged(sight)


# Dashing can spend the final AP. The destination still has a sight line and
# a projected shot chance even when the actor must wait until next round.
func shots_from_tile(id: int, cell: Vector2i) -> Array[Dictionary]:
	var shots: Array[Dictionary] = []
	if id < 0 or id >= units.size() or not units[id].alive or not _on_board(cell) or blocks.has(cell):
		return shots
	var occupant := unit_at(cell)
	if occupant >= 0 and occupant != id:
		return shots
	for opponent in units:
		if not opponent.alive or opponent.hostile == units[id].hostile:
			continue
		var shot := _shot_from(id, cell, opponent.id)
		if shot.visible:
			shot.target = opponent.id
			shot.name = opponent.name
			shots.append(shot)
	return shots


func shot_info(id: int, target: int) -> Dictionary:
	if id < 0 or id >= units.size() or target < 0 or target >= units.size():
		return _unavailable("No target")
	if not units[target].alive or units[id].hostile == units[target].hostile:
		return _unavailable("No hostile target")
	if not _can_act(id):
		return _unavailable("No action available")
	return _shot_from(id, units[id].cell, target)


func attack_preview(id: int, target: int) -> Dictionary:
	var info := shot_info(id, target)
	return info if info.legal else {}


func _hurt(id: int, damage: int) -> void:
	var unit: Dictionary = units[id]
	unit.hp = maxi(0, unit.hp - damage)
	if unit.hp == 0:
		unit.alive = false
		unit.ap = 0


func _check_outcome() -> void:
	var has_crew := false
	var has_guards := false
	for unit in units:
		if unit.alive:
			if unit.hostile:
				has_guards = true
			else:
				has_crew = true
	if not has_crew:
		side = "lost"
	elif not has_guards:
		side = "won"


func attack(id: int, target: int) -> Dictionary:
	var result := attack_preview(id, target)
	if result.is_empty():
		return {}
	units[id].ap -= 1
	result.roll = rng.randi_range(1, 100)
	result.hit = result.roll <= result.chance
	if result.hit:
		_hurt(target, result.damage)
		_check_outcome()
	return result


func panel_landing(id: int, edge: Vector3i) -> Vector2i:
	var near := Vector2i(edge.x, edge.y)
	var normal := Vector2i.RIGHT if edge.z == 0 else Vector2i.DOWN
	if not wall_edges.has(edge) or id < 0 or id >= units.size():
		return Vector2i(-1, -1)
	var origin: Vector2i = units[id].cell
	return near + normal if origin[edge.z] > near[edge.z] else near


func blast_preview(id: int, cell: Vector2i, kind: String, panel := NO_EDGE) -> Dictionary:
	if panel != NO_EDGE:
		if kind != "grenade":
			return {}
		cell = panel_landing(id, panel)
	if not _can_act(id) or not _on_board(cell):
		return {}
	var origin: Vector2i = units[id].cell
	if kind == "grenade":
		if units[id].grenades == 0 or _distance(origin, cell) > GRENADE_RANGE:
			return {}
	elif kind == "drum":
		if units[id].carbines <= 0 or blocks.get(cell, "") != "drum" or _distance(origin, cell) > SHOT_RANGE:
			return {}
	else:
		return {}
	var sight := {}
	if kind == "drum":
		sight = sight_line(origin, cell)
		if sight.is_empty():
			return {}
	else:
		var from := Vector2(origin) + Vector2(jamb_at(origin).get("offset", Vector2.ZERO))
		var to := Vector2(cell) if panel == NO_EDGE else edge_center(panel)
		if not _clear_segment(from, to, panel == NO_EDGE and _opaque(cell), panel):
			return {}
	# Build the chain against intact terrain, before anything is removed.
	# Dictionaries retain insertion order and keep overlap from counting twice.
	var centers: Array[Vector2i] = [cell]
	var affected := {}
	var destroyed: Array[Vector2i] = []
	var index := 0
	while index < centers.size():
		var center := centers[index]
		index += 1
		for y in range(-1, 2):
			for x in range(-1, 2):
				var tile := center + Vector2i(x, y)
				if not _on_board(tile) or affected.has(tile):
					continue
				affected[tile] = true
				var obstacle: String = blocks.get(tile, "")
				if obstacle != "" and obstacle != "tram":
					destroyed.append(tile)
				if obstacle == "drum" and tile != cell:
					centers.append(tile)
	var panels: Array[Vector3i] = []
	for edge: Vector3i in wall_edges:
		var near := Vector2i(edge.x, edge.y)
		var far := near + (Vector2i.RIGHT if edge.z == 0 else Vector2i.DOWN)
		if affected.has(near) or affected.has(far):
			panels.append(edge)
	var victims: Array[int] = []
	for unit in units:
		if unit.alive and affected.has(unit.cell):
			victims.append(unit.id)
	return {"cell": cell, "mode": kind, "cells": affected.keys(), "units": victims,
		"destroyed": destroyed, "panels": panels, "panel": panel, "centers": centers, "damage": BLAST_DAMAGE}.merged(sight)


func commit_blast(id: int, cell: Vector2i, kind: String, panel := NO_EDGE) -> Dictionary:
	var result := blast_preview(id, cell, kind, panel)
	if result.is_empty():
		return {}
	units[id].ap -= 1
	if kind == "grenade":
		units[id].grenades -= 1
	for tile: Vector2i in result.destroyed:
		blocks.erase(tile)
	for edge: Vector3i in result.panels:
		wall_edges.erase(edge)
	for victim: int in result.units:
		_hurt(victim, BLAST_DAMAGE)
	_check_outcome()
	return result


func end_player_turn() -> void:
	if side == "player":
		_start_side("enemy")


func _start_side(next_side: String) -> void:
	side = next_side
	for unit in units:
		unit.ap = ACTIONS if unit.alive and unit.hostile == (side == "enemy") else 0


func _best_shot(id: int, from: Vector2i) -> Dictionary:
	var best := {"score": 0, "target": -1}
	for target in units:
		if not target.alive or target.hostile:
			continue
		var preview := _shot_from(id, from, target.id)
		if not preview.legal:
			continue
		var score: int = mini(preview.damage, target.hp) * preview.chance
		if preview.damage >= target.hp:
			score += preview.chance
		if score > best.score:
			best = {"score": score, "target": target.id}
	return best


func _distances_to_squad() -> Dictionary:
	# Real walk distances lead the security crew through the workshop doors.
	var distances := {}
	var queue: Array[Vector2i] = []
	for unit in units:
		if unit.alive and not unit.hostile:
			distances[unit.cell] = 0
			queue.append(unit.cell)
	var index := 0
	while index < queue.size():
		var cell := queue[index]
		index += 1
		for direction: Vector2i in DIRECTIONS:
			var next := cell + direction
			if not distances.has(next) and can_cross(cell, next):
				distances[next] = distances[cell] + 1
				queue.append(next)
	return distances


func _position_score(cell: Vector2i, shot: Dictionary, distances: Dictionary) -> int:
	var score: int = shot.score - 3 * int(distances.get(cell, WIDTH + HEIGHT))
	var edges := cover_edges(cell)
	for ally in units:
		if ally.alive and not ally.hostile:
			if _distance(cell, ally.cell) <= SHOT_RANGE:
				var sight := sight_line(ally.cell, cell)
				if not sight.is_empty():
					score -= 12 * (2 - _target_cover(cell, ally.cell, sight, edges))
	return score


func _best_blast(id: int, shot_score: int) -> Dictionary:
	# A damaging grenade lands on/next to a squad member, or triggers a drum.
	# Evaluate these few candidates rather than simulating every map tile.
	var landings := {}
	if units[id].grenades > 0:
		for unit in units:
			if unit.hostile or not unit.alive:
				continue
			for y in range(-1, 2):
				for x in range(-1, 2):
					landings[unit.cell + Vector2i(x, y)] = true
		# A grenade beside a drum may reach a chain around an opaque corner.
		for drum: Vector2i in DRUM_CELLS:
			if blocks.has(drum):
				for y in range(-1, 2):
					for x in range(-1, 2):
						landings[drum + Vector2i(x, y)] = true
	var best := {}
	var best_score := shot_score
	for kind in ["drum", "grenade"]:
		var candidates: Array = DRUM_CELLS if kind == "drum" else landings.keys()
		for cell: Vector2i in candidates:
			var preview := blast_preview(id, cell, kind)
			if preview.is_empty():
				continue
			var score := -45 if kind == "grenade" else 0
			for victim: int in preview.units:
				var unit: Dictionary = units[victim]
				var value := 100 * mini(BLAST_DAMAGE, unit.hp)
				if unit.hp <= BLAST_DAMAGE:
					value += 100
				score += -2 * value if unit.hostile else value
			if score > best_score:
				best_score = score
				best = preview
	return best


func next_enemy_action() -> Dictionary:
	if side != "enemy":
		return {}
	for unit in units:
		var id: int = unit.id
		if not _can_act(id):
			continue
		var origin: Vector2i = unit.cell
		var shot := _best_shot(id, origin)
		var blast := _best_blast(id, shot.score)
		if not blast.is_empty():
			var result := commit_blast(id, blast.cell, blast.mode)
			result.merge({"kind": "blast", "id": id})
			return result
		if unit.ap == ACTIONS or shot.target < 0:
			var distances := _distances_to_squad()
			var best_score := _position_score(origin, shot, distances)
			# Spend an action to reposition only for a meaningful improvement.
			if shot.target >= 0:
				best_score += 25
			var destination := origin
			for cell: Vector2i in reachable(id):
				var score := _position_score(cell, _best_shot(id, cell), distances)
				if score > best_score:
					destination = cell
					best_score = score
			if destination != origin:
				var path := path_to(id, destination)
				move_unit(id, destination)
				return {"kind": "move", "id": id, "path": path}
		if shot.target >= 0:
			var result := attack(id, shot.target)
			result.merge({"kind": "attack", "id": id, "target": shot.target})
			return result
		unit.ap = 0
	round_number += 1
	_start_side("player")
	return {}

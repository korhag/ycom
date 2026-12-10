extends Node3D
## Depth-tested markings on the depot floor. Camera movement only changes their projection.

const NEAR := Color("#73cec6")
const FAR := Color("#edb266")
const AIM := Color("#f5d69a")
const DANGER := Color("#ef8871")
const INK := Color("#23312e")
const UP := Vector3.UP
const FLOOR := 0.041

var range_mesh := MeshInstance3D.new()
var preview_mesh := MeshInstance3D.new()
var equipment_range_mesh := MeshInstance3D.new()
var rings: Array[MeshInstance3D] = []
var active_ring: ArrayMesh
var danger_ring: ArrayMesh
var material := StandardMaterial3D.new()
var last_range: Array = []
var last_preview: Array = []
var last_equipment_range: Array = []

class InkBatch:
	var vertices := PackedVector3Array()
	var colors := PackedColorArray()

	func triangle(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
		vertices.append(a)
		vertices.append(b)
		vertices.append(c)
		colors.append(color)
		colors.append(color)
		colors.append(color)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
		triangle(a, b, c, color)
		triangle(a, c, d, color)

	func line(a: Vector3, b: Vector3, width: float, color: Color, normal := Vector3.UP) -> void:
		var side := (b - a).cross(normal).normalized() * width * 0.5
		quad(a + side, a - side, b - side, b + side, color)

	func ring(center: Vector3, radius: float, width: float, color: Color) -> void:
		var a := Vector3.RIGHT
		for index in range(1, 41):
			var angle := index * TAU / 40.0
			var b := Vector3(cos(angle), 0.0, sin(angle))
			quad(center + a * (radius - width), center + a * radius,
				center + b * radius, center + b * (radius - width), color)
			a = b

	func mesh() -> ArrayMesh:
		if vertices.is_empty():
			return null
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_COLOR] = colors
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return result

func _ready() -> void:
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.render_priority = 3
	range_mesh.name = "MovementBoundaries"
	preview_mesh.name = "RouteCoverAndBlast"
	equipment_range_mesh.name = "EquipmentRange"
	_add_marker(range_mesh)
	_add_marker(preview_mesh)
	_add_marker(equipment_range_mesh)
	var selected := InkBatch.new()
	selected.ring(UP * FLOOR, 0.60, 0.076, Color(INK, 0.80))
	selected.ring(UP * FLOOR, 0.584, 0.036, AIM)
	active_ring = selected.mesh()
	var endangered := InkBatch.new()
	endangered.ring(UP * FLOOR, 0.68, 0.083, INK)
	endangered.ring(UP * FLOOR, 0.66, 0.049, DANGER)
	danger_ring = endangered.mesh()

func _add_marker(marker: MeshInstance3D) -> void:
	marker.material_override = material
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(marker)

func update_board(mission: Node3D, choosing: bool, blast: Dictionary) -> void:
	var origin: Vector2i = mission.battle.units[mission.selected].cell
	_update_equipment_range(mission, choosing, origin)
	var movement: bool = choosing and mission.aim_mode in ["", "move"]
	range_mesh.visible = movement and not mission.move_costs.is_empty()
	if range_mesh.visible:
		var key := [origin, mission.battle.units[mission.selected].ap, mission.move_costs.hash()]
		if key != last_range:
			last_range = key
			range_mesh.mesh = _make_range(mission, origin)
	preview_mesh.visible = choosing
	if choosing:
		var key := [origin, movement, mission.battle.units[mission.selected].ap, mission.route.hash(), blast.hash(), mission.battle.blocks.hash(), mission.battle.wall_edges.hash()]
		if key != last_preview:
			last_preview = key
			preview_mesh.mesh = _make_preview(mission, origin, movement, blast)
	for unit: Dictionary in mission.battle.units:
		var id: int = unit.id
		if id == rings.size():
			var marker := MeshInstance3D.new()
			marker.name = "Ring%d" % id
			_add_marker(marker)
			rings.append(marker)
		var at_risk: bool = not blast.is_empty() and id in blast.units
		var selected: bool = mission.battle.side == "player" and id == mission.selected
		var ring := rings[id]
		ring.visible = mission.display_hp[id] > 0 and (at_risk or selected)
		if ring.visible:
			ring.mesh = danger_ring if at_risk else active_ring
			ring.position = mission.figures[id].position

func _update_equipment_range(mission: Node3D, choosing: bool, origin: Vector2i) -> void:
	var item: String = mission.equipment_hover
	var distance := 0
	if choosing and item == "carbine" and not mission.hud.carbine_button.disabled:
		distance = mission.battle.SHOT_RANGE
	elif choosing and item == "grenade" and not mission.hud.grenade_button.disabled:
		distance = mission.battle.GRENADE_RANGE
	equipment_range_mesh.visible = distance > 0
	if distance == 0:
		return
	var key := [origin, distance]
	if key != last_equipment_range:
		last_equipment_range = key
		var ink := InkBatch.new()
		var center: Vector3 = mission.world_cell(origin) + UP * FLOOR
		var radius: float = distance * mission.TILE
		ink.ring(center, radius, 0.14, Color(INK, 0.90))
		ink.ring(center, radius - 0.035, 0.07, AIM)
		equipment_range_mesh.mesh = ink.mesh()

func _make_range(mission: Node3D, origin: Vector2i) -> ArrayMesh:
	var ink := InkBatch.new()
	var near_color := FAR if mission.battle.units[mission.selected].ap == 1 else NEAR
	var costs: Dictionary = mission.move_costs.duplicate()
	costs[origin] = 1
	for cell: Vector2i in costs:
		var cost: int = costs[cell]
		var center: Vector3 = mission.world_cell(cell) + UP * FLOOR
		for offset: Vector2i in mission.battle.DIRECTIONS:
			var adjacent: int = costs.get(cell + offset, 0)
			if adjacent == cost or (cost == 2 and adjacent == 1):
				continue
			var outward := Vector3(offset.x, 0.0, offset.y)
			var along := outward.cross(UP)
			var edge: Vector3 = center + outward * mission.TILE * 0.5
			var first: Vector3 = edge - along * mission.TILE * 0.5
			var last: Vector3 = edge + along * mission.TILE * 0.5
			if cost == 1:
				ink.line(first, last, 0.116, Color(INK, 0.88))
				ink.line(first, last, 0.068, near_color)
			else:
				for dash in 3:
					var a := first.lerp(last, (dash + 0.08) / 3.0)
					var b := first.lerp(last, (dash + 0.78) / 3.0)
					ink.line(a, b, 0.122, Color(INK, 0.90))
					ink.line(a, b, 0.070, FAR)
	return ink.mesh()

func _make_preview(mission: Node3D, origin: Vector2i, movement: bool, blast: Dictionary) -> ArrayMesh:
	var ink := InkBatch.new()
	var near_color := FAR if mission.battle.units[mission.selected].ap == 1 else NEAR
	if not blast.is_empty():
		_draw_blast(ink, mission, blast)
	_draw_cover(ink, mission, origin)
	if movement and not mission.route.is_empty():
		var start: Vector3 = mission.world_cell(origin) + UP * FLOOR
		var previous := start
		var steps_per_action: int = mission.battle.MOVE_STEPS
		for index in mission.route.size():
			var next: Vector3 = mission.world_cell(mission.route[index]) + UP * FLOOR
			var color := near_color if index < steps_per_action else FAR
			ink.line(previous, next, 0.146, INK)
			ink.line(previous, next, 0.085, color)
			if index + 1 == steps_per_action and mission.route.size() > steps_per_action:
				ink.ring(next, 0.17, 0.062, FAR)
			previous = next
		var destination: Vector2i = mission.route.back()
		var tint := near_color if mission.route.size() <= steps_per_action else FAR
		for direction: Vector2i in mission.battle.DIRECTIONS:
			var axis := Vector3(direction.x, 0, direction.y)
			var edge := previous + axis * 0.63
			var along := axis.cross(UP)
			ink.line(edge - along * 0.63, edge + along * 0.63, 0.132, INK)
			ink.line(edge - along * 0.63, edge + along * 0.63, 0.078, tint)
		_draw_cover(ink, mission, destination)
	return ink.mesh()

func _draw_cover(ink: InkBatch, mission: Node3D, cell: Vector2i) -> void:
	var center: Vector3 = mission.world_cell(cell) + UP * FLOOR
	var right: Vector3 = mission.camera.global_basis.x
	var away: Vector3 = -mission.camera.global_basis.z.slide(UP).normalized()
	var edges: Dictionary = mission.battle.cover_edges(cell)
	for direction: Vector2i in edges:
		var outward := Vector3(direction.x, 0.0, direction.y)
		var across := outward.cross(UP)
		var edge := center + outward * 0.72
		ink.line(edge - across * 0.45, edge + across * 0.45, 0.056, NEAR)
		# A crest lying inside the tile points toward the bottom of the screen.
		var p := center + outward * 0.48
		var a := p - right * 0.135 + away * 0.17
		var b := p + right * 0.135 + away * 0.17
		var c := p + right * 0.115 - away * 0.055
		var d := p - away * 0.22
		var e := p - right * 0.115 - away * 0.055
		var full: bool = edges[direction] == 2
		ink.quad(a, b, c, e, NEAR if full else INK)
		ink.triangle(e, c, d, NEAR)
		for pair: Array in [[a,b], [b,c], [c,d], [d,e], [e,a]]:
			ink.line(pair[0], pair[1], 0.025, NEAR)

func _draw_blast(ink: InkBatch, mission: Node3D, blast: Dictionary) -> void:
	var floor_height := UP * FLOOR
	for cell: Vector2i in blast.cells:
		var center: Vector3 = mission.world_cell(cell) + floor_height
		var x := Vector3.RIGHT * 0.78
		var z := Vector3.BACK * 0.78
		ink.quad(center - x - z, center + x - z, center + x + z, center - x + z,
			Color(FAR, 0.32 if cell in blast.destroyed else 0.15))
		for direction: Vector2i in mission.battle.DIRECTIONS:
			if cell + direction not in blast.cells:
				var n := Vector3(direction.x, 0.0, direction.y)
				var edge := center + n * 0.78
				var span := n.cross(UP) * 0.78
				ink.line(edge - span, edge + span, 0.054, FAR)
	for cell: Vector2i in blast.centers:
		ink.ring(mission.world_cell(cell) + floor_height, 0.40, 0.052, FAR)
	# Mark the surface facing the camera. Other geometry can still obscure it.
	var back: Vector3 = mission.camera.global_basis.z
	var right: Vector3 = mission.camera.global_basis.x
	var up: Vector3 = mission.camera.global_basis.y
	var damaged: Array = []
	for cell: Vector2i in blast.destroyed:
		damaged.append(mission.depot.pieces[cell])
	for edge: Vector3i in blast.panels:
		var panel = mission.depot.panels[edge]
		damaged.append(panel)
		var panel_center: Vector3 = mission.world_point(mission.battle.edge_center(edge))
		var tangent := Vector3.BACK if edge.z == 0 else Vector3.RIGHT
		var normal := tangent.cross(UP)
		for sign_side: float in [-1.0, 1.0]:
			var at := panel_center + normal * sign_side * 0.23 + UP * 0.38
			ink.line(at - tangent * 0.75, at + tangent * 0.75, 0.085, FAR, normal)
	for piece in damaged:
		var bounds: AABB = piece.low_bounds if piece.cut_away else piece.pick_bounds
		var center := bounds.get_center()
		var surface = bounds.intersects_ray(center + back * 12.0, -back)
		if surface != null:
			var p: Vector3 = surface + back * 0.024
			ink.line(p + right * 0.065 + up * 0.15, p - right * 0.04, 0.044, FAR, back)
			ink.line(p - right * 0.04, p + right * 0.045, 0.044, FAR, back)
			ink.line(p + right * 0.045, p - right * 0.065 - up * 0.15, 0.044, FAR, back)

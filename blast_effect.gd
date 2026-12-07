extends Node3D
## Three mesh draws cover a grenade and both drums. The shader animates the particles.
const BLAST_SHADER := preload("res://art/blast.gdshader")
const DURATION := 0.67
const CAPACITY := 3
const PUFFS := 5
const FRAGMENTS := 10

var bursts: Array[MeshInstance3D] = []
var materials: Array[ShaderMaterial] = []
var ages := PackedFloat32Array()
var active := 0
var warmup := 2

func _ready() -> void:
	var cards := _make_cards()
	for i in CAPACITY:
		var mat := ShaderMaterial.new()
		mat.shader = BLAST_SHADER
		mat.set_shader_parameter("age", -1.0)
		mat.set_shader_parameter("phase", float(i) * 1.93)
		materials.append(mat)
		var burst := MeshInstance3D.new()
		burst.mesh = cards
		burst.material_override = mat
		burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		burst.custom_aabb = AABB(Vector3(-3.2, -0.8, -3.2), Vector3(6.4, 4.5, 6.4))
		# Submit the transparent geometry over the yard during mission startup.
		burst.position = Vector3(9, 0, 7)
		add_child(burst)
		bursts.append(burst)
		ages.append(0.0)

func _make_cards() -> ArrayMesh:
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var particle := PackedVector2Array()
	var corners := [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.ONE, Vector2.DOWN]
	for i in 1 + PUFFS + FRAGMENTS:
		var kind := 0 if i == 0 else (1 if i <= PUFFS else 2)
		for corner: Vector2 in corners:
			vertices.append(Vector3(corner.x - 0.5, corner.y - 0.5, 0))
			uv.append(corner)
			particle.append(Vector2(i, kind))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = particle
	var cards := ArrayMesh.new()
	cards.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return cards

func play(cells: Array, tile_size: float) -> void:
	warmup = 0
	active = mini(cells.size(), CAPACITY)
	for i in CAPACITY:
		bursts[i].visible = i < active
		if i < active:
			var cell: Vector2i = cells[i]
			bursts[i].position = Vector3(cell.x * tile_size, 0.05, cell.y * tile_size)
			ages[i] = -0.045 * i
			materials[i].set_shader_parameter("age", ages[i])
	set_process(active > 0)

func _process(delta: float) -> void:
	if warmup > 0:
		warmup -= 1
		if warmup == 0:
			for burst in bursts:
				burst.hide()
			set_process(false)
		return
	var finished := true
	for i in active:
		ages[i] += delta
		if ages[i] < DURATION:
			materials[i].set_shader_parameter("age", ages[i])
			finished = false
		else:
			bursts[i].hide()
	if finished:
		active = 0
		set_process(false)

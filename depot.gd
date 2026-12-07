extends Node3D
## Fixed scenery is batched. Props and edge-mounted wall panels can break independently.
const TILE := 1.6
const BlastEffect := preload("res://blast_effect.gd")
const ATLAS := preload("res://art/depot_surface.jpg")
const GROUND_MARKS := preload("res://art/depot_marks.png")
const PAINT := 0
const PLASTER := 1
const PAVING := 2
const WOOD := 3
const GLASS := 4
const GRILLE := 5
const TREAD := 6
const STEEL := 7
const ROUTE := 8
const WORKS := 9
const EMBLEM := 10
const WARNING_SIGN := 11
const BRICK := 12
const RUBBER := 13
const HAZARD := 15
const CREAM := Color("#d9c59c")
const TEAL := Color("#377b79")
const IRON := Color("#454e50")
const DARK := Color("#313a40")
const STEEL_EDGE := Color("#939d9a")
const YELLOW := Color("#b68e49")
const RED := Color("#a54e42")

class Batch:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colours := PackedColorArray()
	var uv := PackedVector2Array()

	func vertex(p: Vector3, n: Vector3, c: Color, coord: Vector2, tile: int) -> void:
		vertices.append(p)
		normals.append(n)
		colours.append(c)
		# Half-texel gutters keep coloured signage from bleeding into adjacent materials.
		var offset := Vector2(tile % 4, floori(tile / 4.0))
		uv.append((offset + Vector2.ONE * 0.012 + coord * 0.976) * 0.25)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color, tile: int) -> void:
		var n := -(b-a).cross(d-a).normalized()
		vertex(a,n,tint,Vector2.ZERO,tile)
		vertex(b,n,tint,Vector2.RIGHT,tile)
		vertex(c,n,tint,Vector2.ONE,tile)
		vertex(a,n,tint,Vector2.ZERO,tile)
		vertex(c,n,tint,Vector2.ONE,tile)
		vertex(d,n,tint,Vector2.DOWN,tile)

	func triangle(a: Vector3, b: Vector3, c: Vector3, tint: Color, tile: int) -> void:
		var n := -(b-a).cross(c-a).normalized()
		vertex(a,n,tint,Vector2.ZERO,tile)
		vertex(b,n,tint,Vector2.RIGHT,tile)
		vertex(c,n,tint,Vector2.ONE,tile)

	func make_resource(mat: Material) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colours
		arrays[Mesh.ARRAY_TEX_UV] = uv
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, mat)
		return mesh

	func make_mesh(mat: Material) -> MeshInstance3D:
		var result := MeshInstance3D.new()
		result.mesh = make_resource(mat)
		return result

var batch := Batch.new()
var shade := Batch.new()
var marks := Batch.new()
var material := StandardMaterial3D.new()
class Piece:
	var kind: String
	var node: MeshInstance3D
	var intact: Mesh
	var low: Mesh
	var rubble: Mesh
	var upper_bounds: AABB
	var pick_bounds: AABB
	var low_bounds: AABB
	var cut_away := false
	var broken := false
	var contact := -1

var pieces: Dictionary[Vector2i, Piece] = {}
var tram_bounds: AABB
var panels: Dictionary[Vector3i, Piece] = {}
var assembling: Piece
var contact_transforms: Array[Transform3D] = []
var contact_colors := PackedColorArray()
var contact_pool: MultiMesh
var blast_effect: BlastEffect
var rng := RandomNumberGenerator.new()
var origin := Vector3.ZERO
var rotation_y := 0.0

func _pos(x: float, y: float, z: float) -> Vector3:
	if rotation_y == 0.0:
		return origin + Vector3(x,y,z)
	return origin + Vector3(x,y,z).rotated(Vector3.UP,rotation_y)

func _box(x: float, y: float, z: float, w: float, h: float, d: float, color: Color, tex: int = PAINT) -> void:
	var x0 := x-w*0.5
	var x1 := x+w*0.5
	var y0 := y-h*0.5
	var y1 := y+h*0.5
	var z0 := z-d*0.5
	var z1 := z+d*0.5
	var a := _pos(x0,y1,z0)
	var b := _pos(x1,y1,z0)
	var c := _pos(x1,y1,z1)
	var e := _pos(x0,y1,z1)
	var f := _pos(x0,y0,z0)
	var g := _pos(x1,y0,z0)
	var k := _pos(x1,y0,z1)
	var m := _pos(x0,y0,z1)
	batch.quad(a,b,c,e,color,tex)
	batch.quad(e,c,k,m,color,tex)
	batch.quad(c,b,g,k,color,tex)
	batch.quad(b,a,f,g,color,tex)
	batch.quad(a,e,m,f,color,tex)
	batch.quad(m,k,g,f,color,tex)

func _ring(w: float,d: float,cut: float) -> Array[Vector2]:
	var x := w*0.5
	var z := d*0.5
	var k := minf(cut,minf(x,z)*0.8)
	return [Vector2(-x+k,-z),Vector2(x-k,-z),Vector2(x,-z+k),Vector2(x,z-k),Vector2(x-k,z),Vector2(-x+k,z),Vector2(-x,z-k),Vector2(-x,-z+k)]

func _rim(x: float, y: float, z: float, ring: Array[Vector2]) -> Array[Vector3]:
	var result: Array[Vector3] = []
	for p in ring:
		result.append(_pos(x+p.x,y,z+p.y))
	return result

func _sides(top: Array[Vector3], low: Array[Vector3], col: Color, tex: int) -> void:
	for i in top.size():
		var j := (i+1)%top.size()
		batch.quad(top[j],top[i],low[i],low[j],col,tex)

## A tapered eight-sided extrusion, with a narrow, sun-catching bevel around its top.
func _shell(x: float, y: float, z: float, w: float, h: float, d: float, col: Color, cut: float = 0.08, inset: float = 0.035, tex: int = PAINT) -> void:
	var bevel := minf(inset,minf(w,minf(h,d))*0.28)
	var corners := _ring(w,d,cut)
	var low := _rim(x,y-h*0.5,z,corners)
	var shoulder := _rim(x,y+h*0.5-bevel,z,corners)
	var top := _rim(x,y+h*0.5,z,_ring(w-2.0*bevel,d-2.0*bevel,maxf(0.01,cut-bevel)))
	_sides(shoulder,low,col,tex)
	_sides(top,shoulder,col.lightened(0.045),tex)
	for i in range(1,top.size()-1):
		batch.triangle(top[0],top[i],top[i+1],col,tex)

func _tube(start: Vector3, end: Vector3, radius: float, col: Color, sides: int = 10, tex: int = STEEL) -> void:
	var a := _pos(start.x,start.y,start.z)
	var b := _pos(end.x,end.y,end.z)
	var axis := (b-a).normalized()
	var ref := Vector3.RIGHT if absf(axis.dot(Vector3.UP))>0.85 else Vector3.UP
	var u := axis.cross(ref).normalized()
	var v := u.cross(axis)
	var low: Array[Vector3] = []
	var high: Array[Vector3] = []
	for i in sides:
		var angle := TAU*i/sides
		var offset := (u*cos(angle) + v*sin(angle))*radius
		low.append(a+offset)
		high.append(b+offset)
	_sides(high,low,col,tex)
	for i in sides:
		var j := (i+1)%sides
		batch.triangle(b,high[i],high[j],col,tex)
		batch.triangle(a,low[j],low[i],col,tex)

func _sign_front(x: float,y: float,z: float,w: float,h: float,tile: int,col: Color = Color.WHITE) -> void:
	batch.quad(_pos(x-w/2,y+h/2,z),_pos(x+w/2,y+h/2,z),_pos(x+w/2,y-h/2,z),_pos(x-w/2,y-h/2,z),col,tile)

func _sign_end(x: float,y: float,z: float,w: float,h: float,tile: int,col: Color = Color.WHITE) -> void:
	batch.quad(_pos(x,y+h/2,z+w/2),_pos(x,y+h/2,z-w/2),_pos(x,y-h/2,z-w/2),_pos(x,y-h/2,z+w/2),col,tile)

func _ground_mark(x: float,z: float,w: float,d: float,col: Color,y: float = 0.013,tex: int = PAINT) -> void:
	batch.quad(_pos(x-w/2,y,z-d/2),_pos(x+w/2,y,z-d/2),_pos(x+w/2,y,z+d/2),_pos(x-w/2,y,z+d/2),col,tex)

func _contact(x: float,z: float,w: float,d: float,density: float) -> void:
	if assembling != null:
		assembling.contact = contact_transforms.size()
		var basis := Basis(Vector3.UP, rotation_y) * Basis.from_scale(Vector3(w, 1.0, d))
		contact_transforms.append(Transform3D(basis, _pos(x, 0, z)))
		contact_colors.append(Color(1, 1, 1, density))
		return
	var inner := Color(0.07,0.09,0.10,density)
	var outer := Color(0.07,0.09,0.10,0)
	var n := Vector3.UP
	var center := _pos(x,0.023,z)
	for i in 24:
		var a := TAU*i/24.0
		var b := TAU*(i+1)/24.0
		var va := Vector3(cos(a)*w*0.5,0,sin(a)*d*0.5).rotated(Vector3.UP,rotation_y)
		var vb := Vector3(cos(b)*w*0.5,0,sin(b)*d*0.5).rotated(Vector3.UP,rotation_y)
		for pair in [[Vector3.ZERO,inner],[va*0.72,inner],[vb*0.72,inner],[va*0.72,inner],[va,outer],[vb,outer],[va*0.72,inner],[vb,outer],[vb*0.72,inner]]:
			shade.vertex(center + pair[0],n,pair[1],Vector2.ZERO,0)

func build(battle) -> void:
	var blocks: Dictionary = battle.blocks
	for node in get_children():
		remove_child(node)
		node.queue_free()
	pieces.clear()
	tram_bounds = AABB()
	panels.clear()
	contact_transforms.clear()
	contact_colors.clear()
	contact_pool = null
	rng.seed = 15017
	batch = Batch.new()
	shade = Batch.new()
	marks = Batch.new()
	material.albedo_texture = ATLAS
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = 0.83
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	origin = Vector3.ZERO
	rotation_y = 0
	_yard_floor()
	var scenery := batch
	var tram_cells: Array[Vector2i] = []
	for cell: Vector2i in blocks:
		if blocks[cell] == "tram":
			tram_cells.append(cell)
			continue
		origin = Vector3(cell.x*TILE,0,cell.y*TILE)
		rotation_y = 0
		var piece := Piece.new()
		piece.kind = blocks[cell]
		assembling = piece
		batch = Batch.new()
		match piece.kind:
			"crate": _crate(cell)
			"barrier": _barrier()
			"cabinet": _cabinet()
			"bench": _bench()
			"drum": _drum()
			_: continue
		_finish_piece(piece, cell)
		pieces[cell] = piece
	for edge: Vector3i in battle.wall_edges:
		var center: Vector2 = battle.edge_center(edge)
		origin = Vector3(center.x * TILE, 0.0, center.y * TILE)
		var piece := Piece.new()
		piece.kind = "wall"
		assembling = piece
		batch = Batch.new()
		_wall(battle.wall_edges, edge, piece)
		_finish_piece(piece, Vector2i(edge.x, edge.y))
		panels[edge] = piece
	assembling = null
	batch = scenery
	if not tram_cells.is_empty():
		var first: Vector2i = tram_cells[0]
		var last := first
		for cell: Vector2i in tram_cells:
			first = first.min(cell)
			last = last.max(cell)
		var size := last-first+Vector2i.ONE
		origin = Vector3((first.x+last.x)*TILE/2.0,0,(first.y+last.y)*TILE/2.0)
		rotation_y = 0
		var carriage_size := Vector3(size.x*TILE - 0.38, 2.89, size.y*TILE - 0.38)
		tram_bounds = AABB(origin - Vector3(carriage_size.x * 0.5, -0.06, carriage_size.z * 0.5), carriage_size)
		_tram(carriage_size.x, carriage_size.z)
	origin = Vector3.ZERO
	rotation_y = 0
	var fixed := batch.make_mesh(material)
	fixed.name = "DepotGeometry"
	add_child(fixed)
	var shadow_mat := StandardMaterial3D.new()
	shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_mat.vertex_color_use_as_albedo = true
	shadow_mat.vertex_color_is_srgb = true
	if not shade.vertices.is_empty():
		var contacts := shade.make_mesh(shadow_mat)
		contacts.name = "ContactShadows"
		contacts.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(contacts)
	if not contact_transforms.is_empty():
		shade = Batch.new()
		_contact(0, 0, 1, 1, 1)
		contact_pool = MultiMesh.new()
		contact_pool.transform_format = MultiMesh.TRANSFORM_3D
		contact_pool.use_colors = true
		contact_pool.mesh = shade.make_resource(shadow_mat)
		contact_pool.instance_count = contact_transforms.size()
		for i in contact_transforms.size():
			contact_pool.set_instance_transform(i, contact_transforms[i])
			contact_pool.set_instance_color(i, contact_colors[i])
		var instanced := MultiMeshInstance3D.new()
		instanced.name = "PropContactShadows"
		instanced.multimesh = contact_pool
		instanced.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instanced)
	blast_effect = BlastEffect.new()
	blast_effect.name = "BlastEffect"
	add_child(blast_effect)
	var paint_mat := StandardMaterial3D.new()
	paint_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	paint_mat.albedo_texture = GROUND_MARKS
	paint_mat.roughness = 1.0
	paint_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var paint := marks.make_mesh(paint_mat)
	paint.name = "WornFloorMarkings"
	paint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(paint)
	# Meshes own their packed buffers after submission.
	batch = Batch.new()
	shade = Batch.new()
	marks = Batch.new()

func _finish_piece(piece: Piece, cell: Vector2i) -> void:
	piece.node = batch.make_mesh(material)
	piece.node.name = "%s_%d_%d" % [piece.kind.capitalize(), cell.x, cell.y]
	piece.intact = piece.node.mesh
	piece.pick_bounds = piece.intact.get_aabb()
	add_child(piece.node)
	batch = Batch.new()
	_rubble(piece.kind, cell)
	piece.rubble = batch.make_resource(material)

func _yard_floor() -> void:
	var w := TILE*14
	var d := TILE*10
	var cx := (w-TILE)/2
	var cz := (d-TILE)/2
	_box(cx,-0.26,cz,w+0.10,0.38,d+0.10,Color("#585957"),PAVING)
	for x in 14:
		for z in 10:
			var interior := x >= 9 and x <= 12 and z >= 1 and z <= 5
			var base := Color("#938b7c") if interior else Color("#818585")
			var tint := base.lerp(Color("#aba18a"),rng.randf_range(0.0,0.19)).darkened(rng.randf_range(0.0,0.055))
			origin = Vector3(x*TILE,0,z*TILE)
			rotation_y = float(rng.randi_range(0,3))*PI*0.5
			_box(0,-0.042,0,TILE-0.012,0.081,TILE-0.012,tint,PAVING)
	origin = Vector3.ZERO
	rotation_y = 0.0
	_surroundings()
	_yard_markings()
	# Drainage, joint sealant and faded mastic lines interrupt the concrete panels.
	for x in [0,2,6,9,12]:
		_ground_mark(x*TILE,9.27*TILE,0.98,0.19,IRON)
		for slot in 9:
			_ground_mark(x*TILE-0.4+slot*0.1,9.27*TILE,0.038,0.12,DARK,0.016)
	for x in range(8):
		if x%3!=1:
			_ground_mark(x*TILE,1.63*TILE,1.24,0.075,YELLOW.darkened(rng.randf_range(0.05,0.23)))
	for z in range(6,10):
		_ground_mark(8.10*TILE,z*TILE,0.075,0.87,Color("#b9a16d"))
	for x in range(9,13):
		_ground_mark(x*TILE,5.66*TILE,1.45,0.085,YELLOW.darkened(0.07))
	# Embedded rails and individual sleepers visible on both ends of the carriage.
	for z in [-0.26,1.83]:
		_box(5.62,0.018,z,12.80,0.044,0.19,Color("#534f48"),STEEL)
		_box(5.62,0.047,z,12.8,0.029,0.087,STEEL_EDGE,STEEL)
	for i in 21:
		var px := -0.45+i*0.60
		for pz in [-0.42,2.0]:
			_box(px,0.026,pz,0.18,0.038,0.23,Color("#6b6760"),TREAD)
	# Perimeter trim makes the traversable boundary legible without obstructing movement.
	_box(cx,-0.02,15.16,w+0.02,0.10,0.08,IRON,STEEL)
	_box(21.56,-0.02,cz,0.08,0.1,d+0.02,IRON,STEEL)
	for x in range(14):
		_ground_mark(x*TILE,15.05,0.13,0.045,CREAM)
	# Twin painted lines at the front of the workshop apron.
	for offset in [-0.09,0.09]:
		_ground_mark(18.42,8.67+offset,3.00,0.038,Color("#baa885"))

func _barrier() -> void:
	var color := YELLOW.darkened(rng.randf_range(0.00,0.07))
	_contact(0,0,2.10,1.06,0.26)
	# The linked barriers are extruded Jersey profiles with a worn, sloped shoulder.
	var hw := 0.79
	var profiles := [Vector2(0.385,0.03),Vector2(0.365,0.24),Vector2(0.178,0.67),Vector2(0.153,0.91)]
	for i in range(profiles.size()-1):
		var p: Vector2 = profiles[i]
		var q: Vector2 = profiles[i+1]
		for sign_z in [-1,1]:
			var s := float(sign_z)
			var a := _pos(-hw,q.y,q.x*s)
			var b := _pos(hw,q.y,q.x*s)
			var c := _pos(hw,p.y,p.x*s)
			var e := _pos(-hw,p.y,p.x*s)
			if s>0:
				batch.quad(a,b,c,e,color if i>0 else color.darkened(0.09),PLASTER)
			else:
				batch.quad(b,a,e,c,color if i>0 else color.darkened(0.09),PLASTER)
		for end in [-1,1]:
			var sx: float = hw*end
			var a := _pos(sx,q.y,q.x)
			var b := _pos(sx,q.y,-q.x)
			var c := _pos(sx,p.y,-p.x)
			var e := _pos(sx,p.y,p.x)
			if end>0:
				batch.quad(a,b,c,e,color.darkened(0.10),PLASTER)
			else:
				batch.quad(b,a,e,c,color.darkened(0.10),PLASTER)
	_ground_mark(0,0,1.58,0.306,color.lightened(0.12),0.911,PLASTER)
	for x in [-0.60,0.56]:
		_box(x,0.75,0.172,0.12,0.12,0.036,Color("#e6d4a6"))
	for i in 9:
		var px := rng.randf_range(-0.7,0.68)
		var y := rng.randf_range(0.33,0.64)
		var pz := lerpf(0.365,0.178,(y-0.24)/0.43)+0.008
		_box(px,y,pz,rng.randf_range(0.035,0.105),0.016,0.012,Color("#78766d"),PLASTER)

func _crate(cell: Vector2i) -> void:
	rotation_y = deg_to_rad(3.0 if cell.x%2==1 else -3.0)
	var w := 1.20
	var h := 0.99
	var d := 1.03
	_contact(0,0,1.89,1.56,0.26)
	for x in [-0.42,0.42]:
		_box(x,0.08,0,0.17,0.14,d+0.06,Color("#685b48"),WOOD)
	_shell(0,0.62,0,w,h,d,Color("#928164"),0.05,0.025,WOOD)
	for x in [-0.51,0.50]:
		_box(x,0.62,0,0.097,h+0.036,d+0.025,Color("#667572"),STEEL)
		for y in [0.24,0.98]:
			_box(x,y,0.532,0.054,0.06,0.014,Color("#b4b3a5"),STEEL)
	for z in [-0.48,0.48]:
		_box(0,1.127,z,w+0.013,0.055,0.07,Color("#a58f68"),WOOD)
	_sign_front(0.04,0.68,0.524,0.30,0.16,WARNING_SIGN)
	rotation_y = 0

func _drum() -> void:
	var enamel := Color("#ad4d3c")
	var seam := Color("#673e35")
	_contact(0, 0, 1.22, 1.12, 0.31)
	_tube(Vector3(0, 0.025, 0), Vector3(0, 1.04, 0), 0.426, enamel, 16, PAINT)
	# Rolled rims and hoops catch the sun at normal camera distance.
	for y: float in [0.055, 0.31, 0.76, 1.025]:
		_tube(Vector3(0, y - 0.024, 0), Vector3(0, y + 0.016, 0), 0.445, seam, 16)
		_tube(Vector3(0, y + 0.016, 0), Vector3(0, y + 0.030, 0), 0.439, enamel.lightened(0.16), 16)
	_tube(Vector3(0, 1.052, 0), Vector3(0, 1.067, 0), 0.385, enamel.darkened(0.05), 16, PAINT)
	_tube(Vector3(-0.16, 1.06, 0.16), Vector3(-0.16, 1.095, 0.16), 0.075, IRON, 8)
	_tube(Vector3(-0.16, 1.095, 0.16), Vector3(-0.16, 1.101, 0.16), 0.052, STEEL_EDGE, 6)
	# The diagonal label faces both visible sides of the cylinder.
	rotation_y = PI * 0.25
	var z := 0.43
	batch.quad(_pos(-0.17,0.54,z), _pos(0,0.71,z), _pos(0.17,0.54,z), _pos(0,0.37,z), Color("#facd72"), PAINT)
	batch.triangle(_pos(-0.066,0.48,z+0.003), _pos(0.025,0.642,z+0.003), _pos(0.064,0.485,z+0.003), DARK, PAINT)
	batch.triangle(_pos(-0.066,0.48,z+0.005), _pos(-0.076,0.563,z+0.005), _pos(0.02,0.49,z+0.005), DARK, PAINT)
	rotation_y = 0

func _rubble(kind: String, cell: Vector2i) -> void:
	# A tile retains the materials of the object it held. All fragments fit below the ankle.
	var random := RandomNumberGenerator.new()
	random.seed = 2971 + cell.x * 359 + cell.y * 1777
	var tone := Color("#a69c85")
	var surface := PLASTER
	var width := 0.34
	var depth := 0.22
	match kind:
		"wall": tone = Color("#aa977e")
		"barrier": tone = YELLOW
		"crate", "bench":
			tone = Color("#917855")
			surface = WOOD
			width = 0.60
			depth = 0.13
		"cabinet", "drum":
			tone = RED
			surface = STEEL
			width = 0.37
			depth = 0.21
	for i in 7:
		var angle := TAU * i / 7.0 + random.randf_range(-0.28, 0.28)
		rotation_y = angle
		var distance := random.randf_range(0.28, 0.52)
		var height := random.randf_range(0.055, 0.145)
		var color := tone.darkened(random.randf_range(0.03, 0.33))
		if kind == "wall" and i % 3 == 0:
			color = TEAL.darkened(0.21)
		_shell(random.randf_range(-0.12, 0.12), height * 0.5, distance, width * random.randf_range(0.45, 1.12), height, depth, color, 0.055, 0.029, surface)
	rotation_y = random.randf_range(-PI, PI)
	if kind == "drum":
		_tube(Vector3(0.07, 0.014, 0), Vector3(0.07, 0.060, 0), 0.32, IRON.darkened(0.26), 12)
		_tube(Vector3(0.07, 0.060, 0), Vector3(0.07, 0.071, 0), 0.282, RED.darkened(0.31), 12)
	elif kind == "wall" or kind == "barrier":
		_tube(Vector3(-0.36, 0.048, 0.14), Vector3(0.23, 0.107, -0.15), 0.023, IRON, 5)
		_tube(Vector3(0.23, 0.107, -0.15), Vector3(0.36, 0.047, -0.18), 0.023, IRON, 5)
	else:
		_box(0.04, 0.073, 0.04, 0.54, 0.056, 0.11, IRON, STEEL)
	rotation_y = 0

func _cabinet() -> void:
	_contact(0,0,1.92,1.28,0.30)
	for x in [-0.52,0.52]:
		for z in [-0.32,0.32]:
			_tube(Vector3(x,0.127,z-0.048),Vector3(x,0.127,z+0.048),0.11,DARK,9,RUBBER)
	_shell(0,0.70,0,1.31,0.99,0.84,RED,0.06)
	_shell(0,1.23,0,1.37,0.10,0.90,Color("#676963"),0.05)
	for i in 4:
		var y := 0.37+i*0.22
		_box(0,y,0.431,1.14,0.18,0.035,RED.lightened(0.035))
		_box(0,y+0.066,0.459,1.04,0.032,0.041,Color("#b0aea1"),STEEL)
	_box(-0.34,1.30,0.02,0.46,0.05,0.28,Color("#a87c67"),WOOD)
	_box(0.31,1.34,-0.11,0.23,0.15,0.20,Color("#777e7a"),STEEL)
	_sign_end(0.659,0.85,0,0.36,0.21,WARNING_SIGN)

func _bench() -> void:
	_contact(0,0,1.86,1.35,0.26)
	for x in [-0.58,0.58]:
		for z in [-0.36,0.36]:
			_box(x,0.52,z,0.11,1.02,0.11,Color("#56665e"),STEEL)
	_box(0,0.26,0,1.22,0.07,0.8,Color("#84745d"),WOOD)
	_box(0,1.06,0,1.48,0.14,0.99,Color("#a08865"),WOOD)
	_box(0.39,1.21,-0.12,0.29,0.16,0.29,IRON,STEEL)
	_box(0.40,1.32,-0.12,0.39,0.11,0.25,STEEL_EDGE,STEEL)
	_tube(Vector3(0.4,1.22,-0.02),Vector3(0.4,1.22,0.16),0.042,DARK)
	_tube(Vector3(0.4,1.10,0.16),Vector3(0.4,1.34,0.16),0.018,STEEL_EDGE)
	_box(-0.35,1.15,0.10,0.40,0.033,0.25,CREAM,WOOD)
	_tube(Vector3(-0.42,1.12,-0.26),Vector3(-0.42,1.32,-0.26),0.065,RED)

func _wall(edges: Dictionary, edge: Vector3i, piece: Piece) -> void:
	var cell := Vector2i(edge.x, edge.y)
	var side := edge.z == 0
	rotation_y = PI/2.0 if side else 0.0
	var w := TILE+0.02
	_box(0,0.26,0,w,0.51,0.36,TEAL.darkened(0.15),BRICK)
	_box(0,0.515,0,w,0.06,0.42,Color("#8e9281"),PLASTER)
	# Keep this low masonry when a section in front of a soldier cuts away.
	piece.low = batch.make_resource(material)
	piece.low_bounds = piece.low.get_aabb()
	_box(0,0.83,0,w,0.59,0.31,TEAL,PLASTER)
	_box(0,1.14,0,w,0.052,0.34,CREAM.darkened(0.14),STEEL)
	var pane := (cell.x+cell.y)%4 != 0
	if cell.y==0 and cell.x==10:
		pane = false
	if pane:
		_box(0,1.34,0,w,0.38,0.26,CREAM.darkened(0.12),BRICK)
		_box(0,2.02,0,w-0.14,1.00,0.14,Color("#6e8180"),GLASS)
		for z in [-0.088,0.088]:
			for x in [-0.73,-0.27,0.27,0.73]:
				_box(x,2.04,z,0.043,1.05,0.04,IRON)
			for y in [1.53,1.90,2.54]:
				_box(0,y,z,w-0.09,0.048,0.041,IRON)
		_box(0,1.50,0,w+0.036,0.075,0.38,STEEL_EDGE,STEEL)
	else:
		_box(0,1.87,0,w,1.44,0.28,Color("#b3a58c"),BRICK)
		if cell.y==0 and cell.x==10:
			_box(0,2.02,0.16,1.50,0.51,0.075,IRON)
			_sign_front(0,2.02,0.202,1.44,0.46,WORKS)
		elif side:
			_box(0.15,1.68,0.18,0.46,0.55,0.16,Color("#6c7f75"),STEEL)
			_sign_front(0.15,1.67,0.267,0.31,0.20,WARNING_SIGN)
			_tube(Vector3(-0.18,1.36,0.17),Vector3(-0.18,2.54,0.17),0.036,IRON)
	for x in [-0.739,0.739]:
		_box(x,1.60,0,0.097,2.08,0.34,Color("#858a7c"),STEEL)
	_box(0,2.63,0,w+0.025,0.12,0.39,IRON,STEEL)
	_box(0,2.71,0,w+0.04,0.062,0.43,Color("#a3a08b"),STEEL)
	# A steel sash jamb on each side of a doorway.
	for k in [-1,1]:
		var step := Vector3i(0,-k,0) if side else Vector3i(k,0,0)
		if not edges.has(edge + step):
			_box(k*0.78,1.44,0,0.07,1.78,0.40,Color("#a39b7c"),STEEL)
	var size := Vector3(0.48,2.20,w+0.14) if side else Vector3(w+0.14,2.20,0.48)
	piece.upper_bounds = AABB(origin+Vector3(0,1.62,0)-size*0.5,size)
	rotation_y = 0

func update_cutaway(camera: Camera3D, allies: Array) -> void:
	if camera == null:
		return
	var towards_view := global_transform.basis.inverse() * camera.global_transform.basis.z.normalized()*64.0
	var chests := PackedVector3Array()
	for position_in_world: Vector3 in allies:
		chests.append(to_local(position_in_world + Vector3.UP * 0.88))
	for section: Piece in panels.values():
		if section.broken:
			continue
		var should_cut := false
		for chest: Vector3 in chests:
			if section.upper_bounds.intersects_segment(chest, chest + towards_view) != null:
				should_cut = true
				break
		if section.cut_away != should_cut:
			section.cut_away = should_cut
			section.node.mesh = section.low if should_cut else section.intact

func break_terrain(cells: Array, edges: Array) -> void:
	for cell: Vector2i in cells:
		_break_piece(pieces.get(cell))
	for edge: Vector3i in edges:
		_break_piece(panels.get(edge))

func _break_piece(piece: Piece) -> void:
	if piece == null or piece.broken:
		return
	piece.broken = true
	piece.node.mesh = piece.rubble
	piece.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if piece.contact >= 0:
		var buried := contact_transforms[piece.contact]
		buried.origin.y -= 2.0
		contact_pool.set_instance_transform(piece.contact, buried)

func play_blast(centers: Array) -> void:
	blast_effect.play(centers, TILE)

# Pick the visible face, respecting the masonry that remains in a camera cutaway.
func pick_target(ray_origin: Vector3, ray_direction: Vector3, grenade: bool) -> Dictionary:
	var local_origin := to_local(ray_origin)
	var direction := global_transform.basis.inverse() * ray_direction
	var carriage = tram_bounds.intersects_ray(local_origin, direction)
	var best := INF if carriage == null else local_origin.distance_squared_to(carriage)
	var picked := {}
	for collection: Dictionary in [pieces, panels]:
		for key in collection:
			var piece: Piece = collection[key]
			if piece.broken:
				continue
			var bounds := piece.low_bounds if piece.cut_away else piece.pick_bounds
			var intersection = bounds.intersects_ray(local_origin, direction)
			if intersection == null:
				continue
			var distance := local_origin.distance_squared_to(intersection)
			if distance >= best:
				continue
			best = distance
			picked = {}
			if piece.kind == "wall" and grenade:
				picked = {"edge": key}
			elif piece.kind == "drum" or (grenade and piece.kind != "wall"):
				picked = {"cell": key}
	return picked

func _tram(length: float,width: float) -> void:
	# Riveted two-tone electric car on two sprung bogies. Wheels and fenders sit inside
	# the blocked footprint, so the platform beside the carriage is always walkable.
	var l := length*0.5
	var w := width*0.5
	_contact(0,0,length+0.34,width+0.46,0.46)
	for bx in [-l*0.62,l*0.62]:
		_shell(bx,0.43,0,2.22,0.34,width-0.47,IRON,0.18,0.04,STEEL)
		for offset in [-0.67,0.67]:
			for sign_z in [-1.0,1.0]:
				var z: float = sign_z*(w-0.27)
				_tube(Vector3(bx+offset,0.42,z-0.088),Vector3(bx+offset,0.42,z+0.088),0.33,DARK,14,STEEL)
				_tube(Vector3(bx+offset,0.42,z-0.11),Vector3(bx+offset,0.42,z+0.11),0.17,Color("#757a75"),12)
		for sign_z in [-1.0,1.0]:
			_box(bx,0.53,sign_z*(w-0.12),1.83,0.16,0.13,Color("#596365"),STEEL)
			for sx in [-0.62,0.62]:
				_tube(Vector3(bx+sx,0.54,sign_z*(w-0.10)),Vector3(bx+sx,0.70,sign_z*(w-0.10)),0.112,IRON)
	_shell(0,0.75,0,length-0.17,0.29,width-0.09,Color("#485350"),0.34,0.045,STEEL)
	_shell(0,1.18,0,length,0.94,width,TEAL,0.42,0.055)
	_shell(0,1.60,0,length+0.025,0.073,width+0.026,CREAM,0.45,0.015)
	_shell(0,2.00,0,length-0.055,0.78,width-0.035,CREAM,0.42,0.024)
	_shell(0,2.48,0,length-0.060,0.28,width-0.055,CREAM,0.41,0.032)
	# The roof has a cambered cross-section and a raised central ventilator.
	_shell(0,2.66,0,length+0.02,0.15,width+0.08,Color("#8b9187"),0.46,0.055,STEEL)
	_shell(0,2.76,0,length-0.15,0.16,width-0.17,Color("#a1a192"),0.43,0.062,STEEL)
	_shell(0,2.86,0,length-0.62,0.12,width-0.58,Color("#a9a598"),0.37,0.048,STEEL)
	for side_z in [-1.0,1.0]:
		var z: float = side_z*(w-0.010)
		_box(0,0.815,z,length-0.84,0.06,0.038,Color("#a0a392"),STEEL)
		_box(0,1.50,z,length-0.84,0.030,0.038,YELLOW.lightened(0.10))
		# Warm brass window surrounds and recessed, independently shaded panes.
		var count := 9
		var span := length-1.04
		var pitch := span/count
		for i in count:
			var x := -span*0.5+(i+0.5)*pitch
			if i==1 or i==7:
				_train_doors(x,z,side_z,pitch)
				continue
			_box(x,2.045,z,pitch-0.12,0.73,0.033,Color("#7e745e"))
			_box(x,2.05,z+0.022*side_z,pitch-0.18,0.66,0.036,Color("#526768"),GLASS)
			_box(x,2.227,z+0.047*side_z,pitch-0.16,0.035,0.026,Color("#c2b498"))
			_box(x,2.03,z+0.047*side_z,0.034,0.66,0.025,Color("#9b927b"))
			# Fluting and panel seams make a worn carriage read as assembled sheet metal.
			_box(x-pitch*0.48,1.16,z+0.012*side_z,0.027,0.63,0.022,Color("#497574"))
			for height in [1.01,1.13,1.26]:
				_box(x,height,z+0.014*side_z,pitch-0.27,0.018,0.024,TEAL.lightened(0.055))
		if side_z>0:
			_sign_front(-0.65,1.20,w+0.022,0.56,0.45,EMBLEM)
			_sign_front(0.6,2.499,w-0.016,1.41,0.237,ROUTE)
	# Front windscreen and destination blind are visible from the fixed game camera.
	for side_x in [-1.0,1.0]:
		var x: float = side_x*(l-0.017)
		_box(x,2.023,0,0.030,0.76,width-0.91,Color("#857b64"))
		for z in [-0.43,0.43]:
			_box(x+0.022*side_x,2.04,z,0.032,0.62,(width-1.13)*0.49,Color("#4d686b"),GLASS)
			_box(x+0.036*side_x,2.20,z,0.024,0.023,(width-1.12)*0.49,CREAM)
			_tube(Vector3(x+0.063*side_x,1.82,z-0.18),Vector3(x+0.063*side_x,2.02,z+0.16),0.017,DARK,6)
		for z in [-0.70,0.70]:
			_tube(Vector3(x,1.25,z),Vector3(x+0.073*side_x,1.25,z),0.14,IRON,12)
			_tube(Vector3(x+0.069*side_x,1.25,z),Vector3(x+0.088*side_x,1.25,z),0.096,Color("#f6d69e"),12)
		_box(x+0.010*side_x,0.70,0,0.16,0.18,width-0.73,Color("#414c4d"),RUBBER)
		_box(x-0.020*side_x,0.49,0,0.21,0.17,0.32,IRON,STEEL)
		if side_x>0:
			_sign_end(x+0.006,2.48,0,1.70,0.235,ROUTE)
			_sign_end(x+0.01,1.22,0,0.40,0.30,EMBLEM)
	for j in [-3.6,-1.80,0.0,1.80,3.6]:
		_box(j,2.936,0,0.044,0.025,width-0.95,Color("#7f837a"),STEEL)
	for x in [-l*0.50,l*0.44]:
		_shell(x,3.015,0,1.49,0.20,width*0.50,Color("#7e8882"),0.10,0.044,STEEL)
		_ground_mark(x,0,1.21,width*0.36,Color("#a4a498"),3.121,GRILLE)
	# Stowed diamond pantograph and porcelain insulators.
	for x in [-0.52,0.52]:
		for z in [-0.29,0.29]:
			_tube(Vector3(x,2.92,z),Vector3(x,3.10,z),0.078,CREAM,8)
	_box(0,3.105,0,1.36,0.075,0.71,IRON,STEEL)
	for z in [-0.21,0.21]:
		_tube(Vector3(-0.50,3.14,z),Vector3(0.69,3.50,z),0.040,IRON,8)
		_tube(Vector3(0.69,3.50,z),Vector3(-0.02,3.80,z),0.034,Color("#8d7256"),8)
		_tube(Vector3(0.50,3.14,z),Vector3(-0.69,3.50,z),0.040,IRON,8)
		_tube(Vector3(-0.69,3.50,z),Vector3(-0.02,3.80,z),0.034,Color("#8d7256"),8)
	_tube(Vector3(-0.02,3.80,-0.53),Vector3(-0.02,3.80,0.53),0.05,IRON,8)
	# Fine paint loss clustered along the sill and the panel edges, within the teal band.
	for i in 76:
		var x := rng.randf_range(-l+0.58,l-0.58)
		var y := rng.randf_range(0.87,1.47)
		var chip := [Color("#75918a"),Color("#788780"),Color("#977d60")][i%3] as Color
		_sign_front(x,y,w+0.029,rng.randf_range(0.022,0.066),rng.randf_range(0.009,0.026),PAINT,chip)

func _train_doors(x: float, z: float, side_z: float, pitch: float) -> void:
	var w := pitch*0.88
	_box(x,1.58,z,w,1.68,0.055,Color("#4b5755"))
	for k in [-1.0,1.0]:
		var px: float = x+k*w*0.25
		_box(px,1.58,z+side_z*0.032,w*0.465,1.60,0.031,CREAM.darkened(0.08))
		_box(px,1.92,z+side_z*0.051,w*0.33,0.67,0.028,Color("#526768"),GLASS)
		_box(px,1.17,z+side_z*0.050,w*0.32,0.43,0.024,TEAL)
	_box(x,0.73,z+side_z*0.052,w+0.13,0.085,0.14,Color("#8b8e81"),TREAD)

func _decal(x: float,z: float,width: float,depth: float,index: int,angle: float = 0.0,height: float = 0.016) -> void:
	var center := Vector3(x,height,z)
	var a := Vector3(-width*0.5,0,-depth*0.5).rotated(Vector3.UP,angle)
	var b := Vector3(width*0.5,0,-depth*0.5).rotated(Vector3.UP,angle)
	marks.quad(center+a,center+b,center-a,center-b,Color.WHITE,index)

func _yard_markings() -> void:
	# Directional, worn paint is embedded in the concrete. Keep interactive highlights above it.
	_decal(1.0,4.30,1.52,0.88,0)
	_decal(18.15,9.38,2.18,0.54,1)
	_decal(18.15,10.04,0.64,0.49,3,PI/2.0)
	_decal(14.91,0.99,0.93,0.59,2)
	for pos in [Vector2(1.6,10.4),Vector2(9.0,6.6),Vector2(14.10,4.37),Vector2(16.2,2.1),Vector2(18.9,2.21),Vector2(5.8,11.9)]:
		_decal(pos.x,pos.y,2.20,1.25,rng.randi_range(4,7),rng.randf_range(-0.9,0.9))
	for pos in [Vector2(1.9,4.9),Vector2(6.6,4.2),Vector2(10.2,12.7),Vector2(13.8,9.1),Vector2(15.4,5.1)]:
		_decal(pos.x,pos.y,2.75,2.30,rng.randi_range(11,13),rng.randf_range(-PI,PI))
	for pos in [Vector2(6.2,11.0),Vector2(7.8,12.1),Vector2(17.5,7.5)]:
		_decal(pos.x,pos.y,1.65,3.0,8,rng.randf_range(-0.8,0.4))
	_decal(13.7,8.70,2.25,0.35,10)

func _surroundings() -> void:
	# Service road and ballast continue beyond the tactical area, with a modest kerb
	# at the playable edge. Everything outside that kerb is set dressing.
	_ground_mark(8,4,188,164,Color("#676d69"),-0.165,PAVING)
	for x in range(-6,8):
		for z in range(-4,6):
			var px := x*4.7
			var pz := z*4.5
			if px>0.6 and px<20.6 and pz>0.5 and pz<14.4:
				continue
			var grey := Color("#68706e").lerp(Color("#7b7b6e"),rng.randf_range(0.12,0.43))
			_ground_mark(px,pz,4.69,4.49,grey,-0.150,PAVING)
	# Visible apron in the foreground, with a faded edge marking along the kerb.
	for x in range(-3,18):
		_box(x*TILE,-0.105,15.46,TILE-0.012,0.10,0.44,Color("#80837b"),PAVING)
		if x%3!=1:
			_ground_mark(x*TILE,16.07,1.03,0.062,Color("#9a957e"),-0.136)
	for z in range(-1,10):
		_box(21.84,-0.102,z*TILE,0.43,0.10,TILE-0.012,Color("#81847b"),PAVING)
	# Siding behind the depot, and continuation of the occupied rail under the tram.
	_track(-17.5,32.5,-4.3)
	_track(-18.3,-0.81,0.80)
	# A low, aged retaining wall with open steel railings marks the back of the yard.
	var wall_color := Color("#68766d")
	for i in range(-6,10):
		var x := i*3.4
		_box(x,0.49,-7.2,3.40,1.30,0.40,wall_color,BRICK)
		_box(x,1.16,-7.2,3.44,0.105,0.48,Color("#7d867b"),PLASTER)
		_box(x-1.64,1.79,-7.18,0.098,1.29,0.098,Color("#4b5655"),STEEL)
		for y in [1.45,2.31]:
			_box(x,y,-7.18,3.45,0.060,0.058,Color("#5e6a66"),STEEL)
		for k in range(1,6):
			_box(x-1.68+k*0.55,1.86,-7.18,0.029,0.85,0.026,Color("#66706a"),STEEL)
	# Catenary posts sit on the far side of the tram and never project over the crew.
	for px in [-3.65,9.1]:
		_shell(px,0.20,-2.50,0.63,0.66,0.58,Color("#737875"),0.06,0.035,PAVING)
		_box(px,2.95,-2.50,0.15,4.85,0.15,Color("#65716b"),STEEL)
		_box(px,5.24,-1.42,0.105,0.115,2.38,Color("#707971"),STEEL)
		_tube(Vector3(px,4.50,-2.48),Vector3(px,5.19,-1.27),0.036,Color("#54605c"),7)
		_tube(Vector3(px,5.10,-0.40),Vector3(px,5.25,-0.40),0.096,Color("#918e79"),8)
	# Slight sag gives the wire the characteristic overhead-line silhouette.
	var wire := Color("#4d5652")
	for span in [[-14.0,-3.65],[-3.65,9.1],[9.1,23.0]]:
		var p0: float = span[0]
		var p1: float = span[1]
		var middle := (p0+p1)*0.5
		_tube(Vector3(p0,5.06,-0.4),Vector3(middle,4.86,-0.4),0.017,wire,5)
		_tube(Vector3(middle,4.86,-0.4),Vector3(p1,5.06,-0.4),0.017,wire,5)
	# Spare short rails stacked on timber outside the yard, with weeds in their verge.
	for x in [-7.1,-5.4,-3.69]:
		_box(x,-0.003,6.75,0.34,0.25,2.21,Color("#797161"),WOOD)
	for r in 7:
		var z := 5.98+r*0.26
		_box(-5.37,0.15,z,4.83,0.07,0.21,Color("#605c55"),STEEL)
		_box(-5.37,0.236,z,4.81,0.10,0.08,Color("#82796c"),STEEL)
	# Small industrial cable reels; individual end boards, hubs, axle, coiled cable.
	for info in [[-3.58,9.0,0.84],[-5.13,9.48,0.66],[24.42,2.94,0.78]]:
		var x: float = info[0]
		var z: float = info[1]
		var radius: float = info[2]
		var length := radius*1.46
		var y := radius-0.14
		for dir in [-1.0,1.0]:
			var pz: float = z+dir*length*0.5
			_tube(Vector3(x,y,pz-0.065),Vector3(x,y,pz+0.065),radius,Color("#8a7d65"),16,WOOD)
			_tube(Vector3(x,y,pz-0.078),Vector3(x,y,pz+0.078),radius*0.26,IRON,12)
		_tube(Vector3(x,y,z-length*0.46),Vector3(x,y,z+length*0.46),radius*0.69,Color("#4d5551"),16,RUBBER)
		for k in range(5):
			var pz := z+(k-2)*length*0.15
			_tube(Vector3(x,y,pz-0.015),Vector3(x,y,pz+0.015),radius*0.707,Color("#60665f"),14)
	for i in 49:
		var x := rng.randf_range(-14,28)
		var z := rng.randf_range(-6.82,-6.1) if i%2==0 else rng.randf_range(4,15)
		if i%2!=0:
			x = rng.randf_range(-4.9,-1.12)
		_grass(x,z)
	for spot in [Vector2(-3.2,8.91),Vector2(23,3.9),Vector2(-0.5,17.5),Vector2(8.2,17.5)]:
		_decal(spot.x,spot.y,3.3,1.87,4,0,-0.131)

func _track(start_x: float,end_x: float,z: float) -> void:
	var length := end_x-start_x
	var mid := (start_x+end_x)*0.5
	_ground_mark(mid,z,length,2.91,Color("#64665d"),-0.103,PAVING)
	for i in range(ceili(length/0.69)):
		var x := start_x+0.34+i*0.69
		_box(x,-0.025,z,0.23,0.14,2.59,Color("#696456"),WOOD)
	for offset in [-1.045,1.045]:
		_box(mid,0.075,z+offset,length,0.085,0.18,Color("#6a6559"),STEEL)
		_box(mid,0.138,z+offset,length,0.048,0.08,Color("#898a80"),STEEL)

func _grass(x: float,z: float) -> void:
	for i in 11:
		var dx := rng.randf_range(-0.16,0.16)
		var dz := rng.randf_range(-0.16,0.16)
		var base := Vector3(x+dx,-0.143,z+dz)
		var tip := base+Vector3(dx*0.9,rng.randf_range(0.13,0.35),dz*0.70)
		var col := Color("#62705a").lerp(Color("#9d9b72"),rng.randf())
		var a := base-Vector3(0.027,0,0.01)
		var b := base+Vector3(0.027,0,0.01)
		batch.triangle(a,tip,b,col,PLASTER)
		batch.triangle(b,tip,a,col,PLASTER)

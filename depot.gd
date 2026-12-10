extends Node3D
## Fixed scenery is batched. Props and edge-mounted wall panels can break independently.
const TILE := 1.6
const BlastEffect := preload("res://blast_effect.gd")
const ATLAS := preload("res://art/depot_surface.jpg")
const GROUND_MARKS := preload("res://art/depot_marks.png")
const APRON := preload("res://art/depot_apron.jpg")
const APRON_CORNER := Vector2(-14, -12)
const APRON_EXTENT := Vector2(44, 34)
const PAINT := 0
const PLASTER := 1
const PAVING := 2
const WOOD := 3
const GLASS := 4
const GRILLE := 5
const TREAD := 6
const STEEL := 7
const WORKS := 9
const WARNING_SIGN := 11
const BRICK := 12
const RUBBER := 13
const BALLAST := 14
const HAZARD := 15
const CREAM := Color("#cdbc97")
const IRON := Color("#484b47")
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

func _contact(x: float,z: float,w: float,d: float,density: float,height := 0.023) -> void:
	if assembling != null:
		assembling.contact = contact_transforms.size()
		var basis := Basis(Vector3.UP, rotation_y) * Basis.from_scale(Vector3(w, 1.0, d))
		contact_transforms.append(Transform3D(basis, _pos(x, 0, z)))
		contact_colors.append(Color(1, 1, 1, density))
		return
	var inner := Color(0.07,0.09,0.10,density)
	var outer := Color(0.07,0.09,0.10,0)
	var n := Vector3.UP
	var center := _pos(x,height,z)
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
	var fixed := scenery.make_mesh(material)
	fixed.name = "DepotGeometry"
	fixed.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(fixed)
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
		batch = Batch.new()
		_tram(carriage_size.x, carriage_size.z)
		var carriage := batch.make_mesh(material)
		carriage.name = "Tram"
		add_child(carriage)
	origin = Vector3.ZERO
	rotation_y = 0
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
	_build_apron(Vector2(w,d))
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
	for x in range(8):
		_ground_mark(x*TILE,0.78,TILE,2.69,Color("#686357"),0.003,BALLAST)
	for z in [-0.26,1.83]:
		_box(5.62,0.018,z,12.80,0.044,0.19,Color("#534f48"),STEEL)
		_box(5.62,0.047,z,12.8,0.029,0.087,STEEL_EDGE,STEEL)
	for i in 21:
		var px := -0.45+i*0.60
		for pz in [-0.42,2.0]:
			_box(px,0.026,pz,0.18,0.038,0.23,Color("#6b6760"),TREAD)
	# Twin painted lines at the front of the workshop apron.
	for offset in [-0.09,0.09]:
		_ground_mark(18.42,8.67+offset,3.00,0.038,Color("#baa885"))

func _build_apron(board_extent: Vector2) -> void:
	var asphalt := StandardMaterial3D.new()
	asphalt.albedo_texture = APRON
	asphalt.roughness = 0.96
	asphalt.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	surface.set_material(asphalt)
	_apron_surface(surface, APRON_CORNER, APRON_EXTENT, -0.151)
	_apron_surface(surface, -Vector2.ONE * TILE * 0.5, board_extent, -0.0015)
	var slab := MeshInstance3D.new()
	slab.name = "Apron"
	slab.mesh = surface.commit()
	slab.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(slab)

func _apron_surface(surface: SurfaceTool, corner: Vector2, span: Vector2, height: float) -> void:
	for vertex: Vector2 in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.ZERO, Vector2.ONE, Vector2.DOWN]:
		var world := corner + vertex * span
		surface.set_normal(Vector3.UP)
		surface.set_uv((world - APRON_CORNER) / APRON_EXTENT)
		surface.add_vertex(Vector3(world.x, height, world.y))

func _barrier() -> void:
	var color := Color("#8b8374").darkened(rng.randf_range(0.00,0.11))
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
		_box(x,0.75,0.172,0.16,0.09,0.036,Color("#b39b6d"),PLASTER)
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
	var enamel := Color("#925342")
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
			color = Color("#76665b")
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
	var brick_tint := Color("#836c59").lerp(Color("#636158"), 0.26 * float((cell.x + cell.y) % 3))
	_box(0,0.26,0,w,0.52,0.36,brick_tint,BRICK)
	_box(0,0.52,0,w,0.052,0.41,Color("#766f60"),PLASTER)
	# Keep this low masonry when a section in front of a soldier cuts away.
	piece.low = batch.make_resource(material)
	piece.low_bounds = piece.low.get_aabb()
	var former_window := (cell.x + cell.y * 2) % 4 == 1
	if former_window:
		_box(0,1.23,0,w,1.42,0.31,brick_tint,BRICK)
		_box(0,2.14,0,w-0.21,0.42,0.21,Color("#4c5150"),GLASS)
		for z in [-0.119,0.119]:
			_box(0,1.94,z,w-0.15,0.044,0.064,IRON)
			_box(0,2.34,z,w-0.15,0.041,0.064,IRON)
			for x in [-0.42,0.06,0.44]:
				_box(x,2.14,z,0.036,0.40,0.048,IRON)
		_box(0,2.49,0,w,0.27,0.30,brick_tint,BRICK)
	else:
		var sheet := Color("#77736a") if (cell.x+cell.y)%2 == 0 else Color("#766352")
		_box(0,1.57,0,w,2.13,0.28,sheet,STEEL)
		for position in [-0.66,-0.40,-0.14,0.12,0.38,0.64]:
			_box(position,1.57,0,0.035,2.06,0.319,sheet.lightened(0.066),STEEL)
		if not side and cell.y == 0 and cell.x == 10:
			_box(0,2.11,0.160,1.46,0.42,0.051,IRON,STEEL)
			_sign_front(0,2.11,0.188,1.35,0.34,WORKS,Color("#b1a895"))
		elif (cell.x+cell.y)%3 == 1:
			_box(-0.24,1.03,0.165,0.67,0.51,0.059,Color("#8e7962"),STEEL)
			_sign_front(-0.24,1.05,0.198,0.28,0.16,WARNING_SIGN,Color("#a69b84"))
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
	# The switching engine is parked against the work bay with its radiator covers off.
	var half_length := length * 0.5
	var rail_side := width * 0.5
	var underframe := Color("#45453e")
	var engine := Color("#666351")
	var cab := Color("#777365")
	var plate := Color("#5b4c3d")
	_contact(0,0,length + 1.04,width + 1.20,0.37)
	_shell(0,.66,0,length,0.38,width,underframe,0.15,0.034,STEEL)
	for truck in [-half_length + 1.62, half_length - 1.89]:
		for wheel in [-0.57, 0.57]:
			for side in [-1.0,1.0]:
				var x: float = truck + wheel
				var z: float = side*(rail_side - .15)
				_tube(Vector3(x,.36,z-.11),Vector3(x,.36,z+.11),.34,DARK,14,STEEL)
				_tube(Vector3(x,.36,z-.126),Vector3(x,.36,z+.126),.146,IRON,12,STEEL)
		_box(truck,.53,0,1.74,.19,width-.10,underframe,STEEL)

	var cab_center := half_length - 1.64
	var hood_end := -half_length + .27
	var hood_width := width - .46
	var hood_length := cab_center - 1.29 - hood_end
	var hood_center := hood_end + hood_length * .5
	_shell(hood_center,1.56,0,hood_length,1.53,hood_width,engine,.19,.067,STEEL)
	_shell(hood_center,2.36,0,hood_length-.21,.29,hood_width-.08,Color("#727066"),.17,.087,STEEL)
	_box(hood_center,2.53,0,hood_length-.42,.058,.21,underframe,STEEL)
	_shell(cab_center,1.97,0,2.92,2.28,width-.12,cab,.15,.051,STEEL)
	_shell(cab_center,3.15,0,3.04,.22,width+.01,Color("#626159"),.16,.072,STEEL)
	_box(cab_center-.39,3.29,0,.58,.10,.58,underframe,GRILLE)
	_tube(Vector3(hood_end+1.31,2.50,-.36),Vector3(hood_end+1.31,2.95,-.36),.101,DARK,10,STEEL)
	_tube(Vector3(hood_end+1.31,2.91,-.36),Vector3(hood_end+1.31,2.97,-.36),.143,IRON,10,STEEL)

	for side in [-1.0,1.0]:
		var hood_face: float = side*hood_width*.5
		var door_face: float = side*(rail_side-.058)
		for panel in 5:
			var px := hood_end + (panel + .52) * hood_length / 5.0
			var shade := engine.lerp(plate, .18 * float(panel%3))
			_box(px,1.50,hood_face,hood_length/5.0-.07,1.16,.046,shade,STEEL)
			if panel in [0, 3]:
				_box(px,1.67,hood_face + side*.044,hood_length/5.0-.23,.59,.055,underframe,GRILLE)
			elif panel == 2 and side > 0:
				_sign_front(px,1.48,hood_face+.030,.57,.27,WARNING_SIGN,Color("#9b9179"))
			_box(px-.27,1.37,hood_face + side*.052,.12,.035,.031,IRON,STEEL)
		_box(cab_center-.74,1.81,door_face,1.02,1.79,.042,Color("#6f6958"),STEEL)
		_box(cab_center+.56,2.47,door_face,1.01,.63,.067,underframe,STEEL)
		_box(cab_center+.56,2.47,door_face + side*.038,.87,.49,.043,Color("#505653"),GLASS)
		_box(cab_center+.59,1.51,door_face,1.12,.53,.052,plate,STEEL)
		for rung in 3:
			_box(cab_center-.72,.27+rung*.23,door_face + side*.095,.57,.054,.18,IRON,TREAD)
		_tube(Vector3(cab_center-.21,.62,door_face),Vector3(cab_center-.21,1.86,door_face),
			.021,STEEL_EDGE.darkened(.25),7)
		for patch in 11:
			var x := rng.randf_range(hood_end+.24,half_length-.27)
			var z := hood_face+.029 if x < cab_center-1.44 else door_face+.062
			if side > 0:
				_sign_front(x,rng.randf_range(.89,1.19),z,rng.randf_range(.08,.34),
					rng.randf_range(.045,.11),STEEL,Color("#907858"))

	for side in [-1.0,1.0]:
		var x: float = half_length * side
		var end_tint := Color("#625850")
		_box(x,.63,0,.17,.35,width-.23,end_tint,STEEL)
		_box(x+side*.108,.51,0,.17,.17,.50,DARK,STEEL)
		for z in [-.83,.83]:
			_tube(Vector3(x,1.06,z),Vector3(x+side*.077,1.06,z),.094,IRON,10,STEEL)
			_tube(Vector3(x+side*.074,1.06,z),Vector3(x+side*.089,1.06,z),.065,Color("#8c8067"),10,STEEL)
		if side < 0:
			_box(x+.247,1.70,0,.08,1.05,hood_width-.34,underframe,GRILLE)
		else:
			_box(x-.206,2.45,0,.056,.58,width-.87,Color("#444a49"),GLASS)
			_box(x-.169,2.45,0,.036,.62,.075,IRON,STEEL)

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
	for spot in [Vector2(15.4,2.2),Vector2(17.8,3.3),Vector2(18.9,6.7),Vector2(12.4,6.3)]:
		_decal(spot.x,spot.y,2.9,1.93,14,0.40,0.019)
	for spot in [Vector2(1.6,12.6),Vector2(4.1,13.6),Vector2(8.4,14.2),Vector2(12.7,13.7),Vector2(20.0,10.8)]:
		_decal(spot.x,spot.y,4.1,2.75,15,-0.22,0.018)
	_decal(13.7,8.70,2.25,0.35,10)

func _surroundings() -> void:
	# Service road and ballast continue beyond the tactical area, with a modest kerb
	# at the playable edge. Everything outside that kerb is set dressing.
	_ground_mark(8,4,188,164,Color("#7a7165"),-0.169,PAVING)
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
	for i in range(-6,10):
		var x := i*3.4
		var wall_color := Color("#6a685d").lerp(Color("#8b7e67"), 0.12 * float(posmod(i, 4)))
		_box(x,0.49,-7.2,3.40,1.30,0.40,wall_color,BRICK)
		_box(x,1.16,-7.2,3.44,0.105,0.48,Color("#7d867b"),PLASTER)
		_box(x-1.64,1.79,-7.18,0.098,1.29,0.098,Color("#4b5655"),STEEL)
		for y in [1.45,2.31]:
			_box(x,y,-7.18,3.45,0.060,0.058,Color("#5e6a66"),STEEL)
		for k in range(1,6):
			_box(x-1.68+k*0.55,1.86,-7.18,0.029,0.85,0.026,Color("#66706a"),STEEL)
	# The visible back of the service buildings continues past the playable fence.
	var brick := Color("#817264")
	_box(21.4,2.70,-10.1,15.0,5.62,4.73,brick,BRICK)
	_box(21.4,5.52,-10.1,15.4,.18,4.98,Color("#595b52"),STEEL)
	for bay in [15.4,21.4,27.4]:
		_box(bay,1.47,-7.69,3.09,3.14,.10,Color("#65625a"),GRILLE)
		_box(bay,3.16,-7.64,3.42,.16,.22,IRON,STEEL)
		_box(bay,4.05,-7.65,3.68,.56,.10,Color("#514e46"),GLASS)
		for column in [-1.27,-.43,.43,1.27]:
			_box(bay+column,4.05,-7.57,.043,.57,.057,IRON,STEEL)
		_box(bay-1.77,2.71,-7.72,.23,5.54,.16,brick.darkened(.16),BRICK)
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
	_service_shelter()
	# Small industrial cable reels; individual end boards, hubs, axle, coiled cable.
	for info in [[-3.58,9.0,0.84],[-5.13,9.48,0.66],[24.42,2.94,0.78]]:
		var x: float = info[0]
		var z: float = info[1]
		var radius: float = info[2]
		var length := radius*1.46
		var y := radius-0.14
		_contact(x,z,2.5*radius,2.2*radius,0.25,-0.134)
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

func _service_shelter() -> void:
	# A small covered rack keeps repair tools and spare tram parts off the apron.
	var x := -4.5
	var z := 3.25
	var frame_color := Color("#5b5143")
	_contact(x,z,4.5,3.4,0.31,-0.132)
	for dx in [-1.78,1.78]:
		_box(x+dx,0.91,z+1.12,0.13,2.13,0.12,frame_color,WOOD)
		_box(x+dx,1.13,z-1.12,0.13,2.58,0.12,frame_color,WOOD)
	_box(x,1.96,z+1.12,3.67,0.12,0.15,frame_color,WOOD)
	_box(x,2.41,z-1.12,3.67,0.12,0.15,frame_color,WOOD)
	for panel in 6:
		var left := x - 1.98 + panel * 0.66
		var roof := Color("#766757").lerp(Color("#a28262"), 0.17 * float(panel % 4))
		batch.quad(Vector3(left,2.52,z-1.36),Vector3(left+0.66,2.52,z-1.36),
			Vector3(left+0.66,2.04,z+1.38),Vector3(left,2.04,z+1.38),roof,GRILLE)
		_box(left+0.33,2.04,z+1.38,0.66,0.16,0.065,roof.darkened(0.12),GRILLE)
		_box(left+0.33,0.86,z-1.09,0.65,1.91,0.058,roof.darkened(0.21),GRILLE)
	_box(x-0.74,0.80,z-0.68,2.03,0.16,0.78,Color("#80694e"),WOOD)
	for dx in [-1.60,0.13]:
		_box(x+dx,0.32,z-0.66,0.12,0.93,0.66,frame_color,WOOD)
	_shell(x+0.97,0.29,z-0.37,1.00,0.88,0.76,Color("#6a7164"),0.06,0.028,STEEL)
	_box(x-0.93,0.97,z-0.65,0.56,0.24,0.38,Color("#8b5141"),STEEL)

func _track(start_x: float,end_x: float,z: float) -> void:
	var length := end_x-start_x
	var mid := (start_x+end_x)*0.5
	var beds := ceili(length / 3.3)
	var bed_width := length / beds
	for section in beds:
		_ground_mark(start_x+(section+0.5)*bed_width,z,bed_width,2.91,Color("#6e6658"),-0.103,BALLAST)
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

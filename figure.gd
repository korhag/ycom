extends Node3D

signal footfall

const THROW_RELEASE_TIME := 0.33
const THROW_FINISH_TIME := 0.74
const STEP_LENGTH := 0.95
const FALL_DURATION := 0.58
# One footfall, from impact through loading, passing, drive and suspension.
# Tracks are keyed in meters and radians. Alternate contacts mirror the roll
# and twist, while the height and forward motion repeat for either boot.
const PHASES := [0.0, 0.16, 0.39, 0.65, 0.83, 1.0]
# Pelvis height, fore/aft travel, pelvis pitch, shoulder pitch.
const RUN_BODY := [Vector4(-.018,.016,-.071,-.25), Vector4(-.088,.005,-.13,-.39),
	Vector4(-.051,-.019,-.094,-.34), Vector4(.030,-.033,-.043,-.22),
	Vector4(.045,-.013,-.057,-.235), Vector4(-.018,.016,-.071,-.25)]
const WALK_BODY := [Vector4(-.024,.009,-.012,-.065), Vector4(-.039,.006,-.025,-.095),
	Vector4(.004,-.004,-.008,-.047), Vector4(.011,-.011,.003,-.025),
	Vector4(-.008,-.002,-.004,-.040), Vector4(-.024,.009,-.012,-.065)]
# Shoulder rotation, elbow pitch, carrying-forearm pitch, and head pitch.
const RUN_CARRY := [Vector4(.155,.10,.03,.12), Vector4(.085,.30,.13,.19),
	Vector4(-.040,.18,.025,.14), Vector4(-.150,-.035,-.105,.095),
	Vector4(-.185,.00,-.07,.105), Vector4(-.155,.10,.03,.12)]
const VALE_ID := 1
# Vale stays low as the boot takes his weight, then drives through the hip.
const VALE_RUN_BODY := [Vector4(-.037,-.011,-.089,-.276), Vector4(-.103,-.029,-.144,-.332),
	Vector4(-.071,-.052,-.133,-.415), Vector4(-.013,-.067,-.075,-.319),
	Vector4(.027,-.029,-.058,-.251), Vector4(-.037,-.011,-.089,-.276)]
const VALE_RUN_CARRY := [Vector4(.176,.09,-.042,.049), Vector4(.158,.16,-.016,.073),
	Vector4(.052,.26,.055,.145), Vector4(-.108,.13,.074,.157),
	Vector4(-.188,.024,-.002,.091), Vector4(-.176,.09,-.042,.049)]
# Neutral upper-body attitudes and arm angles in order of the three body builds.
const REST_BEARING: Array[Vector3] = [
	Vector3(-.040, -.084, -.016), Vector3(-.062, .048, .021), Vector3(.013, -.129, -.029),
]
const LOW_READY_UPPER: Array[Vector3] = [
	Vector3(-.045, -.028, .048), Vector3(-.075, .056, .060), Vector3(-.026, -.016, -.036),
]
const LOW_READY_FORE: Array[Vector3] = [
	Vector3(-.449, -.031, -.035), Vector3(-.405, .041, -.070), Vector3(-.537, -.070, .028),
]
# Support samples include the thickness of the coat, head, boots and weapon.
const FLOOR_CLEARANCES := {&"Hips": 0.115, &"Carrier": 0.085, &"Head": 0.113,
	&"ShinL": 0.068, &"ShinR": 0.068, &"FootL": 0.085, &"FootR": 0.085,
	&"ForeL": 0.065, &"ForeR": 0.065, &"PalmL": 0.036, &"Stock": 0.032, &"Muzzle": 0.014}

const BODY_SCENES: Array[PackedScene] = [
	preload("res://art/depot_crew.glb"), preload("res://art/depot_crew_broad.glb"),
	preload("res://art/depot_crew_tall.glb"),
]
const UNIT_BUILDS := [0, 1, 2, 1, 2, 0]
const PAINT: Shader = preload("res://art/miniature.gdshader")
const COATS := [Color("#747666"), Color("#8e5b48"), Color("#576d7a")]
const HOSTILE_COATS := [Color("#535854"), Color("#5c574c"), Color("#50514c")]
const ENAMELS := [Color("#a59d87"), Color("#ae8d6c"), Color("#9ba099")]
const GUARD_ENAMEL := Color("#a96752")
const EQUIPMENT := [&"Face0", &"Face1", &"Face2", &"Hair0", &"Hair1", &"Hair2",
	&"HardShell", &"SoftCap", &"Pack0", &"Pack1", &"Pack2"]

static var contact_mesh: PlaneMesh
var character_id := 0
var battlefield_detail := false
var build_id: int:
	get:
		return UNIT_BUILDS[character_id]
var rig: Skeleton3D
var model: Node3D
var paint: ShaderMaterial
var pieces := {}
var bones := {}
var rest := {}
var move_target := false
var cover_tier := 0
var cover_direction := Vector3.ZERO
var cover_turn := 0.0
var walk := 0.0
var crouch := 0.0
var time := 0.0
var gait := 0.0
var route_distance := 0.0
var route_length := 0.0
var walking_route := false
var start_offset := Vector3.ZERO
var end_offset := Vector3.ZERO
var end_facing := Vector3.ZERO
var stance_offset := Vector3.ZERO
var jamb_heading := Vector3.ZERO
var stance_initialized := false
var step_aside := 1.0
var step_origin := Vector3.ZERO
var step_feet: Array[Transform3D] = []
var peek_goal := Vector3.ZERO
var peek := Vector3.ZERO
var line_source := Vector3.INF
var upper_turn := 0.0
var step_centers := PackedFloat32Array()
var step_index := 0
var push_off_time := 0.0
var lead_sign := 1.0
var turn_lean := 0.0
var vale_gaze := 0.0
var vale_idle := 0.0
var previous_vale_idle := 0.0
var stride_speed := 0.0
var aim_target := false
var aim_point := Vector3.ZERO
var aim := 0.0
var sight_yaw := 0.0
var sight_pitch := 0.0
var left_leg: Leg
var right_leg: Leg
var last_peek_length := 0.0
var was_stepping := false
var previous_walk := -1.0
var previous_crouch := -1.0
var throw_time := -1.0
var recoil := 0.0
var impact := 0.0
var desired_yaw := 0.0
var facing_set := false
var configured := false
var fallen := false
var fall_settled := false
var fall_time := 0.0
var fall_direction := Vector3.ZERO
var fall_hips := Vector3.ZERO
var fall_spine := Vector3.ZERO
var fall_shift := 0.0
var fall_start := {}
var fall_end := {}
var contact_shadow: MeshInstance3D

func _ready() -> void:
	if not configured:
		configure({}, false)

func configure(gear: Dictionary, hostile: bool) -> void:
	if not rig:
		_build_rig()
	var head := clampi(int(gear.get("head", 0)), 0, 2)
	var hat := clampi(int(gear.get("helmet", 1)), 0, 2)
	var pack := clampi(int(gear.get("pack", 0)), 0, 2)
	var color := clampi(int(gear.get("color", 0)), 0, 2)
	paint.set_shader_parameter("coat", HOSTILE_COATS[color] if hostile else COATS[color])
	paint.set_shader_parameter("enamel", GUARD_ENAMEL if hostile else ENAMELS[color])
	pieces[&"CrewJacket"].visible = not hostile
	pieces[&"GuardJacket"].visible = hostile
	for piece in EQUIPMENT:
		pieces[piece].visible = false
	pieces["Face%d" % head].visible = true
	pieces["Pack%d" % pack].visible = true
	if hat == 0:
		pieces["Hair%d" % head].visible = true
	elif hat == 1:
		pieces["HardShell"].visible = true
	else:
		pieces["SoftCap"].visible = true
	configured = true

func _build_rig() -> void:
	model = BODY_SCENES[build_id].instantiate() as Node3D
	add_child(model)
	rig = model.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
	for index in rig.get_bone_count():
		var bone := rig.get_bone_name(index)
		bones[bone] = index
		rest[bone] = rig.get_bone_global_rest(index).origin
	left_leg = Leg.new(rig, bones, "L", -1.0)
	right_leg = Leg.new(rig, bones, "R", 1.0)
	var barrel: Vector3 = rest[&"Muzzle"] - rest[&"Stock"]
	sight_yaw = atan2(barrel.x, -barrel.z)
	sight_pitch = atan2(barrel.y, Vector2(barrel.x, barrel.z).length())
	paint = ShaderMaterial.new()
	paint.shader = PAINT
	paint.set_shader_parameter("grain_map", preload("res://art/uniform_grain.png"))
	paint.set_shader_parameter("face_map", preload("res://art/face_details.png"))
	for instance in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := instance as MeshInstance3D
		pieces[mesh.name] = mesh
		mesh.material_override = paint
		if battlefield_detail:
			var fine_detail := mesh.name.begins_with("Face") or mesh.name.begins_with("Hair")
			mesh.lod_bias = 0.28 if fine_detail else 0.65
	if not contact_mesh:
		var gradient := Gradient.new()
		gradient.offsets = PackedFloat32Array([0.0, 0.35, 0.8, 1.0])
		gradient.colors = PackedColorArray([Color(0.07,0.08,0.075,0.36), Color(0.07,0.08,0.075,0.26),
			Color(0.07,0.08,0.075,0.05), Color(0.07,0.08,0.075,0)])
		var texture := GradientTexture2D.new()
		texture.width = 64
		texture.height = 64
		texture.gradient = gradient
		texture.fill = GradientTexture2D.FILL_RADIAL
		texture.fill_from = Vector2(0.5,0.5)
		texture.fill_to = Vector2(1.0,0.5)
		var shadow := StandardMaterial3D.new()
		shadow.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		shadow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		shadow.albedo_texture = texture
		contact_mesh = PlaneMesh.new()
		contact_mesh.size = Vector2(0.61,0.42)
		contact_mesh.material = shadow
	contact_shadow = MeshInstance3D.new()
	contact_shadow.mesh = contact_mesh
	contact_shadow.position.y = 0.014
	contact_shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(contact_shadow)
	time = float(get_instance_id() % 57) * 0.11
	vale_idle = 1.0 if character_id == VALE_ID else 0.0
	_pose()

func face_direction(direction: Vector3) -> void:
	if Vector2(direction.x, direction.z).length_squared() < 0.00001:
		return
	desired_yaw = atan2(-direction.x, -direction.z)
	if not facing_set:
		rotation.y = desired_yaw
		facing_set = true

func begin_route(track: Curve3D, walking: bool, destination_offset := Vector3.ZERO, destination_facing := Vector3.ZERO) -> void:
	move_target = true
	route_distance = 0.0
	route_length = track.get_baked_length()
	walking_route = walking
	start_offset = stance_offset
	end_offset = destination_offset
	end_facing = destination_facing
	jamb_heading = Vector3.ZERO
	step_aside = 1.0
	push_off_time = 0.0
	step_index = 0
	var leg_length := [0.98,1.00,1.065]
	step_centers = _place_steps(track, (0.56 if walking else STEP_LENGTH) * float(leg_length[build_id]))
	lead_sign = -1.0 if angle_difference(rotation.y, desired_yaw) > 0.12 else 1.0
	gait = 0.0
	var space := get_parent_node_3d().global_transform
	left_leg.plan_steps(rig, track, step_centers, space, lead_sign < 0.0, walking, self)
	right_leg.plan_steps(rig, track, step_centers, space, lead_sign > 0.0, walking, self)

func route_offset(at: float) -> Vector3:
	var transition := minf(1.6, route_length * 0.5)
	return start_offset * (1.0 - smoothstep(0.0, transition, at)) + end_offset * smoothstep(route_length - transition, route_length, at)

func route_heading(heading: float, at: float) -> float:
	if end_facing.is_zero_approx():
		return heading
	var finish := atan2(-end_facing.x, -end_facing.z)
	var blend := smoothstep(maxf(0.0, route_length - 2.1), maxf(0.05, route_length - 0.22), at)
	return lerp_angle(heading, finish, blend)

# Accumulate a little extra travel for each change in direction. Equal intervals
# on this measure give shorter steps through a bend and full strides on the flats.
func _place_steps(track: Curve3D, step_length: float) -> PackedFloat32Array:
	var length := track.get_baked_length()
	var samples := ceili(length / 0.10)
	var interval := length / samples
	var effort := PackedFloat32Array([0.0])
	var previous := track.sample_baked(0.0)
	var heading := Vector3.ZERO
	for index in range(1, samples + 1):
		var point := track.sample_baked(index * interval)
		var direction := previous.direction_to(point)
		var bend := 0.0 if heading.is_zero_approx() else heading.angle_to(direction)
		effort.append(effort[-1] + interval + 0.28 * bend)
		heading = direction
		previous = point
	var centers := PackedFloat32Array([0.0])
	var count := maxi(2, roundi(effort[-1] / step_length))
	for number in range(1, count):
		var target := number * effort[-1] / count
		var after := effort.bsearch(target)
		var fraction := inverse_lerp(effort[after - 1], effort[after], target)
		centers.append((after - 1 + fraction) * interval)
	centers.append(length)
	# Mira gathers her first boot sooner. Vale loads his forward foot for
	# longer, while Ivo opens his longer stride after a measured first step.
	if centers.size() > 2:
		centers[1] *= [0.88, 1.04, 1.06][build_id]
	if character_id == VALE_ID and not walking_route:
		# Gather the first step and close with two shorter contacts.
		centers[1] *= 0.92
		for index in range(maxi(2, centers.size() - 3), centers.size() - 1):
			centers[index] = lerpf(centers[index], length, 0.16)
	return centers

func advance_route(distance: float, speed_ratio: float) -> void:
	route_distance = distance
	stance_offset = route_offset(distance)
	stride_speed = clampf(speed_ratio, 0.0, 1.0)
	while step_index + 2 < step_centers.size() and distance >= step_centers[step_index + 1]:
		step_index += 1
	var phase := inverse_lerp(step_centers[step_index], step_centers[step_index + 1], distance)
	gait = fposmod((step_index + phase) * 0.5, 1.0)

func finish_route() -> void:
	move_target = false
	stance_offset = end_offset
	stride_speed = 0.0
	# The final trailing step lands as the root arrives at the destination.
	var left_landed := left_leg.advance_contact(route_distance)
	var right_landed := right_leg.advance_contact(route_distance)
	if left_landed or right_landed:
		footfall.emit()
	left_leg.steps.clear()
	right_leg.steps.clear()
	previous_walk = -1.0

func planted_foot_positions() -> Dictionary:
	var result := {}
	if move_target:
		if left_leg.flat:
			result[&"FootL"] = rig.to_global(rig.get_bone_global_pose(left_leg.foot).origin)
		if right_leg.flat:
			result[&"FootR"] = rig.to_global(rig.get_bone_global_pose(right_leg.foot).origin)
	return result

static func jamb_facing(wall_direction: Vector3, offset: Vector3) -> Vector3:
	if offset.is_zero_approx():
		return Vector3.ZERO
	var normal := wall_direction.normalized()
	return (offset.slide(normal).normalized() + normal * 0.53).normalized()

func set_cover(tier: int, world_direction: Vector3, jamb_offset := Vector3.ZERO) -> void:
	cover_tier = clampi(tier, 0, 2)
	cover_direction = world_direction.slide(Vector3.UP).normalized()
	if not jamb_offset.is_zero_approx() and not cover_direction.is_zero_approx():
		jamb_heading = jamb_facing(cover_direction, jamb_offset)
	elif jamb_offset.is_zero_approx():
		jamb_heading = Vector3.ZERO
	if not stance_initialized:
		stance_offset = jamb_offset
		if not jamb_heading.is_zero_approx():
			rotation.y = atan2(-jamb_heading.x, -jamb_heading.z)
			desired_yaw = rotation.y
		stance_initialized = true
	elif not stance_offset.is_equal_approx(jamb_offset):
		step_origin = model.global_position - global_position
		step_feet = [rig.global_transform * rig.get_bone_global_pose(left_leg.foot),
			rig.global_transform * rig.get_bone_global_pose(right_leg.foot)]
		stance_offset = jamb_offset
		step_aside = 0.0

func set_peek(displacement: Vector3) -> void:
	peek_goal = displacement.slide(Vector3.UP)

func peek_ready() -> bool:
	return peek.is_equal_approx(peek_goal)

func stance_ready() -> bool:
	return not move_target and walk == 0.0 and crouch == float(cover_tier == 1) and step_aside == 1.0

func aim_at(point: Vector3) -> void:
	line_source = Vector3.INF
	aim_point = point
	aim_target = true

func aim_from_line(source: Vector3, target: Vector3) -> void:
	aim_at(target)
	line_source = source
	face_direction(target - source)

func set_aiming(active: bool) -> void:
	aim_target = active
	if not active:
		peek_goal = Vector3.ZERO

func aim_ready() -> bool:
	var facing := rotation.y + upper_turn
	return aim_target and aim >= 0.96 and peek_ready() and absf(angle_difference(facing, desired_yaw)) <= deg_to_rad(3.0)

func muzzle_position() -> Vector3:
	return rig.to_global(rig.get_bone_global_pose(bones[&"Muzzle"]).origin)

func chest_position() -> Vector3:
	return rig.to_global(rig.get_bone_global_pose(bones[&"Carrier"]).origin)

func start_throw() -> float:
	throw_time = 0.0
	return THROW_RELEASE_TIME

func throw_origin() -> Vector3:
	return rig.to_global(rig.get_bone_global_pose(bones[&"PalmL"]).origin)

func play_attack() -> void:
	recoil = 1.0

func play_hit() -> void:
	impact = 1.0

func collapse(world_direction: Vector3, shift := 0.0) -> void:
	if fallen:
		return
	fallen = true
	fall_shift = shift
	aim_target = false
	move_target = false
	throw_time = -1.0
	fall_direction = (global_basis.inverse() * world_direction).slide(Vector3.UP).normalized()
	if fall_direction.is_zero_approx():
		fall_direction = Vector3.BACK
	var heading := atan2(-fall_direction.x, -fall_direction.z)
	var prone_axis := Quaternion(Vector3.UP, heading) * Quaternion(Vector3.RIGHT, -PI * 0.5)
	# Pick the closer shoulder. Settling onto a hip keeps the pack, elbows and bent
	# knees beside the torso rather than propping the entire body above the floor.
	var left_side := prone_axis * Quaternion(Vector3.UP, 1.89)
	var right_side := prone_axis * Quaternion(Vector3.UP, -1.89)
	var hips_rot := left_side if absf(left_side.w) >= absf(right_side.w) else right_side
	var low_side := 1.0 if hips_rot == left_side else -1.0
	fall_hips = rig.get_bone_pose_position(bones[&"Hips"])
	fall_spine = rig.get_bone_pose_position(bones[&"Spine"])
	fall_end = {
		&"Hips": hips_rot, &"Chest": Quaternion.from_euler(Vector3(-0.11, -low_side * 0.08, low_side * 0.03)),
		&"Spine": Quaternion.from_euler(Vector3(-0.085,low_side * 0.07,0.025)),
		&"ClavicleL": Quaternion.IDENTITY, &"ClavicleR": Quaternion.IDENTITY,
		&"Head": Quaternion.from_euler(Vector3(-0.03, low_side * 0.22, -low_side * 0.09)),
		&"ThighL": Quaternion.from_euler(Vector3(0.46, 0.02, -0.065)),
		&"ThighR": Quaternion.from_euler(Vector3(0.21, -0.03, 0.07)),
		&"ShinL": Quaternion(Vector3.RIGHT, -0.95), &"ShinR": Quaternion(Vector3.RIGHT, -0.38),
		&"FootL": Quaternion(Vector3.RIGHT, -0.02), &"FootR": Quaternion(Vector3.RIGHT, -0.16),
		&"ArmL": Quaternion.from_euler(Vector3(0.29, -0.18, -0.10)),
		&"ForeL": Quaternion.from_euler(Vector3(0.19, -0.25, -0.08)),
		&"ArmR": Quaternion.from_euler(Vector3(-0.12, -0.06, 0.05))}
	# Let the carbine settle along the thigh, held by the firing hand.
	var barrel: Vector3 = (rest[&"Muzzle"] - rest[&"Stock"]).normalized()
	var hip_to_boot := Vector3(0.14, -0.98, -0.05).normalized()
	fall_end[&"ForeR"] = Quaternion(barrel, fall_end[&"ArmR"].inverse() * hip_to_boot)
	for bone: StringName in fall_end:
		fall_start[bone] = rig.get_bone_pose_rotation(bones[bone])

func _fall_pose(delta: float) -> void:
	fall_time = minf(FALL_DURATION, fall_time + delta)
	var t := fall_time / FALL_DURATION
	# Knees give way before the torso rolls. Arms and head arrive a little later.
	var roll := smoothstep(0.10, 0.91, t)
	var buckle := sin(PI * clampf(t / 0.77, 0.0, 1.0))
	for bone: StringName in fall_end:
		var blend := roll
		if bone in [&"Head", &"ArmL", &"ForeL", &"ArmR", &"ForeR"]:
			blend = smoothstep(0.15, 1.0, t)
		var rot: Quaternion = fall_start[bone].slerp(fall_end[bone], blend)
		if bone in [&"ThighL", &"ThighR"]:
			rot *= Quaternion(Vector3.RIGHT, 0.54 * buckle)
		elif bone in [&"ShinL", &"ShinR"]:
			rot *= Quaternion(Vector3.RIGHT, -0.87 * buckle)
		rig.set_bone_pose_rotation(bones[bone], rot)
	var hips := fall_hips + fall_direction * (0.055 + fall_shift) * roll
	hips.y = lerpf(fall_hips.y, 0.0, smoothstep(0.03, 0.96, t))
	rig.set_bone_pose_position(bones[&"Hips"], hips)
	rig.set_bone_pose_position(bones[&"Spine"], fall_spine.lerp(rest[&"Spine"] - rest[&"Hips"], roll))
	var bottom := INF
	for bone: StringName in FLOOR_CLEARANCES:
		var joint := rig.get_bone_global_pose(bones[bone]).origin
		bottom = minf(bottom, joint.y - float(FLOOR_CLEARANCES[bone]))
	# A pack and the back of the skull extend beyond their joint origins.
	var chest := rig.get_bone_global_pose(bones[&"Chest"])
	var pack: Vector3 = chest * ((rest[&"Carrier"] - rest[&"Chest"]) + Vector3(0.0, -0.05, 0.27))
	var head := rig.get_bone_global_pose(bones[&"Head"])
	bottom = minf(bottom, minf(pack.y - 0.044, (head * Vector3(0.0, 0.12, 0.01)).y - 0.105))
	if bottom < 0.008:
		hips.y += 0.008 - bottom
		rig.set_bone_pose_position(bones[&"Hips"], hips)
	contact_shadow.rotation.y = atan2(-fall_direction.x, -fall_direction.z)
	contact_shadow.scale = Vector3(1.0, 1.0, 1.0 + 2.4 * roll)
	if t >= 1.0:
		fall_settled = true
		set_process(false)

func _process(delta: float) -> void:
	if not configured or not is_visible_in_tree():
		return
	if fallen:
		_fall_pose(delta)
		return
	time += delta
	if move_target:
		push_off_time += delta
	if throw_time >= 0.0:
		throw_time += delta
		if throw_time >= THROW_FINISH_TIME:
			throw_time = -1.0
	walk = move_toward(walk, stride_speed, delta * 7.5)
	crouch = move_toward(crouch, float(cover_tier == 1 and not move_target), delta * 2.15)
	aim = move_toward(aim, float(aim_target), delta * 6.0)
	recoil = move_toward(recoil, 0.0, delta * 5.5)
	impact = move_toward(impact, 0.0, delta * 4.3)
	step_aside = minf(1.0, step_aside + delta * 2.2)
	peek = peek.move_toward(peek_goal, delta * 1.25)
	if character_id == VALE_ID:
		var at_rest := not move_target and cover_tier == 0 and not aim_target and step_aside == 1.0
		vale_idle = move_toward(vale_idle, float(at_rest) * (1.0 - walk), delta * 9.0)
	if facing_set:
		var feet_yaw := desired_yaw
		if move_target:
			feet_yaw = route_heading(desired_yaw, route_distance)
		elif not jamb_heading.is_zero_approx():
			feet_yaw = atan2(-jamb_heading.x, -jamb_heading.z)
		var yaw_error := angle_difference(rotation.y, feet_yaw)
		turn_lean = lerpf(turn_lean, clampf(yaw_error * walk, -0.30, 0.30), 1.0 - exp(-10.0 * delta))
		rotation.y = lerp_angle(rotation.y, feet_yaw, 1.0 - exp(-15.0 * delta))
		if character_id == VALE_ID:
			var look := 0.0
			if move_target and not walking_route:
				look = clampf(angle_difference(rotation.y, feet_yaw), -0.55, 0.55)
			vale_gaze = lerpf(vale_gaze, look, 1.0 - exp(-24.0 * delta))
		var twist := angle_difference(rotation.y, desired_yaw) if aim_target and not jamb_heading.is_zero_approx() else 0.0
		upper_turn = lerp_angle(upper_turn, twist, 1.0 - exp(-19.0 * delta))
	var offset := step_origin.lerp(stance_offset, smoothstep(0.0, 1.0, step_aside)) if step_aside < 1.0 else stance_offset
	model.position = global_basis.inverse() * offset
	contact_shadow.position = model.position + Vector3.UP * 0.014
	var turn := 0.0
	if cover_tier == 2 and not move_target and not cover_direction.is_zero_approx():
		var edge_angle := atan2(-cover_direction.x, -cover_direction.z)
		turn = clampf(angle_difference(rotation.y, edge_angle) * 0.45, -0.26, 0.26)
	cover_turn = move_toward(cover_turn, turn, delta * 1.5)
	_pose()

func _cycle_sample(keys: Array, phase: float) -> Vector4:
	var next := 1
	while next < PHASES.size() - 1 and phase > PHASES[next]:
		next += 1
	var t := smoothstep(PHASES[next - 1], PHASES[next], phase)
	return (keys[next - 1] as Vector4).lerp(keys[next], t)

func _pose() -> void:
	var low := smoothstep(0.0, 1.0, crouch)
	var brace := smoothstep(0.0, 1.0, aim)
	var vale_run := character_id == VALE_ID and not walking_route
	var full_run := 0.0 if walking_route else smoothstep(0.47, 0.93, walk)
	var beats := gait * 2.0 + (0.56 if walking_route else 0.38)
	var phase := fposmod(beats, 1.0)
	var side := lead_sign if floori(beats) % 2 == 1 else -lead_sign
	var cross_step := side * cos(PI * phase)
	var run := _cycle_sample(VALE_RUN_BODY if vale_run else RUN_BODY, phase)
	var body := _cycle_sample(WALK_BODY, phase).lerp(run, full_run)
	var carry := _cycle_sample(RUN_CARRY, phase)
	if vale_run and full_run > 0.0:
		carry = carry.lerp(_cycle_sample(VALE_RUN_CARRY, phase), full_run)
	var gather := 0.0
	var brake := 0.0
	if move_target:
		gather = smoothstep(0.0, 0.13, push_off_time) * (1.0 - smoothstep(0.0, 0.68, route_distance))
		var remaining := route_length - route_distance
		brake = (1.0 - smoothstep(0.08, 1.68, remaining)) * smoothstep(0.0, 0.33, remaining)
	var local_peek := global_basis.inverse() * peek
	var weight := 1.14 if build_id == 1 else (0.94 if build_id == 0 else 1.0)
	var pelvis := Quaternion.from_euler(Vector3(body.z * walk - gather * (.115 if vale_run else .075), -cross_step * walk * .105,
		cross_step * walk * .050))
	var shifting := not peek.is_zero_approx() or not is_zero_approx(last_peek_length)
	if move_target or previous_walk != walk or previous_crouch != crouch or previous_vale_idle != vale_idle or shifting or step_aside < 1.0 or was_stepping:
		var left_landed := left_leg.place_foot(rig, route_distance, low, move_target)
		var right_landed := right_leg.place_foot(rig, route_distance, low, move_target)
		if step_aside < 1.0 and not move_target:
			left_leg.shift_step(rig, step_feet[0], clampf(step_aside * 2.0, 0.0, 1.0), model.global_position, global_position + stance_offset)
			right_leg.shift_step(rig, step_feet[1], clampf(step_aside * 2.0 - 1.0, 0.0, 1.0), model.global_position, global_position + stance_offset)
		var hips_shift := Vector3(0.044, 0.0, -0.012) + vale_idle * Vector3(.027, 0.0, -.026)
		hips_shift.y = right_leg.hip_height_limit(hips_shift, Quaternion.IDENTITY, deg_to_rad(15.0), right_leg.standing_ankle())
		hips_shift = hips_shift.lerp(left_leg.kneeling_hips_shift(), low)
		if move_target:
			var transfer := .054 if vale_run else .040
			hips_shift.x = lerpf(hips_shift.x, side * sin(PI * phase) * transfer, walk)
			hips_shift.y += body.x * weight * walk - brake * (.064 if vale_run else .045)
			hips_shift.z += body.y * walk + brake * .043
			hips_shift += gather * Vector3(-lead_sign * (.052 if vale_run else .031), -.037, -.026)
		hips_shift += local_peek * .30
		if move_target or shifting or step_aside < 1.0:
			for leg: Leg in [left_leg, right_leg]:
				hips_shift.y = minf(hips_shift.y, leg.hip_height_limit(hips_shift, pelvis, deg_to_rad(11.0), leg.target_ankle))
		rig.set_bone_pose_position(bones[&"Hips"], rest[&"Hips"] + hips_shift)
		rig.set_bone_pose_rotation(bones[&"Hips"], pelvis)
		left_leg.solve(rig, hips_shift, pelvis, low)
		right_leg.solve(rig, hips_shift, pelvis, low)
		if left_landed or right_landed:
			footfall.emit()
		previous_walk = walk
		previous_crouch = crouch
		previous_vale_idle = vale_idle
		last_peek_length = peek.length_squared()
		was_stepping = step_aside < 1.0

	# The waist follows the landing pelvis. The shoulder girdle arrives later;
	# the forearms let the carried equipment settle against the ribs on impact.
	var bearing := .92 if build_id == 2 else (1.07 if build_id == 0 else 1.0)
	var settled := (1.0 - walk) * (1.0 - brace) * (1.0 - low)
	var attitude := REST_BEARING[build_id] * settled if character_id < 3 else Vector3.ZERO
	var pitch := -.023 - low * .04 + body.w * walk * bearing - gather * .19 + brake * .17 + attitude.x
	var twist := carry.x * side * walk * lerpf(.48,.85,full_run)
	var chest_yaw := sight_yaw * brace + twist + (cover_turn - .07 * low) * (1.0 - brace) + upper_turn + attitude.y
	var roll := -cross_step * walk * .034 - turn_lean * .62 + attitude.z
	# Let the torso counterbalance the weight on the forward boot.
	chest_yaw += .18 * vale_idle
	pitch += .045 * vale_idle
	roll += .043 * vale_idle
	if vale_run:
		pitch += -gather * .12 + brake * .10
		roll -= turn_lean * walk * .35
	var breath := sin(time * 1.76 + character_id) * .006 * (1.0 - .85 * walk) * (1.0 - .8 * brace)
	var glance := sin(time * .69 + character_id * 1.73) * .042 * settled
	var mid := Quaternion.from_euler(Vector3(pitch * .48 + local_peek.z * .97, chest_yaw * .42,
		roll * .46 - local_peek.x * .97))
	rig.set_bone_pose_rotation(bones[&"Spine"], mid)
	rig.set_bone_pose_position(bones[&"Spine"], rest[&"Spine"] - rest[&"Hips"])
	rig.set_bone_pose_rotation(bones[&"Chest"], Quaternion.from_euler(Vector3(
		pitch * .52 + breath + recoil * .085 + impact * .14 + local_peek.z * .33,
		chest_yaw * .58, roll * .54 + impact * .08 - local_peek.x * .33)))
	rig.set_bone_pose_rotation(bones[&"Head"], Quaternion.from_euler(Vector3(
		(-pitch * lerpf(.55, .90, vale_idle) + carry.w * full_run * .32) - brace * .045,
		-(chest_yaw - upper_turn) * .72 + vale_gaze * walk * (1.0 - brace) + glance,
		-roll * lerpf(.62, .98, vale_idle) + local_peek.x * .65 - impact * .08)))
	var collar_lift := (carry.y - .10) * walk * .32 * weight
	for n in 2:
		var d := -1.0 if n == 0 else 1.0
		var clavicle: StringName = &"ClavicleL" if n == 0 else &"ClavicleR"
		var shoulder_drop := .045 * vale_idle if n == 1 else 0.0
		rig.set_bone_pose_rotation(bones[clavicle], Quaternion.from_euler(Vector3(-.09 * walk,
			d * (.06 * brace + .08 * walk) + twist * .29, d * (collar_lift + .018 * brace) - shoulder_drop)))
	_pose_carry(brace, carry, twist, full_run)
	if line_source.is_finite() and brace > 0.001:
		# Keep the actual barrel on the vertical plane through the aperture.
		# A small waist shift compensates for the side on which the rifle rests.
		var axis := (aim_point - line_source).slide(Vector3.UP).normalized()
		var normal := axis.cross(Vector3.UP)
		var parent_pose := rig.global_transform * rig.get_bone_global_pose(bones[&"Hips"])
		var trim := 0.0
		for correction in 3:
			var gap := normal.dot(line_source - muzzle_position())
			if absf(gap) < .0005:
				break
			trim = clampf(trim + gap * 1.35, -.26, .26)
			var shift := parent_pose.basis.inverse() * (normal * trim * brace)
			rig.set_bone_pose_position(bones[&"Spine"], rest[&"Spine"] - rest[&"Hips"] + shift)
			_pose_carry(brace, carry, twist, full_run)

func _pose_carry(brace: float, carry: Vector4, twist: float, full_run: float) -> void:
	var relaxed := vale_idle * (1.0 - brace)
	var upper_carry := LOW_READY_UPPER[build_id]
	var lower_carry := LOW_READY_FORE[build_id]
	upper_carry += Vector3(walk * (carry.y * (.38 + full_run * .42) - .036), -twist * .18, -.064 * walk)
	lower_carry += Vector3(crouch * .104 + walk * (carry.z + .085), .047 * walk, .052 * walk)
	var aim_upper := Vector3(.53 + recoil * .11, -twist * .26, -.095 * walk)
	var aim_lower := Vector3(-.62, .075 * walk, .07 * walk)
	var arm := Quaternion.from_euler(upper_carry.lerp(aim_upper, brace) + Vector3(0, 0, .07 * relaxed))
	var fore := Quaternion.from_euler(lower_carry.lerp(aim_lower, brace) + Vector3(-.05 * relaxed, 0, .025 * relaxed))
	var right_parent := rig.get_bone_global_pose(bones[&"ClavicleR"])
	var left_parent := rig.get_bone_global_pose(bones[&"ClavicleL"])
	var upper: Vector3 = rest[&"ForeR"] - rest[&"ArmR"]
	var elbow: Vector3 = rest[&"ArmR"] - rest[&"ClavicleR"] + arm * upper
	if brace > 0.001:
		var target := right_parent.affine_inverse() * rig.to_local(aim_point)
		var sight := arm * fore
		var barrel: Vector3 = (rest[&"Muzzle"] - rest[&"Stock"]).normalized()
		var muzzle_from_elbow: Vector3 = rest[&"Muzzle"] - rest[&"ForeR"]
		var shoulder_frame := rig.global_transform * right_parent
		var normal := Vector3.ZERO
		var source := Vector3.ZERO
		if line_source.is_finite():
			var axis := (aim_point - line_source).slide(Vector3.UP).normalized()
			normal = shoulder_frame.basis.inverse() * axis.cross(Vector3.UP)
			source = shoulder_frame.affine_inverse() * line_source
		for correction in 4:
			var muzzle := elbow + sight * muzzle_from_elbow
			sight = Quaternion(sight * barrel, muzzle.direction_to(target)) * sight
			if not normal.is_zero_approx() and correction < 3:
				# Seat the butt on the opening side of the shoulder. Move the
				# elbow around its joint without stretching the carrying arm.
				var reach := arm * upper
				var span := upper.length()
				var gap := normal.dot(source - elbow - sight * muzzle_from_elbow)
				var lateral := clampf(normal.dot(reach) + gap * brace, -.87 * span, .87 * span)
				var projected := normal * lateral + reach.slide(normal).normalized() * sqrt(span * span - lateral * lateral)
				arm = Quaternion(reach.normalized(), projected.normalized()) * arm
				elbow = rest[&"ArmR"] - rest[&"ClavicleR"] + arm * upper
		fore = fore.slerp(arm.inverse() * sight, brace)
	rig.set_bone_pose_rotation(bones[&"ArmR"], arm)
	rig.set_bone_pose_rotation(bones[&"ForeR"], fore)
	var right_grip: Vector3 = elbow + arm * fore * (rest[&"Foregrip"] - rest[&"ForeR"])
	var grip: Vector3 = left_parent.affine_inverse() * (right_parent * right_grip) - (rest[&"ArmL"] - rest[&"ClavicleL"])
	var hint: Vector3 = arm * (rest[&"ForeL"] - rest[&"ArmL"])
	_pose_support_arm(grip, hint + Vector3(-.035 * walk, -.055 * walk, .020))

func _pose_support_arm(grip: Vector3, elbow_hint: Vector3) -> void:
	var upper: Vector3 = rest[&"ForeL"] - rest[&"ArmL"]
	var lower: Vector3 = rest[&"PalmL"] - rest[&"ForeL"]
	var palm := grip
	if throw_time >= 0.0:
		var draw_back := smoothstep(0.0, 0.20, throw_time)
		var swing := smoothstep(0.20, 0.44, throw_time)
		var recover := smoothstep(0.44, THROW_FINISH_TIME, throw_time)
		palm = grip.lerp(Vector3(-0.13, 0.17, 0.06), draw_back)
		palm = palm.lerp(Vector3(-0.055, 0.11, -0.50), swing).lerp(grip, recover)
		elbow_hint = elbow_hint.lerp(Vector3(-0.24, 0.075, 0.045), draw_back * (1.0 - recover))
	var direction := palm.normalized()
	var span := clampf(palm.length(), absf(upper.length() - lower.length()) + 0.0001,
		upper.length() + lower.length() - 0.0001)
	var along := (span * span + upper.length_squared() - lower.length_squared()) / (2.0 * span)
	var outward := elbow_hint.slide(direction).normalized()
	var elbow := direction * along + outward * sqrt(maxf(0.0, upper.length_squared() - along * along))
	var upper_pose := Quaternion(upper.normalized(), elbow.normalized())
	var lower_pose := Quaternion(lower.normalized(), (direction * span - elbow).normalized())
	rig.set_bone_pose_rotation(bones[&"ArmL"], upper_pose)
	rig.set_bone_pose_rotation(bones[&"ForeL"], upper_pose.inverse() * lower_pose)

class Footstep:
	var ankle: Vector3
	var yaw: float
	var touchdown: float
	var liftoff: float
	var landing_pitch: float
	var push_pitch: float

	func _init(at: Vector3, heading: float, start: float, end: float, heel: float, push: float) -> void:
		ankle = at
		yaw = heading
		touchdown = start
		liftoff = end
		landing_pitch = heel
		push_pitch = push

	func rolled_ankle(pitch: float, ankle_height: float) -> Vector3:
		# Pivot the boot around the heel on landing and the toe on push-off.
		var pivot := Vector3(0.0, -ankle_height, 0.056 if pitch > 0.0 else -0.145)
		var offset := pivot - Quaternion(Vector3.RIGHT, pitch) * pivot
		return ankle + Quaternion(Vector3.UP, yaw) * offset

class Leg:
	var thigh: int
	var shin: int
	var foot: int
	var side: float
	var hips_rest: Vector3
	var hip_rest: Vector3
	var ankle_rest: Vector3
	var upper_axis: Vector3
	var lower_axis: Vector3
	var upper_length: float
	var lower_length: float
	var steps: Array[Footstep] = []
	var index := 0
	var flat := false
	var target_ankle := Vector3.ZERO
	var foot_rotation := Quaternion.IDENTITY
	var swing_height := 0.16

	func _init(skeleton: Skeleton3D, bone_ids: Dictionary, suffix: String, sign_x: float) -> void:
		thigh = bone_ids["Thigh" + suffix]
		shin = bone_ids["Shin" + suffix]
		foot = bone_ids["Foot" + suffix]
		side = sign_x
		hips_rest = skeleton.get_bone_global_rest(bone_ids[&"Hips"]).origin
		hip_rest = skeleton.get_bone_global_rest(thigh).origin
		var knee_rest := skeleton.get_bone_global_rest(shin).origin
		ankle_rest = skeleton.get_bone_global_rest(foot).origin
		upper_length = hip_rest.distance_to(knee_rest)
		lower_length = knee_rest.distance_to(ankle_rest)
		upper_axis = hip_rest.direction_to(knee_rest)
		lower_axis = knee_rest.direction_to(ankle_rest)

	func standing_ankle() -> Vector3:
		return ankle_rest + Vector3(side * 0.014, 0.0, -0.15 if side > 0.0 else 0.045)

	func kneeling_knee() -> Vector3:
		# Joint center above the ground by the thickness of the trouser knee.
		return Vector3(hip_rest.x - 0.009, 0.048, hip_rest.z + upper_length * 0.36)

	func kneeling_hips_shift() -> Vector3:
		var shift := Vector3(0.013, 0.0, upper_length * 0.12)
		var to_knee := kneeling_knee() - (hip_rest + shift)
		var vertical := sqrt(maxf(0.0, upper_length * upper_length - to_knee.x * to_knee.x - to_knee.z * to_knee.z))
		shift.y = kneeling_knee().y + vertical - hip_rest.y
		return shift

	func hip_height_limit(shift: Vector3, pelvis: Quaternion, flexion: float, ankle: Vector3) -> float:
		var hip := hips_rest + pelvis * (hip_rest - hips_rest) + Vector3(shift.x, 0.0, shift.z)
		var span_squared := upper_length * upper_length + lower_length * lower_length + 2.0 * upper_length * lower_length * cos(flexion)
		var horizontal := Vector2(ankle.x - hip.x, ankle.z - hip.z)
		return ankle.y + sqrt(maxf(0.0, span_squared - horizontal.length_squared())) - hip.y

	func plan_steps(skeleton: Skeleton3D, track: Curve3D, centers: PackedFloat32Array,
			space: Transform3D, leads: bool, walking: bool, actor: Node3D) -> void:
		steps.clear()
		index = 0
		flat = true
		swing_height = 0.066 if walking else (upper_length + lower_length) * 0.43
		var first := skeleton.global_transform * skeleton.get_bone_global_pose(foot)
		steps.append(Footstep.new(first.origin, first.basis.get_euler().y,
			0.0, centers[1] * (0.055 if leads else (0.56 if walking else 0.36)), 0.0, -0.30))
		var support := 0.56 if walking else 0.38
		var length := track.get_baked_length()
		for number in range(1, centers.size()):
			var closing := number == centers.size() - 1
			var normal_step := (number % 2 == 1) == leads
			if not normal_step and not closing:
				continue
			var center := centers[number]
			var tangent := space.basis * (track.sample_baked(minf(length, center + 0.09))
				- track.sample_baked(maxf(0.0, center - 0.09)))
			var heading: float = actor.route_heading(atan2(-tangent.x, -tangent.z), center)
			# Stagger only the final landing. On the route, both feet strike
			# at the planned distance from the passing pelvis.
			var footprint := standing_ankle() if closing else ankle_rest
			var anchor: Vector3 = space * track.sample_baked(center) + actor.route_offset(center) + Quaternion(Vector3.UP, heading) * footprint
			var touchdown := center - (center - centers[number - 1]) * (support if normal_step else 0.02)
			var liftoff := length + 0.5 if closing else center + (centers[number + 1] - center) * support
			steps.append(Footstep.new(anchor, heading - side * 0.055, touchdown, liftoff,
				0.035 if closing else (0.16 if walking else 0.065), 0.0 if closing else (-0.35 if walking else -0.66)))

	func advance_contact(distance: float) -> bool:
		var previous := index
		while index + 1 < steps.size() and distance >= steps[index + 1].touchdown:
			index += 1
		return index != previous

	func place_foot(skeleton: Skeleton3D, distance: float, low: float, moving: bool) -> bool:
		var ankle := standing_ankle()
		var foot_q := Quaternion(Vector3.UP, -side * 0.055)
		var landed := false
		flat = false
		if moving:
			landed = advance_contact(distance)
			var step := steps[index]
			var course := clampf(inverse_lerp(step.touchdown, step.liftoff, distance), 0.0, 1.0)
			var pitch := step.landing_pitch * (1.0 - smoothstep(0.0, 0.19, course))
			pitch += step.push_pitch * smoothstep(0.67, 1.0, course)
			var target := step.rolled_ankle(pitch, ankle_rest.y)
			var yaw := step.yaw
			if distance > step.liftoff and index + 1 < steps.size():
				var next := steps[index + 1]
				var swing := inverse_lerp(step.liftoff, next.touchdown, distance)
				var blend := smoothstep(0.0, 1.0, swing)
				# The heel gathers early, then travels forward beneath the thigh.
				# By late swing the knee opens and the boot drops into contact.
				var lift := sin(PI * swing) * (1.0 + 0.62 * cos(PI * swing))
				var reach := step.ankle.distance_to(next.ankle)
				target = target.lerp(next.rolled_ankle(next.landing_pitch, ankle_rest.y), blend)
				target.y += minf(swing_height, reach * 0.21) * lift
				pitch = lerpf(step.push_pitch, next.landing_pitch, blend) - 0.35 * lift
				yaw = lerp_angle(step.yaw, next.yaw, blend)
			else:
				flat = absf(pitch) < 0.002
			ankle = skeleton.to_local(target)
			var world_q := Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, pitch)
			foot_q = skeleton.global_basis.get_rotation_quaternion().inverse() * world_q
		elif low > 0.0 and side < 0.0:
			# The lead foot stays down. Step the trailing boot back, raise its
			# heel, then let the knee meet the floor beside the forward boot.
			var pitch := -1.02 * low
			var toe := Vector3(0.0, -ankle_rest.y, -0.145)
			var pivot := toe - Quaternion(Vector3.RIGHT, pitch) * toe
			var knee := kneeling_knee()
			var raised_ankle_y := ankle_rest.y + pivot.y
			var height := raised_ankle_y - knee.y
			var kneel_z := knee.z + sqrt(maxf(0.0, lower_length * lower_length - height * height))
			ankle.x = lerpf(ankle.x, knee.x, low)
			ankle.z = lerpf(ankle.z, kneel_z, low)
			ankle.y = raised_ankle_y + 0.072 * sin(PI * low)
			foot_q *= Quaternion(Vector3.RIGHT, pitch)
		target_ankle = ankle
		foot_rotation = foot_q
		return landed

	func shift_step(skeleton: Skeleton3D, old: Transform3D, progress: float, rig_origin: Vector3, destination: Vector3) -> void:
		var t := smoothstep(0.0, 1.0, progress)
		var end := skeleton.to_global(target_ankle) + (destination - rig_origin)
		var at := old.origin.lerp(end, t)
		at.y += .065 * sin(PI * t)
		target_ankle = skeleton.to_local(at)
		var rotation := skeleton.global_basis.get_rotation_quaternion()
		foot_rotation = rotation.inverse() * old.basis.get_rotation_quaternion().slerp(rotation * foot_rotation, t)

	func solve(skeleton: Skeleton3D, hips_shift: Vector3, pelvis: Quaternion, low: float) -> void:
		# Solve in the pelvis rest frame. This keeps the actual sole planted while
		# the hips transfer weight and the character changes heading above it.
		var local_ankle := hips_rest + pelvis.inverse() * (target_ankle - hips_rest - hips_shift)
		var direction := hip_rest.direction_to(local_ankle)
		var span := clampf(hip_rest.distance_to(local_ankle),
			absf(upper_length - lower_length) + 0.00001, upper_length + lower_length - 0.00001)
		var along := (span * span + upper_length * upper_length - lower_length * lower_length) / (2.0 * span)
		var bend := Vector3(side * 0.055, 0.0, -1.0).slide(direction).normalized()
		if low > 0.0 and side < 0.0:
			var pole := kneeling_knee() - (hip_rest + hips_shift)
			bend = bend.lerp(pole.slide(direction).normalized(), low).normalized()
		var knee := hip_rest + direction * along + bend * sqrt(maxf(0.0, upper_length * upper_length - along * along))
		var upper_q := Quaternion(upper_axis, hip_rest.direction_to(knee))
		var lower_q := Quaternion(lower_axis, (hip_rest + direction * span - knee).normalized())
		skeleton.set_bone_pose_rotation(thigh, upper_q)
		skeleton.set_bone_pose_rotation(shin, upper_q.inverse() * lower_q)
		skeleton.set_bone_pose_rotation(foot, lower_q.inverse() * pelvis.inverse() * foot_rotation)

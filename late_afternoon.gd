extends RefCounted

static func sky(background: Color) -> Environment:
	var fill := Environment.new()
	fill.background_mode = Environment.BG_COLOR
	fill.background_color = background
	fill.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	fill.ambient_light_color = Color("#a6bddb")
	fill.ambient_light_energy = 0.53
	return fill

static func sun() -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.light_color = Color("#ffd1a0")
	light.light_energy = 1.10
	light.light_specular = 0.45
	light.rotation_degrees = Vector3(-28, 129, 0)
	return light

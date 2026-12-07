extends RefCounted

static func sky(background: Color) -> Environment:
	var fill := Environment.new()
	fill.background_mode = Environment.BG_COLOR
	fill.background_color = background
	fill.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	fill.ambient_light_color = Color("#adc9df")
	fill.ambient_light_energy = 0.48
	return fill

static func sun() -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.light_color = Color("#ffd8ad")
	light.light_energy = 0.97
	light.rotation_degrees = Vector3(-31, 117, 0)
	return light

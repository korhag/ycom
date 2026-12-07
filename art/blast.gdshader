shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float age = -1.0;
uniform float phase = 0.0;
varying flat float kind;
varying flat float opacity;
varying flat vec3 tint;
varying flat float seed;

void vertex() {
	float t = max(age, 0.0);
	float id = UV2.x;
	kind = UV2.y;
	seed = fract(id * 0.618034 + phase * 0.13);
	float angle = id * 2.39996 + phase;
	vec3 radial = vec3(cos(angle), 0.0, sin(angle));
	vec3 center = vec3(0.0, 0.48, 0.0);
	vec2 size;
	float spin = 0.0;
	if (kind < 0.5) {
		size = vec2(1.05 + min(t * 10.0, 0.85), 0.92 + min(t * 7.0, 0.60));
		opacity = 1.0 - smoothstep(0.025, 0.16, t);
		tint = vec3(1.0, 0.68, 0.22);
	} else if (kind < 1.5) {
		float flow = 1.0 - exp(-4.8 * t);
		center += radial * flow * (1.0 + 0.49 * seed);
		center.y += (-0.28 + 0.78 * seed) * flow + t * 0.88;
		size = vec2(0.42 + (0.75 + 0.4 * seed) * flow);
		spin = angle + t * (seed - 0.5);
		opacity = smoothstep(0.0, 0.075, t) * (1.0 - smoothstep(0.22, 0.65, t)) * 0.78;
		tint = mix(vec3(0.42, 0.29, 0.20), vec3(0.73, 0.68, 0.59), seed * 0.7 + flow * 0.3);
	} else {
		center += radial * t * (2.0 + 2.5 * seed);
		center.y += t * (2.4 + 2.55 * seed) - 9.2 * t * t;
		size = vec2(0.052 + 0.07 * seed, 0.13 + 0.11 * seed);
		spin = angle + t * (2.6 + id * 0.58);
		opacity = step(0.025, center.y) * (1.0 - smoothstep(0.29, 0.57, t));
		tint = mix(vec3(0.25, 0.23, 0.21), vec3(1.0, 0.66, 0.22), (1.0 - smoothstep(0.06, 0.27, t)) * step(0.42, seed));
	}
	opacity *= step(0.0, age);
	vec2 corner = (UV - 0.5) * size;
	vec2 offset = vec2(cos(spin) * corner.x - sin(spin) * corner.y, sin(spin) * corner.x + cos(spin) * corner.y);
	vec4 view_center = MODELVIEW_MATRIX * vec4(center, 1.0);
	view_center.xy += offset;
	POSITION = PROJECTION_MATRIX * view_center;
}

void fragment() {
	vec2 p = (UV - 0.5) * 2.0;
	float r = dot(p, p);
	float mask;
	vec3 color = tint;
	if (kind < 0.5) {
		mask = 1.0 - smoothstep(0.04, 0.99, r);
		color = mix(tint, vec3(1.0, 0.96, 0.75), 1.0 - smoothstep(0.0, 0.36, r));
	} else if (kind < 1.5) {
		float edge = r + sin(9.5 * p.x + 4.5 * p.y + seed * 7.0) * 0.10 + sin(10.0 * p.y - p.x) * 0.07;
		mask = 1.0 - smoothstep(0.25, 0.90, edge);
		color *= 0.90 + p.y * 0.11;
	} else {
		mask = 1.0 - smoothstep(0.72, 1.0, abs(p.x + 0.27 * p.y) + abs(p.y) * 0.62);
	}
	// Procedural swatches above are authored in sRGB.
	ALBEDO = OUTPUT_IS_SRGB ? color : pow(color, vec3(2.2));
	ALPHA = mask * opacity;
}

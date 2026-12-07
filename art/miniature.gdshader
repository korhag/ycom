shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec4 coat : source_color;
uniform vec4 enamel : source_color;
uniform sampler2D grain_map : repeat_enable, filter_linear_mipmap;
uniform sampler2D face_map : repeat_disable, filter_linear_mipmap;

varying float surface_family;
varying float base_roughness;

void vertex() {
    vec3 pigment = COLOR.rgb;
    if (!OUTPUT_IS_SRGB) {
        pigment = mix(pigment / 12.92, pow((pigment + 0.055) / 1.055, vec3(2.4)), step(vec3(0.04045), pigment));
    }
    surface_family = floor(UV.x * 0.5 + 0.01);
    float dye = UV.x - 2.0 * surface_family;
    if (dye > 0.25) {
        pigment *= dye > 0.75 ? enamel.rgb : coat.rgb;
    }
    base_roughness = UV.y;
    COLOR.rgb = pigment;
}

void fragment() {
    vec3 grain = texture(grain_map, UV2).rgb - vec3(0.5);
    float variation = 0.12 * grain.r + 0.21 * grain.b;
    float sheen = 0.20;
    float metal = 0.0;
    if (surface_family > 0.5 && surface_family < 1.5) {
        variation = 0.13 * grain.g + 0.27 * grain.b;
        sheen = 0.31;
    } else if (surface_family > 1.5 && surface_family < 2.5) {
        variation = 0.09 * grain.g + 0.25 * grain.b;
        metal = 0.38 + 0.19 * grain.b;
        sheen = 0.43;
    } else if (surface_family > 2.5) {
        variation = 0.035 * grain.g + 0.055 * grain.b;
        sheen = 0.30;
    }
    vec3 pigment = COLOR.rgb;
    if (surface_family > 4.5) {
        vec3 detail = texture(face_map, UV2).rgb * 2.0;
        if (!OUTPUT_IS_SRGB) {
            detail = pow(detail, vec3(2.2));
        }
        pigment *= mix(vec3(1.0), detail, COLOR.a);
    }
    ALBEDO = pigment * (1.0 + variation);
    ROUGHNESS = clamp(base_roughness + grain.b * 0.12, 0.25, 0.98);
    METALLIC = metal;
    SPECULAR = sheen;
}

shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	// petites bosses pour casser l'aspect "boite"
	float b = vnoise(world_pos.xz * 1.7 + world_pos.y) - 0.5;
	VERTEX += NORMAL * b * 0.12;
}

void fragment() {
	vec3 p = world_pos;
	float shade = vnoise(p.xz * 3.0 + p.y * 2.0) * 0.6 + vnoise(p.xz * 11.0 - p.y * 7.0) * 0.4;
	float tint = hash12(floor(p.xz / 15.0));
	vec3 col = mix(vec3(0.17, 0.29, 0.12), vec3(0.27, 0.38, 0.15), tint) * (0.6 + 0.7 * shade);
	ALBEDO = col;
	ROUGHNESS = 1.0;
	BACKLIGHT = vec3(0.15, 0.2, 0.05);
}

shader_type spatial;

#include "res://shaders/common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float lat = UV.y;
	vec3 col = vec3(0.45, 0.42, 0.38) * (0.8 + 0.4 * fbm(world_pos.xz * 3.0));
	if (abs(lat) < 1.3 && fract(UV.x / 0.6) < 0.35) {
		col = vec3(0.30, 0.24, 0.18);
	}
	if (abs(abs(lat) - 0.72) < 0.05) {
		col = vec3(0.55, 0.55, 0.58);
	}
	ALBEDO = col;
	ROUGHNESS = 0.9;
}

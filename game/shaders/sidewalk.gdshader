shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/common.gdshaderinc"

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz;
	vec3 col;
	if (world_normal.y > 0.5) {
		// dalles de trottoir 1 m avec joints
		vec2 g = fract(p);
		float joint = step(0.96, max(g.x, g.y));
		col = vec3(0.62, 0.61, 0.58) * (0.9 + 0.12 * hash12(floor(p))) * (0.9 + 0.15 * vnoise(p * 4.0));
		col *= 1.0 - 0.2 * joint;
	} else {
		// bordure en pierre / beton
		col = vec3(0.70, 0.69, 0.66) * (0.9 + 0.1 * vnoise(p * 8.0 + world_pos.y));
	}
	ALBEDO = col;
	ROUGHNESS = 0.9;
}

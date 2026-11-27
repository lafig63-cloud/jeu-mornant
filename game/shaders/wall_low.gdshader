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
	float k = hash12(floor(p / 20.0));
	vec3 base = mix(vec3(0.86, 0.82, 0.74), mix(vec3(0.78, 0.72, 0.62), vec3(0.90, 0.88, 0.82), step(0.5, k)), step(0.33, k));
	vec3 col = base * (0.85 + 0.2 * vnoise(vec2(p.x + p.y, world_pos.y) * 4.0));
	if (world_normal.y > 0.7) {
		col = vec3(0.62, 0.58, 0.54); // couvertine
	}
	col *= mix(0.75, 1.0, smoothstep(0.0, 0.5, UV.y));
	ALBEDO = col;
	ROUGHNESS = 0.95;
}

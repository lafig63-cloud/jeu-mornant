shader_type spatial;
render_mode diffuse_burley;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = (MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz;
}

void fragment() {
	vec3 col = COLOR.rgb * 0.92;
	if (world_normal.y > 0.7) {
		col = vec3(0.12, 0.11, 0.10);
	} else if (UV.y > 0.9) {
		col = vec3(0.55, 0.5, 0.45);
	}
	ALBEDO = col;
	ROUGHNESS = 0.9;
}

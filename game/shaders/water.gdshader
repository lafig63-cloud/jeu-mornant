shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

#include "res://shaders/common.gdshaderinc"

uniform vec3 deep_color : source_color = vec3(0.16, 0.27, 0.30);
uniform vec3 shallow_color : source_color = vec3(0.26, 0.40, 0.40);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz;
	float t = TIME;
	float h1 = vnoise(p * 0.6 + vec2(t * 0.3, t * 0.2));
	float h2 = vnoise(p * 1.7 - vec2(t * 0.25, -t * 0.4));
	vec3 col = mix(deep_color, shallow_color, h1 * 0.6 + h2 * 0.4);
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	col = mix(col, vec3(0.6, 0.7, 0.8), fres * 0.5);
	ALBEDO = col;
	ROUGHNESS = 0.05;
	METALLIC = 0.1;
	SPECULAR = 0.8;
	NORMAL_MAP = normalize(vec3(h1 - 0.5, h2 - 0.5, 2.5)) * 0.5 + 0.5;
	NORMAL_MAP_DEPTH = 0.6;
}

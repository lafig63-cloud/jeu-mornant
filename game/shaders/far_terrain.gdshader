shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/common.gdshaderinc"

uniform sampler2D landcover : source_color, filter_linear_mipmap, repeat_disable;
// zone ou le terrain detaille est charge : on n'y dessine pas le terrain lointain
uniform vec2 focus = vec2(0.0);
uniform float hole_radius = 800.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (distance(world_pos.xz, focus) < hole_radius) {
		discard;
	}
	float n = fbm(world_pos.xz * 0.004);
	vec3 generic = mix(vec3(0.36, 0.48, 0.24), vec3(0.55, 0.55, 0.32), smoothstep(0.35, 0.7, n));
	generic = mix(generic, vec3(0.22, 0.36, 0.18), smoothstep(0.55, 0.8, fbm(world_pos.xz * 0.0013 + 7.0)));
	vec3 col = generic;
	if (UV.x > 0.0 && UV.x < 1.0 && UV.y > 0.0 && UV.y < 1.0) {
		col = texture(landcover, UV).rgb;
	}
	ALBEDO = col;
	ROUGHNESS = 1.0;
	SPECULAR = 0.1;
}

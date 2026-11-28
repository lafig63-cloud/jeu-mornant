shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/common.gdshaderinc"

uniform sampler2D landcover : source_color, filter_linear_mipmap, repeat_disable;
// tuiles de terrain detaille deja affichees (1 pixel par tuile) : on n'y dessine pas le terrain
// lointain. Partout ailleurs (tuile pas encore chargee), le terrain lointain bouche le trou.
uniform sampler2D chunk_mask : filter_nearest, repeat_disable;
uniform vec2 mask_origin = vec2(0.0);   // cle (x, z) de la tuile du pixel (0, 0)
uniform vec2 mask_size = vec2(1.0);     // nombre de tuiles en x et z
uniform float chunk_size = 500.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 key = floor(world_pos.xz / chunk_size) - mask_origin;
	if (all(greaterThanEqual(key, vec2(0.0))) && all(lessThan(key, mask_size))) {
		if (texture(chunk_mask, (key + 0.5) / mask_size).r > 0.5) {
			discard;
		}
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

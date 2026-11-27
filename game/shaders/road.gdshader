shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/common.gdshaderinc"

// 0 enrobe, 1 pave / place pietonne, 2 chemin de terre, 3 sentier, 4 parking (enrobe sans lignes)
uniform int surface = 0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	// UV.x = metres le long de la route, UV.y = decalage lateral (m)
	// COLOR : r = ligne centrale, g = lignes de rive, b = passage pieton, a = largeur / 20
	float along = UV.x;
	float lat = UV.y;
	float half_w = COLOR.a * 10.0;
	vec2 p = world_pos.xz;
	float n = fbm(p * 1.3);
	vec3 col;
	float rough = 0.85;
	if (surface == 0 || surface == 4) {
		col = vec3(0.21, 0.21, 0.22) * (0.85 + 0.3 * n);
		// rapiecages et usure
		float patchy = smoothstep(0.62, 0.66, vnoise(p * 0.12));
		col = mix(col, col * 0.78, patchy);
		if (surface == 0) {
			// traces de roues plus claires
			float tracks = smoothstep(0.6, 0.0, abs(abs(lat) - half_w * 0.5)) * 0.06;
			col += tracks;
			float paint = 0.0;
			if (COLOR.r > 0.5 && abs(lat) < 0.07 && fract(along / 9.0) < 0.45) {
				paint = 1.0;
			}
			if (COLOR.g > 0.5 && abs(abs(lat) - (half_w - 0.35)) < 0.07) {
				paint = 1.0;
			}
			if (COLOR.b > 0.99 && abs(lat) < half_w - 0.25 && fract(lat / 1.0) < 0.5) {
				paint = 1.0;
			}
			paint *= 0.75 + 0.25 * vnoise(p * 6.0); // peinture un peu usee
			col = mix(col, vec3(0.86, 0.86, 0.83), paint);
		}
	} else if (surface == 1) {
		vec2 g = fract(p * 2.5);
		float joint = step(0.9, max(g.x, g.y));
		col = vec3(0.55, 0.52, 0.48) * (0.85 + 0.25 * hash12(floor(p * 2.5))) * (1.0 - joint * 0.25);
	} else if (surface == 2) {
		col = vec3(0.50, 0.43, 0.33) * (0.8 + 0.4 * n);
		col = mix(col, vec3(0.36, 0.45, 0.22), smoothstep(0.55, 0.15, abs(lat)) * 0.7);
		rough = 1.0;
	} else {
		col = vec3(0.58, 0.52, 0.42) * (0.8 + 0.4 * n);
		rough = 1.0;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.3;
}

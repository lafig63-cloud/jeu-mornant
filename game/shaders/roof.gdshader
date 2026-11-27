shader_type spatial;
render_mode diffuse_burley, cull_disabled;

#include "res://shaders/common.gdshaderinc"

// COLOR.a : 0 tuiles canal (UV.x le long de la gouttiere, UV.y depuis le faitage), 1 toit plat
varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 col = COLOR.rgb;
	vec2 p = world_pos.xz;
	float rough = 0.8;
	if (COLOR.a < 0.5) {
		float row = floor(UV.y / 0.36);
		float u = UV.x / 0.21 + row * 0.5;
		float canal = 0.72 + 0.28 * sin(fract(u) * PI);
		float edge = smoothstep(0.0, 0.12, fract(UV.y / 0.36));
		float tile_var = 0.85 + 0.3 * hash12(vec2(floor(u), row));
		float moss = smoothstep(0.55, 0.8, fbm(p * 0.5)) * 0.4;
		col = col * canal * mix(0.75, 1.0, edge) * tile_var;
		col = mix(col, vec3(0.32, 0.33, 0.2), moss);
		// fade du motif au loin (evite le moirage)
		float far = smoothstep(60.0, 160.0, length(world_pos - CAMERA_POSITION_WORLD));
		col = mix(col, COLOR.rgb * 0.88, far);
	} else {
		col *= 0.85 + 0.25 * vnoise(p * 3.0) + 0.1 * hash12(floor(p * 8.0));
		rough = 0.95;
	}
	ALBEDO = col;
	ROUGHNESS = rough;
}

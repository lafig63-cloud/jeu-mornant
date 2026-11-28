shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/common.gdshaderinc"

// couleur du sol (2 m / pixel) et classes de sol (R = classe, G = orientation des rangs, B = variante)
uniform sampler2D landcover : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2D classes : filter_nearest, repeat_disable;
// photos aeriennes IGN (1 m / pixel), meme rectangle que landcover
uniform sampler2D ortho : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool use_ortho = false;
// photo a 50 cm de la tuile (x0, z0, taille en m)
uniform sampler2D ortho_hi : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform vec3 hi_rect = vec3(0.0, 0.0, 500.0);
uniform bool use_hi = false;

varying vec3 world_pos;
varying vec3 world_normal;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

// motif de rangs (champs, vignes, pelouse tondue). Renvoie 0..1, attenue au loin.
float rows(float q, float spacing, float width) {
	float fw = fwidth(q) / spacing;
	float f = fract(q / spacing);
	float r = smoothstep(width, width * 0.5, abs(f - 0.5) * 2.0);
	return mix(r, width, smoothstep(0.15, 0.6, fw));
}

void fragment() {
	vec3 base = texture(landcover, UV).rgb;
	vec4 c = texture(classes, UV);
	int cls = int(round(c.r * 255.0));
	float ang = c.g * PI;
	float variant = c.b;
	vec2 p = world_pos.xz;
	vec2 perp = vec2(-sin(ang), cos(ang));
	float q = dot(p, perp);
	float n = fbm(p * 0.25) * 0.6 + vnoise(p * 2.5) * 0.4;
	float big = vnoise(p * 0.008);
	vec3 col = base * (0.85 + 0.25 * n) * (0.94 + 0.12 * big);
	float rough = 0.95;

	if (cls == 0) {            // prairie : herbe et petites fleurs
		float fl = step(0.985, hash12(floor(p * 6.0)));
		col = mix(col, vec3(0.95, 0.92, 0.6), fl * 0.6 * (1.0 - smoothstep(20.0, 60.0, length(world_pos - CAMERA_POSITION_WORLD))));
	} else if (cls == 1) {     // pelouse tondue
		float s = step(0.5, fract(q / 2.4));
		col *= 0.93 + 0.1 * s;
	} else if (cls == 2) {     // champ cultive
		float r = rows(q, 0.75, 0.45);
		vec3 soil = vec3(0.42, 0.33, 0.24) * (0.85 + 0.3 * n);
		if (variant < 0.33) {        // labour
			col = mix(soil * 0.75, soil * 1.1, r);
		} else if (variant < 0.66) { // jeunes pousses
			col = mix(soil, base * 1.1, r);
		} else {                     // culture haute
			col = mix(base * 0.8, base * 1.1, r);
		}
	} else if (cls == 3) {     // vigne : terre sous les rangs, herbe entre
		float r = rows(q, 2.2, 0.35);
		col = mix(col, vec3(0.45, 0.36, 0.26) * (0.85 + 0.3 * n), r);
	} else if (cls == 4) {     // verger
		float s = step(0.5, fract(q / 5.0));
		col *= 0.95 + 0.06 * s;
	} else if (cls == 5) {     // sous-bois
		col = mix(col * 0.75, vec3(0.30, 0.24, 0.16), 0.35 + 0.3 * vnoise(p * 1.3));
	} else if (cls == 6) {     // gravier
		float g = hash12(floor(p * 9.0));
		col = vec3(0.68, 0.63, 0.54) * (0.8 + 0.35 * g);
	} else if (cls == 7) {     // dalles / pave
		vec2 t = fract(p * 2.0);
		float joint = step(0.93, max(t.x, t.y));
		col = col * (0.95 + 0.1 * hash12(floor(p * 2.0))) * (1.0 - 0.25 * joint);
	} else if (cls == 8) {     // enrobe (parkings, allees goudronnees)
		col = vec3(0.24, 0.24, 0.25) * (0.85 + 0.3 * n);
		rough = 0.85;
	} else if (cls == 10) {    // terrain de sport : bandes de tonte
		col *= 0.92 + 0.12 * step(0.5, fract(q / 5.0));
	} else if (cls == 11) {    // terre nue
		col = mix(col, vec3(0.48, 0.40, 0.30), 0.5) * (0.85 + 0.3 * n);
	}
	float slope = 1.0 - world_normal.y;
	if (use_ortho) {
		// la vraie couleur vient de la photo ; le dessin ne garde que le grain de pres (rangs, gravier...)
		vec3 lw = vec3(0.299, 0.587, 0.114);
		vec3 o = texture(ortho, UV).rgb;
		if (use_hi) {
			vec2 huv = (world_pos.xz - hi_rect.xy) / hi_rect.z;
			if (huv.x >= 0.0 && huv.x <= 1.0 && huv.y >= 0.0 && huv.y <= 1.0) {
				o = texture(ortho_hi, huv).rgb;
			}
		}
		// les photos sont claires et un peu voilees : on les assombrit et on ravive les couleurs
		o = pow(o, vec3(1.2));
		float lo = dot(o, lw);
		o = mix(vec3(lo), o, 1.3) * vec3(1.05, 1.02, 0.92);
		float grain = clamp(dot(col, lw) / max(dot(base, lw), 0.04), 0.8, 1.2);
		float near = 1.0 - smoothstep(30.0, 120.0, length(world_pos - CAMERA_POSITION_WORLD));
		col = o * mix(1.0, grain, near * 0.7) * (0.94 + 0.12 * n);
		rough = 0.95;
	} else {
		// pentes fortes : terre / roche
		col = mix(col, vec3(0.42, 0.37, 0.30) * (0.8 + 0.4 * n), smoothstep(0.32, 0.58, slope));
	}
	ALBEDO = col;
	ROUGHNESS = rough;
	SPECULAR = 0.2;
}

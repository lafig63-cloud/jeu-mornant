shader_type spatial;
render_mode diffuse_burley;

#include "res://shaders/common.gdshaderinc"

// Facades. COLOR.rgb = couleur d'enduit ; COLOR.a = code (entier 0..255 / 255) :
//   type (code % 16) : 0 aveugle, 1 industriel, 2 maison, 3 maison cote rue (porte),
//                      4 immeuble, 5 immeuble cote rue avec commerce, 6 immeuble cote rue (porte),
//                      7 chaine d'angle en pierre, 8 genoise (sous le toit), 9 soubassement,
//                      10 mur d'eglise, 11 clocher, 12 dalle de balcon, 13 garde-corps
//   +16 : facade en pierre apparente (pierre doree du Lyonnais)
//   +32 : maison ancienne (fenetres a petits bois, encadrements en pierre, persiennes)
// Murs (types 0-6, 10, 11) : UV.x = numero de travee (la travee 0 est au milieu), UV.y = metres
// au-dessus du sol. Elements rapportes (7, 8, 12, 13) : UV en metres.
//
// Les fenetres sont creusees "en trompe-l'oeil" (parallaxe) : on voit l'epaisseur du mur,
// l'ombre du linteau et la vitre en retrait, sans ajouter de geometrie.

// 0 le jour, 1 la nuit (regle par le jeu selon l'heure) : fenetres eclairees
global uniform float night;

varying vec3 world_pos;
varying vec3 w_nrm;

const float BAY_HOUSE = 3.8;
const float BAY_APT = 3.2;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

vec3 glass_col(vec3 v, vec3 n, float seed) {
	float fres = pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
	vec3 inside = mix(vec3(0.04, 0.045, 0.05), vec3(0.16, 0.13, 0.10), seed * 0.7);
	// reflet du ciel plus fort quand on regarde de biais ou vers le haut
	vec3 sky = mix(vec3(0.62, 0.70, 0.78), vec3(0.45, 0.55, 0.68), clamp(-v.y * 2.0, 0.0, 1.0));
	return mix(inside, sky, 0.18 + 0.65 * fres);
}

vec3 stone_wall(vec2 q, vec3 tint) {
	// moellons de pierre doree : assises de hauteur variable, joints clairs
	float rowh = 0.3;
	float row = floor(q.y / rowh);
	float off = hash12(vec2(row, 3.1)) * 0.6;
	float len = 0.45 + 0.3 * hash12(vec2(row, 7.7));
	float bx = floor((q.x + off) / len);
	float fx = fract((q.x + off) / len);
	float fy = fract(q.y / rowh);
	float h = hash12(vec2(bx, row));
	vec3 c = mix(vec3(0.74, 0.58, 0.36), vec3(0.83, 0.70, 0.50), h) * (0.85 + 0.3 * vnoise(q * 9.0));
	c = mix(c, tint, 0.25);
	float joint = step(fx, 0.04) + step(fy, 0.07);
	return mix(c, vec3(0.80, 0.76, 0.68), clamp(joint, 0.0, 1.0) * 0.8);
}

// Ouverture creusee de profondeur d (m). p = position locale (m) par rapport au centre,
// hs = demi-taille. Renvoie : x = 0 mur, 1 fond (vitre/porte), 2 tableau lateral, 3 linteau, 4 appui ;
// yz = coordonnees sur le fond.
vec3 recess(vec2 p, vec2 hs, float d, vec3 v, vec3 n, vec3 t) {
	if (abs(p.x) > hs.x || abs(p.y) > hs.y) {
		return vec3(0.0, p);
	}
	float vn = max(dot(v, n), 0.08);
	vec2 vt = vec2(dot(v, t), v.y);
	vec2 back = p - vt / vn * d;
	if (abs(back.x) <= hs.x && abs(back.y) <= hs.y) {
		return vec3(1.0, back);
	}
	if (back.y > hs.y) {
		return vec3(3.0, back);
	}
	if (back.y < -hs.y) {
		return vec3(4.0, back);
	}
	return vec3(2.0, back);
}

vec3 shutter(vec2 q, vec3 c, bool louvres, float dist) {
	// motif attenue avec la distance pour eviter le moirage
	float k = 1.0 - smoothstep(5.0, 18.0, dist);
	if (louvres) {
		return c * mix(0.88, 0.75 + 0.25 * smoothstep(0.2, 0.8, fract(q.y / 0.07)), k);
	}
	return c * mix(0.94, 0.88 + 0.12 * step(0.06, fract(q.x / 0.14)), k);
}

void fragment() {
	vec3 base = COLOR.rgb;
	int code = int(round(COLOR.a * 255.0));
	int typ = code % 16;
	bool stone = (code / 16) % 2 == 1;
	bool old = (code / 32) % 2 == 1;
	vec2 p = world_pos.xz;
	vec3 v = normalize(CAMERA_POSITION_WORLD - world_pos);
	vec3 n = normalize(w_nrm);
	vec3 t = normalize(vec3(-n.z, 0.0, n.x));
	float along = dot(world_pos, t);
	float crepi = vnoise(vec2(along, world_pos.y) * 3.0) * 0.5 + vnoise(vec2(along, world_pos.y) * 13.0) * 0.5;
	vec3 col = base * (0.86 + 0.18 * crepi);
	if (stone) {
		col = stone_wall(vec2(along, world_pos.y), base);
	}
	float rough = 0.93;
	float metal = 0.0;
	vec3 lit = vec3(0.0);
	float bx = fract(UV.x);
	float bay = floor(UV.x);
	float y = UV.y;
	float bseed = hash12(floor(base.rg * 255.0 + 0.5) + floor(p / 40.0));
	// couleurs de volets courantes dans la region : gris-vert, bleu-gris, brun, bordeaux, gris clair
	vec3 sh_col = vec3(0.38, 0.47, 0.42);
	if (bseed > 0.2) sh_col = vec3(0.42, 0.50, 0.58);
	if (bseed > 0.4) sh_col = vec3(0.45, 0.30, 0.20);
	if (bseed > 0.6) sh_col = vec3(0.45, 0.16, 0.15);
	if (bseed > 0.8) sh_col = vec3(0.70, 0.70, 0.66);
	vec3 frame_col = old ? vec3(0.88, 0.84, 0.76) : vec3(0.93, 0.93, 0.91);
	float dist = length(world_pos - CAMERA_POSITION_WORLD);

	if (typ == 7) {
		// chaine d'angle : blocs alternes long / court
		float row = floor(y / 0.32);
		float w = mod(row, 2.0) < 0.5 ? 0.48 : 0.30;
		if (UV.x > w) {
			discard;
		}
		col = stone_wall(vec2(UV.x * 0.3, y), vec3(0.86, 0.80, 0.68)) * 1.05;
		if (fract(y / 0.32) < 0.06 || UV.x > w - 0.03) col *= 0.75;
	} else if (typ == 8) {
		// genoise : deux rangs de tuiles canal en bout, joints a la chaux
		float rowh = 0.17;
		float row = floor(y / rowh);
		float u = UV.x / 0.2 + row * 0.5;
		float fx = fract(u);
		float fy = fract(y / rowh);
		float round_tile = 1.0 - smoothstep(0.35, 0.5, length(vec2(fx - 0.5, (fy - 0.15) * 0.8)));
		col = mix(vec3(0.90, 0.87, 0.80), vec3(0.62, 0.30, 0.18) * (0.8 + 0.3 * hash12(vec2(floor(u), row))), round_tile);
		col *= mix(0.55, 1.0, fy);
		if (y < 0.02) col = base * 0.6;
	} else if (typ == 12) {
		col = vec3(0.78, 0.77, 0.74) * (0.9 + 0.1 * crepi);
	} else if (typ == 13) {
		// garde-corps : main courante + barreaux
		if (y > 0.92) {
			col = vec3(0.15, 0.15, 0.16);
			metal = 0.5;
			rough = 0.5;
		} else if (fract(UV.x / 0.12) > 0.2 && y > 0.08) {
			discard;
		} else {
			col = vec3(0.15, 0.15, 0.16);
			metal = 0.5;
			rough = 0.5;
		}
	} else if (typ == 1) {
		// industriel : bardage nervure + bandeau vitre + porte sectionnelle
		col *= 0.92 + 0.08 * step(0.5, fract(UV.x * 10.0));
		if (y > 3.2 && y < 4.0) {
			col = glass_col(v, n, 0.2) * 0.8;
			rough = 0.2;
		}
		if (bx > 0.3 && bx < 0.7 && y > 0.0 && y < 4.2 && bay == 0.0) {
			col = vec3(0.55, 0.56, 0.57) * (0.9 + 0.1 * step(0.5, fract(y * 3.0)));
		}
	} else if (typ == 9) {
		col = stone_wall(vec2(along * 0.8, y * 1.2), base);
	} else if (typ == 10) {
		// eglise : pierre de taille, baies hautes et etroites en plein cintre (vitraux)
		col = stone_wall(vec2(along * 0.8, y * 1.2), base);
		vec2 q = vec2((bx - 0.5) * 4.5, y - 5.0);
		vec2 hs = vec2(0.45, 1.8);
		float ac = hs.y - hs.x;
		bool inside = q.y < ac || length(vec2(q.x, q.y - ac)) < hs.x;
		if (inside) {
			vec3 r = recess(q, hs, 0.5, v, n, t);
			if (r.x == 1.0) {
				vec2 cell = floor(r.yz / 0.18);
				vec3 vit = vec3(hash12(cell), hash12(cell + 5.0), hash12(cell + 9.0));
				col = mix(vec3(0.10, 0.12, 0.2), vit * 0.5, 0.5) * (0.6 + 0.4 * step(0.1, fract(r.y / 0.18)));
				rough = 0.2;
			} else if (r.x > 1.5) {
				col *= r.x == 3.0 ? 0.45 : 0.7;
			}
		}
	} else if (typ == 11) {
		// etage des cloches : deux baies jumelles en plein cintre avec abat-sons
		col = stone_wall(vec2(along * 0.8, y * 1.2 + 31.0), base);
		float w = 0.5;
		float cx = abs(UV.x) - 0.75;
		vec2 q = vec2(cx, y - 1.9);
		vec2 hs = vec2(w, 1.3);
		float ac = hs.y - w;
		bool inside = q.y < ac || length(vec2(q.x, q.y - ac)) < w;
		if (inside) {
			vec3 r = recess(q, hs, 0.6, v, n, t);
			if (r.x == 1.0) {
				col = vec3(0.30, 0.22, 0.15) * (0.55 + 0.45 * smoothstep(0.3, 0.7, fract(r.z / 0.16)));
			} else if (r.x > 1.5) {
				col *= r.x == 3.0 ? 0.4 : 0.65;
			}
		}
		if (y < 0.18 || y > 3.85) col = vec3(0.82, 0.76, 0.64) * (0.9 + 0.1 * crepi);
	} else if (typ >= 2 && typ <= 6) {
		bool apt = typ >= 4;
		bool front = typ == 3 || typ >= 5;
		bool shop = typ == 5;
		float fh = apt ? 3.0 : 2.9;
		float bw = apt ? BAY_APT : BAY_HOUSE;
		float level = floor(y / fh);
		float fy = y - level * fh;                 // metres dans l'etage
		vec2 q = vec2((bx - 0.5) * bw, 0.0);       // metres depuis l'axe de la travee
		// une valeur aleatoire par fenetre (constante sur toute la fenetre)
		float wside = floor(n.x * 2.0 + 2.5) * 5.0 + floor(n.z * 2.0 + 2.5);   // differe selon l orientation du mur
		float wseed = hash12(vec2(bay * 7.31 + bseed * 91.0 + wside * 13.1, level * 3.7 + wside));
		vec2 hs = apt ? vec2(0.62, 0.78) : vec2(0.55, 0.72);
		float wy = 1.0 + hs.y;                     // centre de la fenetre dans l'etage
		bool door_bay = front && bay == 0.0 && level < 0.5;
		if (level < 0.5 && shop) {
			// vitrine en retrait + bandeau d'enseigne
			vec2 sp = vec2(q.x, y - 1.35);
			vec3 r = recess(sp, vec2(bw * 0.42, 1.1), 0.22, v, n, t);
			if (r.x == 1.0) {
				col = glass_col(v, n, wseed) * 1.1;
				lit = vec3(1.0, 0.86, 0.62) * 1.6;
				if (abs(r.y) > bw * 0.42 - 0.07 || r.z < -1.0) { col = vec3(0.18, 0.19, 0.2); lit = vec3(0.0); }
				rough = 0.08;
				metal = 0.2;
			} else if (r.x > 1.5) {
				col = vec3(0.22, 0.22, 0.23) * (r.x == 3.0 ? 0.5 : 1.0);
			} else if (y > 2.55 && y < 3.0) {
				col = sh_col * 0.8;
			}
		} else if (door_bay) {
			vec2 dp = vec2(q.x, y - 1.1);
			vec2 dh = apt ? vec2(0.75, 1.15) : vec2(0.5, 1.08);
			vec3 r = recess(dp, dh, 0.25, v, n, t);
			if (r.x == 1.0) {
				vec3 wood = mix(vec3(0.36, 0.22, 0.13), vec3(0.26, 0.31, 0.36), step(0.5, bseed));
				if (apt) wood = vec3(0.18, 0.19, 0.20);
				vec2 pp = abs(vec2(r.y, r.z));
				float panel = step(0.08, fract((r.z + dh.y) / 0.55)) * step(0.06, dh.x - pp.x);
				col = wood * (0.8 + 0.2 * panel);
				if (apt && r.z > 0.2) col = glass_col(v, n, 0.5);
				rough = 0.6;
			} else if (r.x > 1.5) {
				col *= r.x == 3.0 ? 0.42 : (r.x == 4.0 ? 0.8 : 0.66);
			} else if (old && abs(q.x) < dh.x + 0.16 && y < 2.0 * dh.y + 0.16) {
				col = stone_wall(vec2(along, y), frame_col);
			}
		} else if (y > 0.0) {
			vec2 wp = vec2(q.x, fy - wy);
			bool closed = wseed < 0.22;
			vec3 r = recess(wp, hs, 0.2, v, n, t);
			if (r.x == 1.0) {
				vec2 g = r.yz;
				if (closed) {
					col = shutter(g, sh_col, old || !apt, dist);
					rough = 0.8;
				} else {
					col = glass_col(v, n, wseed);
					rough = 0.06;
					metal = 0.2;
					// la nuit, environ une fenetre sur trois est allumee
					if (fract(wseed * 17.3) < 0.36) lit = mix(vec3(1.0, 0.72, 0.38), vec3(0.85, 0.9, 1.0), step(0.8, fract(wseed * 5.1))) * 0.9;
					// rideaux
					if (wseed > 0.45 && abs(g.x) > hs.x * 0.45 && g.y > -hs.y * 0.6) {
						col = mix(vec3(0.85, 0.82, 0.74), vec3(0.75, 0.65, 0.55), wseed) * 0.75;
						rough = 0.9;
						metal = 0.0;
					}
					// menuiseries : cadre, montant central, petits bois
					float fw = 0.055;
					bool fr = abs(g.x) > hs.x - fw || abs(g.y) > hs.y - fw || abs(g.x) < 0.03;
					if (old && fract((g.y + hs.y) / (hs.y * 2.0 / 3.0)) < 0.03) fr = true;
					if (fr) {
						lit = vec3(0.0);
						col = old ? vec3(0.86, 0.85, 0.80) : vec3(0.95, 0.95, 0.94);
						rough = 0.5;
						metal = 0.0;
					}
				}
			} else if (r.x == 2.0) {
				col *= 0.7;
			} else if (r.x == 3.0) {
				col *= 0.42;
			} else if (r.x == 4.0) {
				col = frame_col * 0.95;
			} else {
				float ax = abs(q.x);
				// appui de fenetre en saillie, avec son ombre
				if (ax < hs.x + 0.1 && wp.y < -hs.y && wp.y > -hs.y - 0.07) {
					col = frame_col;
				} else if (ax < hs.x + 0.1 && wp.y <= -hs.y - 0.07 && wp.y > -hs.y - 0.14) {
					col *= 0.72;
				} else if (old && ax < hs.x + 0.14 && abs(wp.y) < hs.y + 0.14) {
					// encadrement en pierre
					col = frame_col * (0.9 + 0.1 * vnoise(vec2(along, y) * 8.0));
				} else if (!apt && !closed && ax > hs.x + 0.06 && ax < hs.x * 2.0 + 0.06 && abs(wp.y) < hs.y) {
					// volets ouverts rabattus contre le mur
					col = shutter(vec2(ax, wp.y), sh_col, old, dist);
					rough = 0.8;
				}
				// coulures sous l'appui
				if (ax < hs.x && wp.y < -hs.y - 0.14 && wp.y > -hs.y - 1.6) {
					float streak = vnoise(vec2(q.x * 9.0 + p.x, 0.0));
					col *= 1.0 - 0.12 * streak * (1.0 - (-wp.y - hs.y) / 1.6);
				}
			}
		}
		// bandeau (corniche legere) entre les etages des immeubles
		if (apt && fy < 0.12 && y > 1.0) {
			col = mix(col, frame_col, 0.6) * (fy < 0.03 ? 0.75 : 1.0);
		}
	}
	// soubassement plus sombre et un peu sali (rejaillissements de pluie)
	if (typ != 8 && typ != 11 && typ != 12 && typ != 13) {
		col *= mix(0.72, 1.0, smoothstep(0.0, 0.6, y));
		col *= mix(0.88, 1.0, smoothstep(0.0, 1.8, y + vnoise(p * 2.0) * 0.5));
	}
	// au loin, on adoucit les details pour eviter le scintillement
	col = mix(col, base * 0.95, smoothstep(140.0, 320.0, dist) * 0.6);
	ALBEDO = col;
	ROUGHNESS = rough;
	METALLIC = metal;
	EMISSION = lit * night * (1.0 - smoothstep(600.0, 1400.0, dist) * 0.5);
}

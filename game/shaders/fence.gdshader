shader_type spatial;
render_mode diffuse_burley, cull_disabled;

// grillage : mailles losanges + poteaux tous les 2,5 m + fil du haut
uniform vec3 wire_color : source_color = vec3(0.16, 0.30, 0.20);
uniform float post_spacing = 2.5;

void fragment() {
	vec2 uv = UV;
	float post = step(abs(fract(uv.x / post_spacing) - 0.5) * 2.0 * post_spacing, 0.05);
	vec2 d = vec2(uv.x + uv.y, uv.x - uv.y) / 0.06;
	vec2 g = abs(fract(d) - 0.5);
	float wire = step(0.42, max(g.x, g.y));
	float dist = length(VERTEX);
	// au loin les mailles deviennent un voile leger
	float far = smoothstep(15.0, 45.0, dist);
	float a = max(max(wire * (1.0 - far), post), far * 0.25);
	ALBEDO = wire_color;
	ROUGHNESS = 0.6;
	METALLIC = 0.3;
	ALPHA = a;
	ALPHA_SCISSOR_THRESHOLD = 0.2;
}

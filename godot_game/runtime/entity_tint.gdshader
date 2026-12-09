shader_type canvas_item;

uniform vec4 tint : source_color;
uniform float strength = 0.0;
varying vec4 vertex_tint;

void vertex() {
	vertex_tint = COLOR;
}

void fragment() {
	vec4 art = texture(TEXTURE, UV);
	// The original mixes RGB on visible pixels only, preserving the edge alpha.
	art.rgb = mix(art.rgb, tint.rgb, strength * step(9.0 / 255.0, art.a));
	COLOR = art * vertex_tint;
}

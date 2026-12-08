shader_type canvas_item;

// 运行时捕获底层已渲染画面（如 ProjectGallery），做轻量化毛玻璃高斯模糊
uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;

uniform float blur_radius : hint_range(0.0, 48.0) = 22.0;
uniform vec4 tint_color : source_color = vec4(0.109804, 0.105882, 0.101961, 1.0);
uniform float tint_alpha : hint_range(0.0, 1.0) = 1.0;
uniform float backdrop_opacity : hint_range(0.0, 1.0) = 1.0;

vec3 _sample_screen(vec2 uv) {
	return texture(screen_texture, clamp(uv, vec2(0.001), vec2(0.999))).rgb;
}

vec3 _sample_ring(vec2 base_uv, vec2 px, float radius, float angle_offset) {
	vec3 acc = vec3(0.0);
	for (int i = 0; i < 8; i++) {
		float angle = angle_offset + float(i) * 0.78539816339;
		vec2 dir = vec2(cos(angle), sin(angle));
		acc += _sample_screen(base_uv + dir * radius * px);
	}
	return acc * 0.125;
}

void fragment() {
	// 首帧完全遮罩时直接输出纯炭黑，避免无效纹理采样
	if (tint_alpha >= 0.999) {
		COLOR = vec4(tint_color.rgb, clamp(backdrop_opacity, 0.0, 1.0));
	} else {
		vec3 bg_rgb;
		if (blur_radius <= 0.05) {
			bg_rgb = _sample_screen(SCREEN_UV);
		} else {
			// 三环交错圆盘加权采样，兼顾丝滑散景与 iPad 120Hz 性能
			vec3 center_sample = _sample_screen(SCREEN_UV);
			vec3 ring_inner = _sample_ring(SCREEN_UV, SCREEN_PIXEL_SIZE, blur_radius * 0.38, 0.0);
			vec3 ring_mid = _sample_ring(
				SCREEN_UV, SCREEN_PIXEL_SIZE, blur_radius * 0.70, 0.3926990817
			);
			vec3 ring_outer = _sample_ring(SCREEN_UV, SCREEN_PIXEL_SIZE, blur_radius, 0.0);
			bg_rgb = (
				center_sample * 0.12
				+ ring_inner * 0.44
				+ ring_mid * 0.28
				+ ring_outer * 0.16
			);
		}
		vec3 final_rgb = mix(bg_rgb, tint_color.rgb, clamp(tint_alpha, 0.0, 1.0));
		COLOR = vec4(final_rgb, clamp(backdrop_opacity, 0.0, 1.0));
	}
}

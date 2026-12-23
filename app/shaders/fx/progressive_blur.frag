#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 u_size;
uniform float u_start;
uniform float u_end;
uniform float u_axis;
uniform float u_max_radius;
uniform sampler2D u_texture;

out vec4 frag_color;

float ign(vec2 p) {
  return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

void main() {
  vec2 fc = FlutterFragCoord().xy;
  vec2 inv_size = 1.0 / max(u_size, vec2(1.0));
  vec2 half_px = 0.5 * inv_size;
  vec2 uv = clamp(fc * inv_size, half_px, 1.0 - half_px);

  float coord = (u_axis < 0.5) ? fc.y : fc.x;
  float span = u_end - u_start;
  if (abs(span) < 0.5 || u_max_radius <= 0.12) {
    frag_color = texture(u_texture, uv);
    return;
  }

  float t = clamp((coord - u_start) / span, 0.0, 1.0);
  float radius = u_max_radius * pow(t, 2.2);

  if (radius < 0.15) {
    frag_color = texture(u_texture, uv);
    return;
  }

  float angle0 = ign(fc) * 6.2831853;
  vec2 dir = vec2(cos(angle0), sin(angle0));
  vec4 sum = texture(u_texture, uv);
  float total_w = 1.0;

  float ring2_mix = smoothstep(1.8, 2.6, radius);

  {
    const mat2 rot6 = mat2(0.5, 0.86602540, -0.86602540, 0.5);
    float r = radius * mix(0.55, 0.32, ring2_mix);
    float w = 0.815;
    vec2 d = dir;
    for (int i = 0; i < 6; i++) {
      vec2 o = d * r * inv_size;
      sum += texture(u_texture, clamp(uv + o, half_px, 1.0 - half_px)) * w;
      total_w += w;
      d = rot6 * d;
    }
  }

  if (radius > 1.8) {
    const mat2 phase2 = mat2(0.92387953, 0.38268343, -0.38268343, 0.92387953);
    const mat2 rot8 = mat2(0.70710678, 0.70710678, -0.70710678, 0.70710678);
    float r = radius * 0.64;
    float w = 0.441 * ring2_mix;
    vec2 d = phase2 * dir;
    for (int i = 0; i < 8; i++) {
      vec2 o = d * r * inv_size;
      sum += texture(u_texture, clamp(uv + o, half_px, 1.0 - half_px)) * w;
      total_w += w;
      d = rot8 * d;
    }
  }

  if (radius > 5.5) {
    const mat2 phase3 = mat2(0.95105652, 0.30901699, -0.30901699, 0.95105652);
    const mat2 rot10 = mat2(0.80901699, 0.58778525, -0.58778525, 0.80901699);
    float r = radius * 0.96;
    float w = 0.158 * smoothstep(5.5, 7.5, radius);
    vec2 d = phase3 * dir;
    for (int i = 0; i < 10; i++) {
      vec2 o = d * r * inv_size;
      sum += texture(u_texture, clamp(uv + o, half_px, 1.0 - half_px)) * w;
      total_w += w;
      d = rot10 * d;
    }
  }

  frag_color = sum / total_w;
}

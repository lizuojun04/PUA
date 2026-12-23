// Portions derived from Libraries.dev Distortion waves (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

#version 460 core

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform vec4 uFront;
uniform vec4 uShape;
uniform vec4 uMotion;
uniform vec4 uLens;
uniform vec4 uBlur;
uniform sampler2D uSharp;
uniform sampler2D uNear;
uniform sampler2D uFar;

out vec4 fragColor;

#define WAVE_RING uMotion.z
#define WAVE_HOLD uMotion.w
#include "distortion_wave_field.glsl"

const float nearBlur = 7.0;

float ease(float a, float b, float x) {
  float t = clamp((x - a) / max(b - a, 1e-3), 0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}

vec4 layerAt(vec2 x, float near, float far) {
  vec2 uv = clamp(x, vec2(0.5), uSize - 0.5) / uSize;
  vec4 c = texture(uSharp, uv);
  if (near > 0.0) {
    vec4 a = texture(uNear, uv) * near;
    c = a + c * (1.0 - a.a);
  }
  if (far > 0.0) {
    vec4 b = texture(uFar, uv) * far;
    c = b + c * (1.0 - b.a);
  }
  return c;
}

void main() {
  vec2 p = FlutterFragCoord().xy;
  vec2 n;
  vec2 q;
  vec2 raw;
  float g;
  float d = fieldAt(p, n, q, raw, g);
  float energy = uMotion.x;
  float gravity = uMotion.y;
  float side = uLens.w;

  float cover = 1.0;
  if (side > 0.0) {
    if (uBlur.w > 0.5) cover = smoothstep(-coverZone, coverZone, d);
    if (cover <= 0.0) {
      fragColor = vec4(0.0);
      return;
    }
  } else if (d > coverZone + 6.0) {
    fragColor = vec4(0.0);
    return;
  }

  float u = d / (uLens.y * (d > 0.0 ? 0.85 : 1.5));
  float lift = exp(-u * u);
  float r = max(length(raw), 1.0);

  float held = heldAt(p);
  vec2 swollen = n * energy * uLens.x * lift * held;
  vec2 inward = raw / r;
  vec2 s = p - swollen + inward * gravity * exp(-r / 900.0) * held;
  vec2 split = (swollen - inward * gravity * exp(-r / 240.0) * held) * uLens.z;

  float near = 0.0;
  float far = 0.0;
  if (energy > 0.0 && uBlur.x > 0.0) {
    vec2 sn;
    vec2 sq;
    vec2 sraw;
    float sg;
    float ds = fieldAt(s, sn, sq, sraw, sg);
    float su = ds / (ds > 0.0 ? uBlur.y : uBlur.z);
    float radius = energy * uBlur.x * exp(-su * su) * heldAt(s);
    near = ease(0.0, nearBlur, radius);
    far = ease(nearBlur, uBlur.x, radius);
  }

  if (dot(split, split) < 0.0625) {
    fragColor = layerAt(s, near, far) * cover;
    return;
  }

  vec4 c0 = layerAt(s - split, near, far);
  vec4 c1 = layerAt(s - split * 0.5, near, far);
  vec4 c2 = layerAt(s, near, far);
  vec4 c3 = layerAt(s + split * 0.5, near, far);
  vec4 c4 = layerAt(s + split, near, far);
  vec3 rgb = c0.rgb * vec3(0.571, 0.0, 0.0) + c1.rgb * vec3(0.343, 0.206, 0.0)
    + c2.rgb * vec3(0.086, 0.588, 0.086) + c3.rgb * vec3(0.0, 0.206, 0.343)
    + c4.rgb * vec3(0.0, 0.0, 0.571);
  float a = (c0.a + c1.a + c2.a + c3.a + c4.a) / 5.0;
  fragColor = vec4(rgb, a) * cover;
}

// Portions derived from Libraries.dev Distortion waves (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

#ifndef DISTORTION_WAVE_FIELD_GLSL_
#define DISTORTION_WAVE_FIELD_GLSL_

const float coverZone = 60.0;
const float wavePi = 3.14159265;

float heldAt(vec2 p) {
  float hold = WAVE_HOLD;
  if (hold <= 0.0) return 1.0;
  return smoothstep(hold * 0.9, hold * 1.8, length(p - uFront.xy));
}

float fieldAt(vec2 p, out vec2 n, out vec2 q, out vec2 raw, out float g) {
  raw = p - uFront.xy;
  float cs = cos(uShape.w);
  float sn = sin(uShape.w);
  q = vec2(cs * raw.x + sn * raw.y, -sn * raw.x + cs * raw.y);
  float spine = uFront.z;
  float radius = uFront.w;
  float squash = uShape.x;
  float time = uShape.y;
  float swell = uShape.z;

  float mx = q.x * squash;
  vec2 v = vec2(max(abs(mx) - spine, 0.0), q.y);
  float l = max(length(v), 1e-3);
  vec2 grad = vec2(v.x * sign(q.x) * squash, v.y) / l;
  g = max(length(grad), 1e-3);

  float bend;
  if (WAVE_RING > 0.5) {
    float a = atan(q.y, q.x);
    bend = 0.62 * sin(2.0 * a + time * 1.1) + 0.38 * sin(3.0 * a - time * 1.5 + 1.7);
  } else {
    float s = mx * 0.0058;
    bend = 0.62 * sin(s + time * 1.1) + 0.38 * sin(s * 2.1 - time * 1.5 + 1.7);
  }

  vec2 m = grad / g;
  n = vec2(cs * m.x - sn * m.y, sn * m.x + cs * m.y);
  return (l - radius) / g + swell * bend;
}

#endif

#version 460 core
// Liquid Glass lensing for a rounded rectangle: the rim bends what's behind it (more toward the edge)
// with a little chromatic dispersion; the flat middle passes through. Applied as a backdrop filter.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;      // set by the engine: the input texture's size
uniform vec4 uRect;      // the glass in window pixels: x, y, w, h
uniform float uRadius;   // corner radius, px
uniform float uBand;     // width of the bending rim, px
uniform float uDepth;    // how far the very edge bends light, px
uniform sampler2D uInput;

out vec4 fragColor;

float sdRoundRect(vec2 p, vec2 halfSize, float r) {
  vec2 q = abs(p) - halfSize + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
#ifdef IMPELLER_TARGET_OPENGLES
  frag.y = uSize.y - frag.y;
#endif
  // The input is normally just the glass's bounds; whole-window input is handled too.
  vec2 origin = all(lessThan(abs(uSize - uRect.zw), vec2(3.0))) ? vec2(0.0) : uRect.xy;
  vec2 halfSize = uRect.zw * 0.5;
  vec2 p = frag - origin - halfSize;
  float r = min(uRadius, min(halfSize.x, halfSize.y));
  float d = sdRoundRect(p, halfSize, r);  // < 0 inside
  float t = clamp(1.0 + d / uBand, 0.0, 1.0);
  vec2 e = vec2(1.0, 0.0);
  vec2 n = vec2(sdRoundRect(p + e.xy, halfSize, r) - sdRoundRect(p - e.xy, halfSize, r),
                sdRoundRect(p + e.yx, halfSize, r) - sdRoundRect(p - e.yx, halfSize, r));
  n = n / max(length(n), 1e-4);
  // A convex rim magnifies: toward the edge it shows content from further in, so what's behind
  // seems to curve over the rim. Samples stay inside the glass.
  float bend = uDepth * t * t;
  vec2 uvR = (frag - n * bend) / uSize;
  vec2 uvG = (frag - n * bend * 1.06) / uSize;
  vec2 uvB = (frag - n * bend * 1.12) / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uvR.y = 1.0 - uvR.y;
  uvG.y = 1.0 - uvG.y;
  uvB.y = 1.0 - uvB.y;
#endif
  vec4 c = texture(uInput, uvG);
  c.r = texture(uInput, uvR).r;
  c.b = texture(uInput, uvB).b;
  fragColor = c;
}

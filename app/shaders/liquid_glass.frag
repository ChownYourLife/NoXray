#version 460 core
// Liquid Glass surface material — a port of @moerat/liquid-glass's glass.frag.glsl (single body:
// regular / clear glass) to Flutter's runtime_effect shader filter. Works in local CSS pixels;
// the backdrop texture is sampled in window device pixels. Applies the reference material:
// continuous (squircle) corners, rim lensing with the circular lens profile, clear-glass red/blue
// dispersion, face tone (lift/gain/curve/saturation), directional rim light (shade, sheen, bevel
// shine) and tint.
#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;       // input texture size, device px
uniform vec4 uRect;       // the glass in window device px: x, y, w, h
uniform float uRadius;    // corner radius, CSS px
uniform float uDpr;       // device pixel ratio
uniform float uSmoothing; // 0 circular corners .. 1 continuous corners
uniform float uBezel;     // rim bend depth, CSS px
uniform float uPull;      // how far the edge pulls in, share of half the short side
uniform float uDispersion; // red/blue split of the rim bend, 0..1
uniform float uLift;      // face tone: lift
uniform float uGain;      // face tone: gain
uniform float uCurve;     // face tone: curve
uniform float uSaturation; // face tone: saturation
uniform float uShine;     // bevel specular rim strength
uniform float uSheen;     // inner sheen strength
uniform vec4 uTint;       // straight RGBA laid over the body
uniform float uOpacity;   // materialize / fade, 0..1
// Circular tools share a field while they merge. Local center, radius, merge.
uniform vec4 uTools[4];
uniform sampler2D uInput;

out vec4 fragColor;

const float HALF_PI = 1.5707963;
const float SQUIRCLE = 0.8125;
const float SQUIRCLE_PA = 0.932660263;
const float SQUIRCLE_INV_SPAN = 0.757316094;
const float SQUIRCLE_ROOT = 1.28847051;
const float SQUIRCLE_M1 = 1.38235843;
const float SQUIRCLE_K1 = -0.0616609565;
const float SQUIRCLE_K2 = 0.5811269;
const float SQUIRCLE_ARC_SLOPE = 0.7421;
const vec3 LUMA = vec3(0.2126, 0.7152, 0.0722);
const vec2 LIGHT_AXIS = vec2(0.0, -1.0);
const float BEVEL = 1.2;
const float SHADE_DEPTH = 18.0;
const float SHEEN_DEPTH = 6.0;
const float SHADE = 0.019;

// A continuous corner's transition at polar angle psi: rho/r and its slope.
vec2 transition(float s, float psi) {
  bool squircle = abs(s - SQUIRCLE) < 1e-6;
  float pa = squircle ? SQUIRCLE_PA : HALF_PI - 0.7853982 * s;
  vec2 result = vec2(1.0, 0.0);
  if (s >= 1e-3 && psi > pa) {
    float invSpan, root, m1, k1, k2;
    if (squircle) {
      invSpan = SQUIRCLE_INV_SPAN;
      root = SQUIRCLE_ROOT;
      m1 = SQUIRCLE_M1;
      k1 = SQUIRCLE_K1;
      k2 = SQUIRCLE_K2;
    } else {
      float span = HALF_PI + atan(s) - pa;
      invSpan = 1.0 / span;
      root = sqrt(1.0 + s * s);
      m1 = s * root * span;
      float s2 = s * s;
      k1 = s2 * (-0.76417 + s * (0.00658 + s * (1.63745 - 0.77474 * s)));
      k2 = s2 * (0.29963 + s * (-0.15395 + s * (0.60184 + 0.57503 * s)));
    }
    float u = clamp((psi - pa) * invSpan, 0.0, 1.0);
    float u2 = u * u;
    float v = 1.0 - u;
    float rootMinus1 = root - 1.0;
    float hermite = 1.0 + u2 * ((3.0 - 2.0 * u) * rootMinus1 + (u - 1.0) * m1);
    float dHermite = u * (6.0 * v * rootMinus1 + (3.0 * u - 2.0) * m1);
    float bump = u2 * v * v;
    float dBump = 2.0 * u * v * v - 2.0 * u2 * v;
    float value = hermite + k1 * bump + k2 * bump * u;
    float slope = dHermite + k1 * dBump + k2 * (dBump * u + bump);
    result = vec2(value, slope * invSpan);
  }
  return result;
}

float lensProfile(float within, float band) {
  float t = clamp(within / max(band, 1e-4), 0.0, 1.0);
  return 1.0 - sqrt(t * (2.0 - t));
}

vec3 face(vec3 seen) {
  if (uLift == 0.0) return seen;
  float l = dot(seen, LUMA);
  float tl = uLift + l * (uGain - uCurve * l);
  float chroma = max(max(seen.r, seen.g), seen.b) - min(min(seen.r, seen.g), seen.b);
  float saturation = uSaturation * (1.0 - 0.38 * smoothstep(0.12, 0.72, chroma));
  return clamp(vec3(tl) + (seen - vec3(l)) * saturation, 0.0, 1.0);
}

vec3 tinted(vec3 seen, vec4 tint) {
  float l = dot(seen, LUMA);
  return mix(seen, clamp(tint.rgb * (0.75 + 0.5 * l), 0.0, 1.0), tint.a);
}

vec3 sampleBackdrop(vec2 devicePos) {
  vec2 uv = devicePos / uSize;
#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif
  return texture(uInput, uv).rgb;
}

float coverage(float d, float pixel) {
  return 1.0 - smoothstep(-0.8 * pixel, 0.8 * pixel, d);
}

float coverageFast(float d, float e, float invBand) {
  float t = clamp((d + e) * invBand, 0.0, 1.0);
  return 1.0 - t * t * (3.0 - 2.0 * t);
}

float rimCoverage(float d, float width, float pixel) {
  float stroke = 0.0;
  float e = 0.8 * pixel;
  if (d > -e && d < width + e) {
    float invBand = 0.625 / pixel;
    float inner = coverageFast(d - width * 0.173, e, invBand);
    float middle = coverageFast(d - width * 0.5, e, invBand);
    float outer = coverageFast(d - width * 0.827, e, invBand);
    stroke = max((7.0 * (inner + outer) + 16.0 * middle) * (1.0 / 30.0) - coverageFast(d, e, invBand), 0.0);
  }
  return stroke;
}

vec3 finish(vec3 seen, vec2 n, float d, float pixel) {
  if (d > -SHADE_DEPTH) {
    float within = max(-d, 0.0);
    float facing = dot(n, LIGHT_AXIS);
    float alignment = abs(facing);
    float flank = 1.0 - alignment;
    float bump = within < 7.0 ? smoothstep(0.0, 7.0, within) : (1.0 - smoothstep(7.0, SHADE_DEPTH, within));
    float flankBand = within < 5.0 ? 1.0 : (within >= 17.0 ? 0.0 : 1.0 - smoothstep(5.0, 17.0, within));
    seen *= 1.0 - (SHADE * max(facing, 0.0) * bump + SHADE * flank * flankBand);
    float rawBevel = rimCoverage(-d, 0.85 * BEVEL, pixel);
    if (within < SHEEN_DEPTH || rawBevel > 0.0) {
      float shine = alignment * alignment * alignment;
      if (within < SHEEN_DEPTH) {
        float sheen = uSheen * shine * (1.0 - within * (1.0 / SHEEN_DEPTH));
        seen += (1.0 - seen) * sheen;
      }
      if (rawBevel > 0.0) {
        float bevel = rawBevel / max(coverage(d, pixel), 1e-4);
        seen = min(seen + uShine * shine * bevel, vec3(1.0));
      }
    }
  }
  return seen;
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
#ifdef IMPELLER_TARGET_OPENGLES
  frag.y = uSize.y - frag.y;
#endif
  float pixel = 1.0 / uDpr;
  // The input is normally just the glass's bounds; whole-window input is handled too.
  vec2 origin = all(lessThan(abs(uSize - uRect.zw), vec2(3.0 * uDpr))) ? vec2(0.0) : uRect.xy;
  vec2 halfSize = uRect.zw * 0.5 / uDpr;
  vec2 local = (frag - origin) / uDpr - halfSize;

  // Continuous corner shape (uniform corner radii), as in corners.glsl.
  float r = min(uRadius, min(halfSize.x, halfSize.y));
  bool left = local.x < 0.0;
  bool top = local.y < 0.0;
  float most = SQUIRCLE * clamp(uSmoothing, 0.0, 1.0);
  float invR = r > 1e-3 ? 1.0 / r : 0.0;
  float sTop = invR > 0.0 ? clamp(halfSize.x * invR - 1.0, 0.0, most) : 0.0;
  float sSide = invR > 0.0 ? clamp(halfSize.y * invR - 1.0, 0.0, most) : 0.0;
  vec2 side = vec2(left ? -1.0 : 1.0, top ? -1.0 : 1.0);
  vec2 q = local * side - (halfSize - r);
  float edge = max(q.x, q.y) - r;
  float span2 = dot(q, q);

  bool inCurve = r > 1e-3 && span2 > 1e-8 && q.y >= -sSide * q.x && q.x >= -sTop * q.y;
  bool circular = sTop < 1e-3 && sSide < 1e-3;
  bool onArc = q.x > 0.0 && q.y > 0.0 && q.x >= q.y * SQUIRCLE_ARC_SLOPE && q.y >= q.x * SQUIRCLE_ARC_SLOPE;

  vec2 normal = vec2(0.0, -1.0);
  float d = edge;
  if (inCurve) {
    float invSpan = inversesqrt(span2);
    float span = span2 * invSpan;
    vec2 u = q * invSpan;
    if (circular || onArc) {
      normal = u * side;
      d = max(span - r, edge);
    } else {
      float phi = atan(q.y, q.x);
      bool useTop = phi > 0.7853982;
      vec2 shape = transition(useTop ? sTop : sSide, useTop ? phi : HALF_PI - phi);
      vec2 curve = vec2(r * shape.x, (useTop ? shape.y : -shape.y) / shape.x);
      float invStretch = inversesqrt(1.0 + curve.y * curve.y);
      normal = (u - curve.y * vec2(-u.y, u.x)) * invStretch * side;
      d = max((span - curve.x) * invStretch, edge);
    }
  } else if (max(q.x, q.y) > 0.0) {
    normal = (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0)) * side;
  } else {
    float diff = abs(q.x - q.y);
    float scale = max(uBezel * 0.35, 1.0);
    if (diff > 18.0 * scale) {
      normal = (q.x > q.y ? vec2(1.0, 0.0) : vec2(0.0, 1.0)) * side;
    } else {
      float e = exp(-diff / scale);
      float invLen = inversesqrt(1.0 + e * e);
      normal = (q.x > q.y ? vec2(1.0, e) : vec2(e, 1.0)) * (invLen * side);
    }
  }

  float halfMin = min(halfSize.x, halfSize.y);
  if (uTools[0].z > 0.0) {
    d = 1e6;
    for (int i = 0; i < 4; i++) {
      vec4 tool = uTools[i];
      if (tool.z > 0.0) {
        vec2 delta = local - tool.xy;
        float span = length(delta);
        float next = span - tool.z;
        float k = tool.w;
        float share = k > 0.001 ? clamp(0.5 + 0.5 * (next - d) / k, 0.0, 1.0) :
                                  (d <= next ? 1.0 : 0.0);
        d = mix(next, d, share) - k * share * (1.0 - share);
        normal = mix(delta / max(span, 0.001), normal, share);
        halfMin = mix(tool.z, halfMin, share);
      }
    }
    normal /= max(length(normal), 0.001);
  }
  float within = max(-d, 0.0);
  float radius = max(halfMin, 1.0);
  float band = clamp(uBezel, 1.0, radius);
  float pull = within < band ? radius * uPull * lensProfile(within, band) : 0.0;
  float rim = pull > 0.0 ? pull / max(radius * uPull, 1e-3) : 0.0;

  // The backdrop point is local (from top-left) -> device position in the filter's input.
  vec2 shift = -normal * pull;
  vec2 green = local + shift;
  vec2 red = local + shift * (1.0 - uDispersion * rim);
  vec2 blue = local + shift * (1.0 + uDispersion * rim);

  vec3 seen = sampleBackdrop(frag + (green - local) * uDpr);
  if (uDispersion * rim > 1e-3) {
    seen.r = sampleBackdrop(frag + (red - local) * uDpr).r;
    seen.b = sampleBackdrop(frag + (blue - local) * uDpr).b;
  }

  seen = face(seen);
  if (uTint.a > 0.0) seen = tinted(seen, uTint);
  seen = finish(seen, normal, d, pixel);

  fragColor = vec4(seen * uOpacity, uOpacity);
}

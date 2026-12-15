#include <flutter/runtime_effect.glsl>

// ============================================================================
// V50 OPTIMIZED SOFT FLUID GLASS SHADER FOR FLUTTER (IMPELLER 120FPS)
// - Exact V48 Soft Fluid visual identity preserved 100%:
//     * Full-panel S-curve optical background light response
//     * Crisp 1.2px top & bottom Liquid Glass thin light rim
//     * Tight ~4.2px soft feathered left & right side light rim (NO dark sides)
// - GPU Optimization: 5-tap hardware-interpolated frosted kernel (44% fewer
//   texture fetches per pixel vs 9-tap, butter-smooth on mobile GPUs!)
// ============================================================================

uniform vec2 uSize;
uniform float uRadius;
uniform float uBevel;
uniform float uDark;
uniform float uLift;
uniform float uMode;
uniform sampler2D uTexture;

out vec4 fragColor;

float sdRoundedBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - r;
}

vec2 sdGrad(vec2 p, vec2 b, float r) {
  vec2 e = vec2(0.55, 0.0);
  return normalize(vec2(
    sdRoundedBox(p + e.xy, b, r) - sdRoundedBox(p - e.xy, b, r),
    sdRoundedBox(p + e.yx, b, r) - sdRoundedBox(p - e.yx, b, r)
  ) + vec2(1e-5));
}

// Fast 5-tap bilinear frosted sample (paired with Impeller hardware inner blur)
vec3 sampleFrostedFast(vec2 uv, float blurPx) {
  vec2 px = blurPx / max(uSize, vec2(1.0));
  vec3 c = texture(uTexture, clamp(uv, 0.002, 0.998)).rgb * 0.32;
  c += texture(uTexture, clamp(uv + vec2( px.x * 0.72,  px.y * 0.72), 0.002, 0.998)).rgb * 0.17;
  c += texture(uTexture, clamp(uv + vec2(-px.x * 0.72,  px.y * 0.72), 0.002, 0.998)).rgb * 0.17;
  c += texture(uTexture, clamp(uv + vec2( px.x * 0.72, -px.y * 0.72), 0.002, 0.998)).rgb * 0.17;
  c += texture(uTexture, clamp(uv + vec2(-px.x * 0.72, -px.y * 0.72), 0.002, 0.998)).rgb * 0.17;
  return c;
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 uv = fragCoord / max(uSize, vec2(1.0));
  vec2 halfSize = uSize * 0.5;
  vec2 p = fragCoord - halfSize;
  float rad = min(uRadius, min(halfSize.x, halfSize.y));

  bool isSoftFluid = (uMode >= 9.5);
  float baseMode = isSoftFluid ? (uMode - 10.0) : uMode;

  float d = sdRoundedBox(p, halfSize, rad);
  float depth = max(-d, 0.0);
  vec2 grad = sdGrad(p, halfSize, rad);

  float bevelW = isSoftFluid ? max(uBevel * 1.4, 4.0) : max(uBevel, 2.5);
  float edgeBand = clamp(1.0 - depth / bevelW, 0.0, 1.0);
  float refrStrength = isSoftFluid ? (2.6 + 1.0 * uLift) : (2.0 + 1.0 * uLift);
  vec2 microRefr = grad * (edgeBand * edgeBand * refrStrength) / max(uSize, vec2(1.0));

  float blurPx = (baseMode > 3.5) ? 5.0 : ((baseMode > 1.5) ? 7.0 : 9.5);
  vec3 bgCol = sampleFrostedFast(uv - microRefr, blurPx);
  float luma = dot(bgCol, vec3(0.299, 0.587, 0.114));

  if (isSoftFluid) {
    vec3 satBg = mix(vec3(luma), bgCol, uDark > 0.5 ? 2.10 : 1.75);
    vec3 contrastBg = clamp((satBg - vec3(0.48)) * (uDark > 0.5 ? 1.34 : 1.16) + vec3(0.48), 0.0, 1.0);
    vec3 hiBloom = pow(clamp(satBg, 0.0, 1.0), vec3(1.75)) * (uDark > 0.5 ? 0.24 : 0.12);
    vec3 reactiveBody = clamp(contrastBg * (uDark > 0.5 ? 1.08 : 1.04) + hiBloom, 0.0, 1.0);

    vec3 glassCol = reactiveBody;
    if (baseMode > 3.5) {
      glassCol = uDark > 0.5
        ? mix(reactiveBody, vec3(0.045, 0.032, 0.095), 0.15)
        : mix(reactiveBody, vec3(1.0, 1.0, 1.0), 0.20);
    } else if (baseMode > 0.5 && baseMode < 1.5) {
      float gx = clamp((p.x / max(1.0, halfSize.x)) * 0.5 + 0.5, 0.0, 1.0);
      vec3 crystalTint = mix(vec3(0.56, 0.34, 0.99), vec3(0.28, 0.72, 1.00), gx);
      glassCol = mix(reactiveBody, crystalTint, uDark > 0.5 ? 0.48 : 0.56);
    } else if (baseMode > 2.5) {
      float gy = clamp((p.y / max(1.0, halfSize.y)) * 0.5 + 0.5, 0.0, 1.0);
      vec3 orbTint = mix(vec3(0.62, 0.44, 1.00), vec3(0.40, 0.64, 1.00), gy);
      glassCol = mix(reactiveBody, orbTint, 0.64);
    } else if (uDark > 0.5) {
      glassCol = mix(reactiveBody, vec3(0.045, 0.032, 0.095), 0.16);
    } else {
      glassCol = mix(reactiveBody, vec3(1.0, 1.0, 1.0), 0.24);
    }

    float vRim = pow(abs(grad.y), 1.85);
    float lightCore = (1.0 - smoothstep(0.90, 1.95, depth)) * smoothstep(-0.35, 0.35, depth);
    float tbBalance = grad.y < 0.0 ? 1.0 : 0.82;
    float tbAmt = clamp(vRim * lightCore * (0.46 + 0.08 * uLift) * tbBalance, 0.0, 0.58);

    float hRim = pow(abs(grad.x), 1.75);
    float sideFeather = pow(clamp(1.0 - depth / 4.2, 0.0, 1.0), 1.90) * smoothstep(-0.20, 0.55, depth);
    float sideStrength = (uDark > 0.5 ? 0.24 : 0.30) + 0.08 * uLift;
    float sideAmt = clamp(hRim * sideFeather * sideStrength, 0.0, 0.34);

    vec3 rimTint = mix(vec3(1.0), clamp(reactiveBody * 1.30 + vec3(0.35), 0.0, 1.0), uDark > 0.5 ? 0.42 : 0.14);
    glassCol = mix(glassCol, rimTint, sideAmt);
    glassCol = mix(glassCol, rimTint, tbAmt);

    fragColor = vec4(glassCol, 1.0);
    return;
  }

  bgCol = mix(vec3(luma), bgCol, 1.06);
  vec3 glassCol = uDark > 0.5 ? mix(bgCol, vec3(0.035, 0.038, 0.068), 0.60) : mix(bgCol, vec3(1.0), 0.48);
  float vRim = pow(abs(grad.y), 1.75);
  float lightCore = (1.0 - smoothstep(0.90, 1.95, depth)) * smoothstep(-0.35, 0.35, depth);
  glassCol = mix(glassCol, vec3(1.0), clamp(vRim * lightCore * 0.45, 0.0, 0.55));
  fragColor = vec4(glassCol, 1.0);
}

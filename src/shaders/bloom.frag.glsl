// ============================================================================
// Pelican & Spokes — Multi-Stage Linear HDR Bloom Fragment Pass (bloom.frag.glsl)
// Concatenated after common.glsl + lib.glsl by WebGLFilmRenderer.
//
// Stages (uBloomStage):
//   0 : Bright-pass prefilter with soft-knee threshold + Karis luminance average
//   1 : 13-tap Jimenez (Call of Duty) energy-preserving downsample
//   2 : 9-tap tent filter upsample scaled by uBloomRadius (additively blended)
// ============================================================================

uniform sampler2D uInputTex;
uniform vec2  uTexelSize;       // 1.0 / source mip texture dimensions
uniform vec2  uDstTexelSize;    // 1.0 / current render target dimensions
uniform int   uBloomStage;      // 0 = prefilter+downsample, 1 = downsample, 2 = tent upsample
uniform float uBloomThreshold;  // HDR luminance knee threshold (e.g. 0.90)
uniform float uBloomKnee;       // Soft-knee width (e.g. 0.45)
uniform float uBloomRadius;     // Tent filter spread multiplier (e.g. 1.05)
uniform float uBloomScatter;    // Per-mip upsample scatter weight (e.g. 0.85)

layout(location = 0) out vec4 fragColor;

vec3 sanitizeBloomHdr(vec3 c) {
  if (any(isnan(c)) || any(isinf(c))) {
    return vec3(0.0);
  }
  return clamp(c, 0.0, 32.0);
}

vec3 applySoftKneeThreshold(vec3 c, float threshold, float knee) {
  float br = max(c.r, max(c.g, c.b));
  float k = max(knee, 1e-4);
  float rq = clamp(br - threshold + k, 0.0, 2.0 * k);
  rq = (rq * rq) / (4.0 * k);
  float weight = max(rq, br - threshold) / max(br, 1e-5);
  return c * max(weight, 0.0);
}

float karisLumaWeight(vec3 c) {
  return 1.0 / (1.0 + max(luminance(c), 0.0));
}

vec3 sampleDownsample13Tap(vec2 uv, bool usePrefilter) {
  vec2 ts = uTexelSize;

  vec3 a = sanitizeBloomHdr(texture(uInputTex, uv + vec2(-2.0,  2.0) * ts).rgb);
  vec3 b = sanitizeBloomHdr(texture(uInputTex, uv + vec2( 0.0,  2.0) * ts).rgb);
  vec3 c = sanitizeBloomHdr(texture(uInputTex, uv + vec2( 2.0,  2.0) * ts).rgb);

  vec3 d = sanitizeBloomHdr(texture(uInputTex, uv + vec2(-1.0,  1.0) * ts).rgb);
  vec3 e = sanitizeBloomHdr(texture(uInputTex, uv + vec2( 1.0,  1.0) * ts).rgb);

  vec3 f = sanitizeBloomHdr(texture(uInputTex, uv + vec2(-2.0,  0.0) * ts).rgb);
  vec3 g = sanitizeBloomHdr(texture(uInputTex, uv).rgb);
  vec3 h = sanitizeBloomHdr(texture(uInputTex, uv + vec2( 2.0,  0.0) * ts).rgb);

  vec3 i = sanitizeBloomHdr(texture(uInputTex, uv + vec2(-1.0, -1.0) * ts).rgb);
  vec3 j = sanitizeBloomHdr(texture(uInputTex, uv + vec2( 1.0, -1.0) * ts).rgb);

  vec3 k = sanitizeBloomHdr(texture(uInputTex, uv + vec2(-2.0, -2.0) * ts).rgb);
  vec3 l = sanitizeBloomHdr(texture(uInputTex, uv + vec2( 0.0, -2.0) * ts).rgb);
  vec3 m = sanitizeBloomHdr(texture(uInputTex, uv + vec2( 2.0, -2.0) * ts).rgb);

  if (usePrefilter) {
    float thresh = max(uBloomThreshold, 0.0);
    float knee = max(uBloomKnee, 1e-4);

    a = applySoftKneeThreshold(a, thresh, knee);
    b = applySoftKneeThreshold(b, thresh, knee);
    c = applySoftKneeThreshold(c, thresh, knee);
    d = applySoftKneeThreshold(d, thresh, knee);
    e = applySoftKneeThreshold(e, thresh, knee);
    f = applySoftKneeThreshold(f, thresh, knee);
    g = applySoftKneeThreshold(g, thresh, knee);
    h = applySoftKneeThreshold(h, thresh, knee);
    i = applySoftKneeThreshold(i, thresh, knee);
    j = applySoftKneeThreshold(j, thresh, knee);
    k = applySoftKneeThreshold(k, thresh, knee);
    l = applySoftKneeThreshold(l, thresh, knee);
    m = applySoftKneeThreshold(m, thresh, knee);

    vec3 g0 = (d + e + i + j) * 0.25;
    vec3 g1 = (a + b + f + g) * 0.25;
    vec3 g2 = (b + c + g + h) * 0.25;
    vec3 g3 = (f + g + k + l) * 0.25;
    vec3 g4 = (g + h + l + m) * 0.25;

    float w0 = 0.5   * karisLumaWeight(g0);
    float w1 = 0.125 * karisLumaWeight(g1);
    float w2 = 0.125 * karisLumaWeight(g2);
    float w3 = 0.125 * karisLumaWeight(g3);
    float w4 = 0.125 * karisLumaWeight(g4);
    float wSum = max(w0 + w1 + w2 + w3 + w4, 1e-5);

    return (g0 * w0 + g1 * w1 + g2 * w2 + g3 * w3 + g4 * w4) / wSum;
  }

  vec3 accum = (d + e + i + j) * 0.125;
  accum += (a + c + k + m) * 0.03125;
  accum += (b + f + h + l) * 0.0625;
  accum += g * 0.125;
  return accum;
}

vec3 sampleUpsampleTent9(vec2 uv) {
  vec2 d = uTexelSize * max(uBloomRadius, 0.1);
  vec3 s = vec3(0.0);
  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2(-d.x,  d.y)).rgb) * 1.0;
  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2( 0.0,  d.y)).rgb) * 2.0;
  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2( d.x,  d.y)).rgb) * 1.0;

  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2(-d.x,  0.0)).rgb) * 2.0;
  s += sanitizeBloomHdr(texture(uInputTex, uv).rgb)                     * 4.0;
  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2( d.x,  0.0)).rgb) * 2.0;

  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2(-d.x, -d.y)).rgb) * 1.0;
  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2( 0.0, -d.y)).rgb) * 2.0;
  s += sanitizeBloomHdr(texture(uInputTex, uv + vec2( d.x, -d.y)).rgb) * 1.0;

  return (s / 16.0) * clamp(uBloomScatter, 0.0, 2.0);
}

void main() {
  vec2 uv = clamp(gl_FragCoord.xy * uDstTexelSize, 0.0, 1.0);
  vec3 col;
  if (uBloomStage == 0) {
    col = sampleDownsample13Tap(uv, true);
  } else if (uBloomStage == 1) {
    col = sampleDownsample13Tap(uv, false);
  } else {
    col = sampleUpsampleTent9(uv);
  }
  fragColor = vec4(max(col, 0.0), 1.0);
}

// ============================================================================
// Pelican & Spokes — Final Linear-HDR-to-Display Post Pass (post.frag.glsl)
// Concatenated after common.glsl + lib.glsl by WebGLFilmRenderer.
//
// Final pipeline (uDebugMode == 0):
//   scene + bloom * uBloomIntensity -> exposure -> vignette -> filmGrain
//   -> tonemapAgX / tonemapAgXPunchy -> linearToSrgb (ONCE) -> ditherTPDF
// ============================================================================

uniform sampler2D uSceneTex;
uniform sampler2D uBloomTex;
uniform float uBloomIntensity;
uniform float uExposure;

layout(location = 0) out vec4 fragColor;

vec3 sanitizePostHdr(vec3 c) {
  if (any(isnan(c)) || any(isinf(c))) {
    return vec3(0.0);
  }
  return max(c, 0.0);
}

vec3 tonemapAgXBlend(vec3 c, float punchyMix) {
  const mat3 inset = mat3(0.842479062253094, 0.0423282422610123, 0.0423756549057051,
                          0.0784335999999992, 0.878468636469772, 0.0784336,
                          0.0792237451477643, 0.0791661274605434, 0.879142973793104);
  const mat3 outset = mat3(1.19687900512017, -0.0528968517574562, -0.0529716355144438,
                           -0.0980208811401368, 1.15190312990417, -0.0980434501171241,
                           -0.0990297440797205, -0.0989611768448433, 1.15107367264116);
  const float minEv = -12.47393, maxEv = 4.026069;
  c = inset * max(c, 0.0);
  c = clamp((log2(max(c, 1e-10)) - minEv) / (maxEv - minEv), 0.0, 1.0);
  vec3 x2 = c * c, x4 = x2 * x2;
  c = 15.5 * x4 * x2 - 40.14 * x4 * c + 31.96 * x4 - 6.868 * x2 * c + 0.4298 * x2 + 0.1191 * c - 0.00232;
  if (punchyMix > 0.01) {
    vec3 pc = pow(max(c, 0.0), vec3(mix(1.0, 1.35, punchyMix)));
    float luma = dot(pc, vec3(0.2126, 0.7152, 0.0722));
    c = luma + mix(1.0, 1.4, punchyMix) * (pc - luma);
  }
  c = outset * c;
  return pow(max(c, 0.0), vec3(2.2));
}

void main() {
  vec2 uv = clamp(gl_FragCoord.xy / max(uResolution, vec2(1.0)), 0.0, 1.0);
  vec3 scene = sanitizePostHdr(texture(uSceneTex, uv).rgb);

  if (uDebugMode > 0) {
    // 1: Normals, 2: Depth, 3: Lighting split, 4: SDF contours / Step heatmap
    if (uDebugMode == 1) {
      vec3 srgbNorm = linearToSrgb(clamp(scene, 0.0, 1.0));
      fragColor = vec4(clamp(srgbNorm, 0.0, 1.0), 1.0);
    } else if (uDebugMode == 3) {
      vec3 srgbLight = linearToSrgb(clamp(tonemapNeutral(scene), 0.0, 1.0));
      fragColor = vec4(clamp(srgbLight, 0.0, 1.0), 1.0);
    } else {
      // Depth (2) and SDF/Steps (4) emit direct perceptual heat/contour colors
      fragColor = vec4(clamp(scene, 0.0, 1.0), 1.0);
    }
    return;
  }

  vec3 bloom = sanitizePostHdr(texture(uBloomTex, uv).rgb);
  vec3 hdr = scene + bloom * max(uBloomIntensity, 0.0);
  hdr *= max(uExposure, 0.01);

  // Subtle pinhole cos^4 framing vignette in linear HDR
  vec2 p = pixelToView(gl_FragCoord.xy);
  float vig = mix(1.0, vignette(p, 2.6), 0.36);
  hdr *= vig;

  // Subtle signal-dependent film grain in linear HDR before tonemapping
  float grainNoise = hash13(vec3(floor(gl_FragCoord.xy), float(uFrame % 1024))) * 2.0 - 1.0;
  hdr = filmGrain(hdr, 0.011, grainNoise);
  hdr = max(hdr, 0.0);

  // AgX default, smoothly blending toward AgX Punchy during sunset (Autumn) & Dreamtime
  float punchyMix = clamp(uWeights[2] * 0.85 + uWeights[5] * 0.90 + uWeights[0] * 0.25, 0.0, 1.0);
  vec3 mapped = tonemapAgXBlend(hdr, punchyMix);

  // Encode linear -> sRGB ONCE, then apply 8-bit TPDF dither
  vec3 srgb = linearToSrgb(clamp(mapped, 0.0, 1.0));
  vec3 dithered = clamp(srgb + ditherTPDF(gl_FragCoord.xy, uFrame), 0.0, 1.0);
  fragColor = vec4(dithered, 1.0);
}

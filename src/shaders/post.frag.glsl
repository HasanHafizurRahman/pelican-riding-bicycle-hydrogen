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
  vec3 mapped = (punchyMix > 0.01)
    ? mix(tonemapAgX(hdr), tonemapAgXPunchy(hdr), punchyMix)
    : tonemapAgX(hdr);

  // Encode linear -> sRGB ONCE, then apply 8-bit TPDF dither
  vec3 srgb = linearToSrgb(clamp(mapped, 0.0, 1.0));
  vec3 dithered = clamp(srgb + ditherTPDF(gl_FragCoord.xy, uFrame), 0.0, 1.0);
  fragColor = vec4(dithered, 1.0);
}

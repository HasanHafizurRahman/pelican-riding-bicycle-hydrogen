// ============================================================================
// Pelican & Spokes — Pass 2C: Hero Composite, Silky Water Reflection,
// Volumetric Headlamp Beam, Winter Breath Vapor, Bell Pulse, Weather VFX &
// Spring-Swayed Foreground Parallax Grass
// Reads World from uSceneTex and Hero from uHeroTex.
// ============================================================================

uniform sampler2D uSceneTex;
uniform sampler2D uHeroTex;
layout(location = 0) out vec4 fragColor;

const float HERO_CAM_Z_VIEW   = 2.85;
const vec2  HERO_CAM_ORIGIN_P = vec2(0.10, 0.05);
const float HERO_VIEW_PX      = 2.0 / 720.0;

vec3 safeNormalize(vec3 v) { return v * inversesqrt(max(dot(v, v), 1e-10)); }
vec2 safeNormalize2(vec2 v) { return v * inversesqrt(max(dot(v, v), 1e-10)); }

float sdBez2Fast(vec2 p, vec2 a, vec2 b, vec2 c) {
    vec2 m = 0.25 * a + 0.5 * b + 0.25 * c;
    return min(sdSegment(p, a, m), sdSegment(p, m, c));
}

float windSpringHarmonic(float phase, float n) {
    float ratio = n / 3.35;
    float realPart = 1.0 - ratio * ratio;
    float loss = 2.0 * 0.24 * ratio;
    return (realPart * cos(n * phase) + loss * sin(n * phase))
         / (realPart * realPart + loss * loss);
}

float evalWindBend(float seconds, float period, float intensity, float cellId) {
    float strength = clamp(intensity, 0.0, 1.6);
    if (strength <= 0.001 || period <= 0.0) return 0.0;
    float lag = 0.035 * (hash11(cellId + 3.0) - 0.5);
    float phase = TAU * (mod(seconds - lag * period, period) / period);
    float bend = (35.0 - 56.0 * windSpringHarmonic(phase, 1.0) + 28.0 * windSpringHarmonic(phase, 2.0)
                - 8.0 * windSpringHarmonic(phase, 3.0) + windSpringHarmonic(phase, 4.0)) / 128.0;
    float flutter = smoothstep(0.18, 0.76, strength) * 0.14 * sin(6.0 * phase + hash11(cellId + 9.0) * TAU);
    return strength * bend + flutter;
}

vec3 evalHeadlampAndVFX(vec3 ro, vec3 rd, float solidT, vec2 pView, float hScale) {
    vec3 addGlow = vec3(0.0);

    float lampAlpha = uHeadlampData.z * uHeadlampData.w;
    if (lampAlpha > 0.02) {
        vec3 lampPos = vec3(uHeadlampData.xy, 0.0);
        vec3 beamDir = safeNormalize(vec3(uHeadlampDir.xy, 0.0));
        float range = max(uHeadlampDir.z, 2.0);
        float coneSin = max(uHeadlampDir.w, 0.18);
        float cosLim = sqrt(max(1.0 - coneSin * coneSin, 0.0));

        vec3 beamCenter = lampPos + beamDir * (range * 0.5);
        vec3 beamHalf = vec3(range * 0.55, range * coneSin + 0.12, range * coneSin + 0.14);
        vec2 bt = iBox(ro - beamCenter, rd, beamHalf);
        if (bt.y > 0.0) {
            float tA = max(bt.x, 0.05);
            float tB = min(bt.y, solidT);
            if (tB > tA) {
                float mediumDensity = 0.22 + 0.55 * uFogAlpha + 0.72 * uRainIntensity + 0.35 * uSnowIntensity;
                float phase = phaseHG(dot(rd, -beamDir), 0.58) * 4.0 * PI;
                if (uQuality <= 1) {
                    vec3 q = ro + rd * (0.5 * (tA + tB));
                    vec3 dv = q - lampPos;
                    float distL = max(length(dv), 0.02);
                    float inCone = smoothstep(cosLim - 0.06, cosLim + 0.04, dot(dv / distL, beamDir));
                    float endFade = 1.0 - smoothstep(range * 0.55, range * 0.94, distL);
                    float falloff = exp(-distL * 0.78) * smoothstep(0.02, 0.10, distL) * endFade;
                    float path = min(tB - tA, 0.85);
                    addGlow += vec3(1.15, 0.84, 0.42) * lampAlpha * (0.65 + 0.35 * phase) * inCone * falloff * mediumDensity * path * 0.55;
                } else {
                    int steps = (uQuality == 2) ? 5 : 14;
                    float dt = (tB - tA) / float(steps);
                    float jitter = (interleavedGradientNoise(floor(gl_FragCoord.xy), uFrame) - 0.5) * 0.3 * dt;
                    vec3 rad = vec3(0.0), tr = vec3(1.0);
                    for (int i = ZERO; i < 14; i++) {
                        if (i >= steps) break;
                        vec3 q = ro + rd * (tA + (float(i) + 0.5) * dt + jitter);
                        vec3 dv = q - lampPos;
                        float distL = max(length(dv), 0.02);
                        float inCone = smoothstep(cosLim - 0.06, cosLim + 0.04, dot(dv / distL, beamDir));
                        if (inCone > 0.002) {
                            float endFade = 1.0 - smoothstep(range * 0.58, range * 0.94, distL);
                            float falloff = exp(-distL * 0.78) * smoothstep(0.02, 0.10, distL) * endFade;
                            float swirl = 0.75 + 0.25 * valueNoise(q * 3.6 - vec3(uWorldX * 0.012, 0.0, uTime * 0.6));
                            float d = inCone * falloff * mediumDensity * swirl;
                            volumeStep(rad, tr, vec3(d * 0.14), vec3(1.15, 0.84, 0.42) * lampAlpha * (0.65 + 0.35 * phase) * d * 0.58, dt);
                            if (tr.x < 0.02) break;
                        }
                    }
                    addGlow += rad;
                }
            }
        }

        vec2 lensView = uHeroOrigin + rot2(uHeroPitch) * (vec3(uHeadlampData.x + 0.033, uHeadlampData.y, 0.0).xy * hScale);
        float dLens = length(pView - lensView) / hScale;
        addGlow += vec3(2.2, 1.65, 0.78) * lampAlpha * exp(-dLens * 14.0) * 0.55;
        addGlow += uAccentLight * lampAlpha * exp(-dLens * 4.5) * 0.16;
    }

    if (uBreathData.w > 0.01) {
        vec3 bPos = vec3(uBreathData.xy, 0.02);
        float bRad = max(uBreathData.z, 0.03) * 1.45;
        vec2 st = iSphere(ro, rd, bPos, bRad);
        if (st.y > 0.0) {
            float tA = max(st.x, 0.05), tB = min(st.y, solidT);
            if (tB > tA) {
                vec3 pm = ro + rd * (0.5 * (tA + tB));
                float puff = (1.0 - smoothstep(0.25, 1.0, length(pm - bPos) / bRad))
                           * (0.55 + 0.45 * valueNoise(vec3(pm.xy * 18.0 - vec2(uTime * 1.6, 0.0), uTime * 0.5)));
                addGlow += mix(uSkyHorizon, vec3(0.88, 0.94, 1.0), 0.7) * uBreathData.w * puff * ((tB - tA) / (2.0 * bRad)) * 1.25;
            }
        }
    }

    if (uBellData.z > 0.01) {
        float pulse = uBellData.z;
        float expand = 1.0 - pulse;
        vec2 bellView = uHeroOrigin + rot2(uHeroPitch) * (uBellData.xy * hScale);
        vec2 q = (pView - bellView) / hScale;
        float px = 2.0 / (max(uResolution.y, 1.0) * hScale);
        vec2 qr = rot2(-0.78) * q;
        float a1 = strokeAA(sdArc(qr, vec2(0.866, 0.5), 0.06 + expand * 0.34, 0.005), 0.004, px);
        float a2 = strokeAA(sdArc(qr, vec2(0.707, 0.707), 0.11 + expand * 0.46, 0.004), 0.004, px);
        addGlow += vec3(2.4, 1.85, 0.75) * pulse * (a1 * 0.85 + a2 * 0.65);
    }

    return addGlow;
}

vec4 evalForegroundGrass(vec2 pView) {
    if (pView.y > -0.62) return vec4(0.0);
    float scrollX = uWorldX * 1.48 * HERO_VIEW_PX + pView.x;
    const float cellW = 0.38;
    float cid = floor(scrollX / cellW);
    float px = 2.0 / max(uResolution.y, 1.0);
    float mask = 0.0;

    for (int i = -1 + ZERO; i <= 1; i++) {
        float c = cid + float(i);
        float h0 = hash11(c * 23.0 + 7.0);
        if (h0 < 0.28) continue;
        float cx = (c + 0.15 + 0.70 * h0) * cellW;
        float height = 0.10 + 0.16 * hash11(c * 41.0 + 13.0);
        float sway = evalWindBend(uTime, 4.2, uWindStrength, c) * height * 1.35;

        for (int b = ZERO; b < 2; b++) {
            float bf = float(b);
            vec2 base = vec2(cx + (bf - 0.5) * 0.038, -1.03);
            vec2 ctrl = base + vec2(sway * 0.45 - 0.02 + bf * 0.03, height * 0.55);
            vec2 tip  = base + vec2(sway - 0.015 + bf * 0.045, height * (1.0 - 0.12 * bf));
            float d = sdBez2Fast(vec2(scrollX, pView.y), base, ctrl, tip);
            float tH = clamp((pView.y - base.y) / max(height, 1e-3), 0.0, 1.0);
            mask = max(mask, fillAA(d - mix(0.016, 0.0018, sqrt(tH)), px));
        }
    }

    vec3 grassCol = mix(uNearHill * 0.28, vec3(0.010, 0.013, 0.020), 0.68)
                  + mix(uSunColor, uAccentLight, 0.5) * smoothstep(-0.92, -0.72, pView.y) * 0.05;
    return vec4(grassCol, mask * 0.86);
}

vec3 evalWeatherVFX(vec2 pView, float hScale) {
    vec3 vfx = vec3(0.0);
    float px = 2.0 / max(uResolution.y, 1.0);
    float windSpeed = 0.35 + uPaceNorm * 0.95 + max(uWindStrength, 0.0) * 0.55;

    vec2 rearContact = uHeroOrigin + rot2(uHeroPitch) * (vec2(-0.36, 0.01) * hScale);
    vec2 qSpray = (pView - rearContact) / hScale;
    if (qSpray.x < 0.08 && qSpray.x > -0.65 && qSpray.y > -0.06 && qSpray.y < 0.38) {
        if (uRainIntensity > 0.15 || uWaterAlpha > 0.35) {
            float sprayAmt = max(uRainIntensity, uWaterAlpha * 0.65) * (0.4 + 0.6 * uPaceNorm);
            for (int k = ZERO; k < 6; k++) {
                float fk = float(k);
                float cyc = fract(uTime * 2.2 + fk * 0.167 + hash11(fk * 11.0) * 0.3);
                float vx = -0.35 - 0.38 * hash11(fk * 17.0 + 3.0) - uPaceNorm * 0.25;
                float vy = 0.28 + 0.32 * hash11(fk * 29.0 + 5.0);
                vec2 pos = vec2(vx * cyc, vy * cyc - 0.65 * cyc * cyc);
                vec2 dir = safeNormalize2(vec2(vx, vy - 1.3 * cyc));
                float dSeg = sdSegment(qSpray, pos, pos - dir * 0.028) - 0.004;
                vfx += mix(uSkyHorizon, vec3(0.75, 0.88, 0.96), 0.6) * fillAA(dSeg, px / hScale) * (1.0 - cyc) * sprayAmt * 0.65;
            }
        } else if (uPaceNorm > 0.55) {
            float dustAmt = smoothstep(0.55, 0.95, uPaceNorm) * 0.35;
            for (int k = ZERO; k < 4; k++) {
                float fk = float(k);
                float cyc = fract(uTime * 1.4 + fk * 0.25);
                vec2 pos = vec2(-0.08 - cyc * (0.35 + 0.15 * hash11(fk * 7.0)), 0.02 + cyc * 0.09);
                float d = length(qSpray - pos) - (0.018 + cyc * 0.045);
                vfx += mix(uRoadTop, uAccentLight, 0.35) * (1.0 - smoothstep(-0.01, 0.03, d)) * (1.0 - cyc) * dustAmt;
            }
        }
    }

    int weatherLayers = (uQuality <= 1) ? 1 : 2;
    if (uRainIntensity > 0.04) {
        vec2 slant = safeNormalize2(vec2(-0.34 - 0.18 * uWindStrength, -1.0));
        for (int layer = ZERO; layer < 2; layer++) {
            if (layer >= weatherLayers) break;
            float fl = float(layer);
            float scale = mix(9.5, 16.0, fl);
            vec2 gp = pView * scale + vec2(uTime * (4.2 + 2.5 * fl) * windSpeed, uTime * (12.0 + 5.0 * fl));
            vec2 ip = floor(gp), fp = gp - ip;
            vec2 side = step(vec2(0.5), fp) * 2.0 - 1.0;
            float thresh = uRainIntensity * (0.44 + 0.16 * fl);
            for (int j = ZERO; j <= 1; j++) {
                for (int i = ZERO; i <= 1; i++) {
                    vec2 off = vec2(float(i), float(j)) * side;
                    vec3 h = hash32(ip + off + vec2(fl * 73.0, 19.0));
                    if (h.z > thresh) continue;
                    vec2 center = off + 0.22 + 0.56 * h.xy - fp;
                    if (dot(center, center) > 0.24) continue;
                    float len = 0.16 + 0.22 * h.x;
                    float a = fillAA((sdSegment(center, -slant * len, slant * len) - (0.011 - 0.003 * fl)) / scale, px * 1.4) * (0.45 + 0.55 * h.y);
                    vfx += mix(vec3(0.40, 0.54, 0.66), vec3(0.95, 0.98, 1.0), 0.35 * uLightningFlash) * a * uRainIntensity * (0.28 + 0.14 * fl);
                }
            }
        }
    }

    if (uSnowIntensity > 0.04) {
        for (int layer = ZERO; layer < 2; layer++) {
            if (layer >= weatherLayers) break;
            float fl = float(layer);
            float scale = mix(7.2, 13.0, fl);
            vec2 gp = pView * scale + vec2(uTime * (0.7 + 0.4 * fl) * windSpeed, uTime * (0.9 + 0.45 * fl));
            vec2 ip = floor(gp), fp = gp - ip;
            vec2 side = step(vec2(0.5), fp) * 2.0 - 1.0;
            for (int j = ZERO; j <= 1; j++) {
                for (int i = ZERO; i <= 1; i++) {
                    vec2 off = vec2(float(i), float(j)) * side;
                    vec3 h = hash32(ip + off + vec2(fl * 101.0, 53.0));
                    if (h.z > uSnowIntensity * (0.34 + 0.14 * fl)) continue;
                    vec2 wobble = vec2(sin(uTime * 1.8 + h.x * TAU), cos(uTime * 1.4 + h.y * TAU)) * 0.16;
                    vec2 center = off + 0.28 + 0.44 * h.xy + wobble - fp;
                    float d2 = dot(center, center);
                    if (d2 > 0.03) continue;
                    float r = mix(0.048, 0.032, fl) * (0.55 + 0.65 * h.x);
                    float soft = 1.0 - smoothstep(-0.015, 0.032, sqrt(max(d2, 0.0)) - r);
                    vfx += vec3(0.88, 0.94, 1.0) * soft * uSnowIntensity * (0.26 + 0.48 * h.y) * mix(1.0, 0.65, fl);
                }
            }
        }
    }

    if (uPetalIntensity > 0.04) {
        float scale = 5.4;
        vec2 gp = pView * scale + vec2(uTime * 1.15 * windSpeed, uTime * 0.58);
        vec2 ip = floor(gp), fp = gp - ip;
        vec2 side = step(vec2(0.5), fp) * 2.0 - 1.0;
        for (int j = ZERO; j <= 1; j++) {
            for (int i = ZERO; i <= 1; i++) {
                vec2 off = vec2(float(i), float(j)) * side;
                vec3 h = hash32(ip + off + vec2(17.0, 89.0));
                if (h.z > uPetalIntensity * 0.28) continue;
                vec2 wobble = vec2(cos(uTime * 2.1 + h.x * TAU), sin(uTime * 2.4 + h.y * TAU)) * 0.18;
                vec2 q = off + 0.28 + 0.44 * h.xy + wobble - fp;
                if (dot(q, q) > 0.05) continue;
                q = rot2(uTime * (1.5 + h.x * 1.8) + h.y * TAU) * q;
                float sz = 0.092 + 0.042 * h.x;
                float dPet = max(sdVesica(q, sz * 1.25, sz * 0.72), -sdTriangle(q, vec2(0.0, sz * 0.62), vec2(-sz * 0.28, sz * 1.15), vec2(sz * 0.28, sz * 1.15)));
                vfx += mix(vec3(0.98, 0.54, 0.68), vec3(1.0, 0.94, 0.84), uWeights[1]) * fillAA(dPet / scale, px) * uPetalIntensity * 0.72;
            }
        }
    }

    if (uLeafIntensity > 0.15) {
        float scale = 4.6;
        vec2 gp = pView * scale + vec2(uTime * 2.25 * windSpeed, uTime * 0.75);
        vec2 ip = floor(gp), fp = gp - ip;
        vec2 side = step(vec2(0.5), fp) * 2.0 - 1.0;
        for (int j = ZERO; j <= 1; j++) {
            for (int i = ZERO; i <= 1; i++) {
                vec2 off = vec2(float(i), float(j)) * side;
                vec3 h = hash32(ip + off + vec2(43.0, 127.0));
                if (h.z > uLeafIntensity * 0.26) continue;
                vec2 q = off + 0.28 + 0.44 * h.xy + vec2(0.0, sin(uTime * 3.6 + h.x * TAU) * 0.18) - fp;
                if (dot(q, q) > 0.05) continue;
                q = rot2(uTime * (3.2 + h.y * 2.8) + h.x * TAU) * q;
                float sz = 0.11 + 0.05 * h.x;
                float mask = fillAA(sdVesica(q, sz * 1.15, sz * 0.68) / scale, px);
                vfx += ((h.y > 0.45) ? vec3(0.88, 0.42, 0.06) : vec3(0.68, 0.09, 0.04)) * mask * uLeafIntensity * 0.78;
            }
        }
        if (uWeights[2] > 0.15 || uLeafIntensity > 0.30) {
            for (int r = ZERO; r < 2; r++) {
                float fr = float(r);
                float yBand = -0.35 + 0.55 * fr + 0.14 * sin(pView.x * 2.4 + uTime * 3.2 + fr * 2.1);
                float env = parabola(fract(pView.x * 0.35 + uTime * (0.75 + 0.25 * fr) + fr * 0.5), 1.4);
                vfx += mix(uSkyHorizon, uAccentLight, 0.5) * fillAA(abs(pView.y - yBand) - 0.006 * env, px) * env * uLeafIntensity * 0.18;
            }
        }
    }

    if (uMoteIntensity > 0.06) {
        float scale = 5.2;
        vec2 gp = pView * scale + vec2(uTime * 0.38 * windSpeed, -uTime * 0.32);
        vec2 ip = floor(gp), fp = gp - ip;
        vec2 side = step(vec2(0.5), fp) * 2.0 - 1.0;
        for (int j = ZERO; j <= 1; j++) {
            for (int i = ZERO; i <= 1; i++) {
                vec2 off = vec2(float(i), float(j)) * side;
                vec3 h = hash32(ip + off + vec2(61.0, 211.0));
                if (h.z > uMoteIntensity * 0.32) continue;
                vec2 center = off + 0.28 + 0.44 * h.xy + vec2(sin(uTime * 1.3 + h.x * TAU), cos(uTime * 1.5 + h.y * TAU)) * 0.18 - fp;
                float dist2 = dot(center, center);
                if (dist2 > 0.09) continue;
                float r = 0.06 + 0.07 * h.x;
                float dist = sqrt(max(dist2, 0.0));
                float pulse = 0.55 + 0.45 * sin(uTime * 2.5 + h.y * TAU);
                vec3 irid = srgbToLinear(clamp(cosinePalette(h.x + dist * 1.6 + uTime * 0.15, vec3(0.65, 0.58, 0.72), vec3(0.32, 0.28, 0.26), vec3(1.0), vec3(0.05, 0.33, 0.67)), 0.0, 1.0));
                vfx += (vec3(1.5, 1.32, 1.05) * exp(-dist2 / (r * r * 0.35)) + irid * exp(-pow((dist - r * 0.85) / (r * 0.32), 2.0)) * 0.85) * pulse * uMoteIntensity * 0.62;
            }
        }
    }

    return vfx;
}

void main() {
    vec2 uv = clamp(gl_FragCoord.xy / max(uResolution, vec2(1.0)), 0.0, 1.0);
    vec3 col = texture(uSceneTex, uv).rgb;
    vec4 hero = texture(uHeroTex, uv);

    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    float hScale = (uHeroScale > 1e-4) ? uHeroScale : 0.328;

    // 1. Hardware-filtered silky planar Hero reflection in water & wet asphalt
    if (uDebugMode == 0 && uWaterAlpha > 0.06 && p.y < uHeroOrigin.y + 0.12) {
        float heroTerrY = sampleTerrainGLSL(uWorldX, uTerrainAmp, uTerrainFreq).x;
        float localTerrY = sampleTerrainGLSL(uWorldX + (p.x - uHeroOrigin.x) * 360.0, uTerrainAmp, uTerrainFreq).x;
        float roadY = uHeroOrigin.y - (localTerrY - heroTerrY) * HERO_VIEW_PX;
        float depthBelow = roadY - p.y;
        if (depthBelow > 0.0 && depthBelow < 0.45 && abs(p.x - uHeroOrigin.x) < 0.42) {
            float ripX = 0.0055 * sin(depthBelow * 65.0 - uTime * 3.2 + p.x * 12.0) * (0.35 + 0.65 * depthBelow * 3.0);
            float ripY = 0.0028 * cos(depthBelow * 48.0 + uTime * 2.4);
            vec2 reflView = vec2(p.x + ripX, roadY + depthBelow * 1.06 + ripY) - uCamShake;
            vec2 reflUv = viewToPixel(reflView) / max(uResolution, vec2(1.0));
            if (reflUv.x > 0.0 && reflUv.x < 1.0 && reflUv.y > 0.0 && reflUv.y < 1.0) {
                vec4 reflHero = texture(uHeroTex, reflUv);
                if (reflHero.a > 0.01) {
                    vec3 rCol = mix(reflHero.rgb, mix(uWaterTint, uSkyHorizon, 0.35), 0.36);
                    float fres = fresnelDielectric(max(0.18 + depthBelow * 0.8, 0.05), 1.0, 1.333);
                    float edgeFade = smoothstep(0.0, 0.012, depthBelow) * (1.0 - smoothstep(0.16, 0.42, depthBelow));
                    float reflW = saturate(uWaterAlpha * mix(0.22, 0.52, fres)) * (1.0 - 0.78 * uWeights[4]) * (1.0 - 0.30 * uFogAlpha) * edgeFade;
                    col = mix(col, rCol, reflW * reflHero.a);
                }
            }
        }
    }

    // 2. Hero Pelican & Bicycle composite
    col = mix(col, hero.rgb, hero.a);

    // 3. Volumetric Headlamp, Breath Vapor, Bell Pulse, Weather VFX & Foreground Grass
    if (uDebugMode == 0) {
        vec3 roP = vec3((HERO_CAM_ORIGIN_P - uHeroOrigin) / hScale, HERO_CAM_Z_VIEW / hScale);
        vec3 rdP = safeNormalize(vec3((p - uHeroOrigin) / hScale, 0.0) - roP);
        mat2 invP = rot2(-uHeroPitch);
        vec3 ro = vec3(invP * roP.xy, roP.z);
        vec3 rd = vec3(invP * rdP.xy, rdP.z);
        float solidT = (hero.a > 0.5) ? 2.5 : 1e5;

        col += evalHeadlampAndVFX(ro, rd, solidT, p, hScale);
        col += evalWeatherVFX(p, hScale);
        vec4 grass = evalForegroundGrass(p);
        col = mix(col, grass.rgb, grass.a);
    }

    fragColor = vec4(max(col, vec3(0.0)), 1.0);
}

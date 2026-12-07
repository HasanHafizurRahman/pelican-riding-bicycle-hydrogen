// ============================================================================
// Pelican & Spokes — Pass 1D: Midground Chapter Props (Shrubs, Wind-Bent
// Birches & Sky-Lanterns, Monsoon Streetlamps, Winter Frosted Spruce Pines)
// Reads terrain+water from uSceneTex; outputs linear HDR radiance.
// ============================================================================

uniform sampler2D uSceneTex;
layout(location = 0) out vec4 fragColor;

const float FILM_PX_TO_VIEW = 2.0 / 720.0;
const float VIEW_TO_FILM_PX = 360.0;

float sq(float x) { return x * x; }

float sdBez2Fast(vec2 p, vec2 a, vec2 b, vec2 c) {
    vec2 m = 0.25 * a + 0.5 * b + 0.25 * c;
    return min(sdSegment(p, a, m), sdSegment(p, m, c));
}

void evalRoadSurfaceY(float viewX, out float roadY) {
    float worldX_px = uWorldX + (viewX - uHeroOrigin.x) * VIEW_TO_FILM_PX;
    vec2 heroTerr  = sampleTerrainGLSL(uWorldX, uTerrainAmp, uTerrainFreq);
    vec2 localTerr = sampleTerrainGLSL(worldX_px, uTerrainAmp, uTerrainFreq);
    roadY = uHeroOrigin.y - (localTerr.x - heroTerr.x) * FILM_PX_TO_VIEW;
}

float windGustBend(float seconds, float period, float intensity, float flutterPhase) {
    float strength = clamp(intensity, 0.0, 1.0);
    if (strength <= 0.0 || period <= 0.0) return 0.0;
    float phase = TAU * (mod(seconds, period) / period);
    float gust = 0.5 - 0.5 * cos(phase);
    gust *= gust;
    gust *= gust;
    float bend = 0.0;
    for (int k = 1 + ZERO; k <= 4; k++) {
        float fk = float(k);
        float ratio = fk / 3.35;
        float realPart = 1.0 - ratio * ratio;
        float loss = 0.48 * ratio;
        float harm = (realPart * cos(fk * phase) + loss * sin(fk * phase))
                   / max(realPart * realPart + loss * loss, 1e-4);
        float coeff = (k == 1) ? -56.0 : (k == 2) ? 28.0 : (k == 3) ? -8.0 : 1.0;
        bend += coeff * harm;
    }
    bend = (35.0 + bend) / 128.0;
    float flutter = smoothstep(0.18, 0.76, strength * gust);
    return strength * (bend + 0.14 * flutter * sin(8.0 * phase + flutterPhase));
}

void main() {
    vec3 col = texelFetch(uSceneTex, ivec2(gl_FragCoord.xy), 0).rgb;
    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    if (p.y > 0.62 || p.y < -0.62 ||
        (uWeights[1] <= 0.08 && uWeights[2] <= 0.08 && uWeights[3] <= 0.08 && uWeights[4] <= 0.08)) {
        fragColor = vec4(max(col, vec3(0.0)), 1.0);
        return;
    }

    float px = 2.0 / max(uResolution.y, 1.0);

    float roadParallax = 0.78;
    float scrollX = p.x + uWorldX * roadParallax * FILM_PX_TO_VIEW;
    float cellS = 0.52;
    float baseCid = floor(scrollX / cellS + 0.5);

    for (int cOff = -1 + ZERO; cOff <= 1; cOff++) {
        float cid = baseCid + float(cOff);
        float jitter = (hash11(cid * 17.3) - 0.5) * 0.16;
        float propScreenX = cid * cellS + jitter - uWorldX * roadParallax * FILM_PX_TO_VIEW;
        float propRoadY;
        evalRoadSurfaceY(propScreenX, propRoadY);
        vec2 lp = p - vec2(propScreenX, propRoadY);

        if (uWeights[1] > 0.08 && abs(lp.x) < 0.18 && lp.y > -0.025 && lp.y < 0.24) {
            float h = 0.085 + hash11(cid * 31.1) * 0.065;
            float sway = windGustBend(uTime + cid * 0.37, 4.2, clamp(uWindStrength * 0.55, 0.0, 1.0), cid);
            vec2 sp = vec2(lp.x - sway * smoothstep(0.0, h, lp.y) * 0.55, lp.y);
            float mainMass = sdEllipse(sp - vec2(-0.008, h * 0.42), vec2(0.068, h * 0.46));
            float sideLobe = sdCircle(sp - vec2(0.048, h * 0.30), h * 0.32);
            float bushBase = min(mainMass, sideLobe);
            if (bushBase < 0.045) {
                float leafCurl = (fbm(vec2(sp.x * 34.0 + cid * 7.1, sp.y * 38.0), 2) - 0.5) * 0.038
                               + (valueNoise(sp * 78.0 + vec2(cid * 3.0)) - 0.5) * 0.015;
                float mask = fillAA(bushBase + leafCurl, px * 1.35) * uWeights[1] * 0.94;
                if (mask > 0.01) {
                    float leafTex = valueNoise(sp * 64.0 + vec2(cid * 5.2, 1.7));
                    float topLit = smoothstep(-0.01, h * 0.82, sp.y + (leafTex - 0.5) * 0.035);
                    vec3 grassCol = mix(vec3(0.018, 0.058, 0.024), vec3(0.115, 0.255, 0.048), topLit) * (0.80 + 0.38 * leafTex);
                    float flw = smoothstep(0.84, 0.94, valueNoise(sp * 95.0 + vec2(cid * 13.7)));
                    grassCol = mix(grassCol, vec3(0.75, 0.62, 0.24), flw * topLit * 0.65);
                    col = mix(col, grassCol, mask);
                }
            }
        }

        if (uWeights[2] > 0.08) {
            float w = uWeights[2];
            if (abs(lp.x) < 0.25 && lp.y > -0.02 && lp.y < 0.38) {
                float treeH = 0.20 + hash11(cid * 19.7) * 0.10;
                float gust = windGustBend(uTime + cid * 0.5, 4.6, clamp(uWindStrength * 0.55, 0.0, 1.0), cid * 1.7);
                float bend = -(0.03 + 0.055 * gust);
                vec2 trunkTop = vec2(bend, treeH);
                float dTrunk = sdBez2Fast(lp, vec2(0.0, -0.01), vec2(bend * 0.4, treeH * 0.5), trunkTop) - 0.0075;
                float forkL = sdSegment(lp, trunkTop - vec2(-bend * 0.15, 0.035), trunkTop + vec2(-0.042, 0.025)) - 0.0032;
                float forkR = sdSegment(lp, trunkTop - vec2(-bend * 0.10, 0.025), trunkTop + vec2(0.035, 0.015)) - 0.0030;
                float trunkMask = fillAA(min(dTrunk, min(forkL, forkR)), px) * w * 0.94;
                float lenticel = smoothstep(0.62, 0.78, valueNoise(vec2(lp.x * 45.0, lp.y * 95.0)));
                col = mix(col, mix(vec3(0.32, 0.28, 0.24), vec3(0.06, 0.04, 0.035), lenticel * 0.75), trunkMask);

                vec2 c1 = lp - (trunkTop + vec2(-0.025, 0.012));
                vec2 c2 = lp - (trunkTop + vec2(0.032, -0.022));
                vec2 c3 = lp - (trunkTop + vec2(-0.068, -0.005));
                float dBase = min(sdEllipse(rot2(-0.20) * c1, vec2(0.072, 0.038)),
                                  min(sdEllipse(rot2(-0.12) * c2, vec2(0.055, 0.028)),
                                      sdCircle(c3, 0.032)));
                if (dBase < 0.045) {
                    float flutter = uTime * 0.45;
                    float leafBreak = (fbm(lp * 28.0 + vec2(flutter + cid * 3.9, 1.3), 2) - 0.5) * 0.042
                                    + (valueNoise(lp * 68.0 + vec2(flutter * 1.4, -0.5)) - 0.5) * 0.016;
                    float crownMask = fillAA(dBase + leafBreak, px * 1.4) * w * 0.92;
                    if (crownMask > 0.01) {
                        float dapple = valueNoise(lp * 56.0 + vec2(flutter, cid * 2.1));
                        vec3 leafCol = (mod(abs(cid), 2.0) < 0.5)
                            ? mix(vec3(0.55, 0.18, 0.022), vec3(0.92, 0.52, 0.065), dapple)
                            : mix(vec3(0.38, 0.038, 0.020), vec3(0.76, 0.16, 0.042), dapple);
                        leafCol *= 0.78 + 0.42 * smoothstep(-0.035, 0.045, c1.y + (dapple - 0.5) * 0.03);
                        col = mix(col, leafCol, crownMask);
                    }
                }
            }

            if (mod(abs(cid), 3.0) < 0.5) {
                float rise = mod(uTime * 0.045 + hash11(cid * 5.3), 1.0);
                vec2 lanP = p - vec2(propScreenX + 0.09 + 0.025 * sin(uTime * 0.9 + cid), propRoadY + 0.14 + rise * 0.52);
                float fadeLan = smoothstep(0.0, 0.12, rise) * (1.0 - smoothstep(0.82, 1.0, rise));
                float lanCore = fillAA(sdRoundedBox(lanP, vec2(0.011, 0.016), vec4(0.004)), px) * w * fadeLan;
                float lanHalo = exp(-length(lanP) * 28.0) * 0.65 * w * fadeLan;
                col = mix(col, blackbody(2050.0) * 3.8, lanCore) + blackbody(1900.0) * lanHalo;
            }
        }

        if (uWeights[3] > 0.08 && mod(abs(cid), 2.0) < 0.5) {
            float w = uWeights[3];
            float poleH = 0.29;
            vec2 bulbPos = vec2(propScreenX + 0.04, propRoadY + poleH + 0.015);
            if (abs(lp.x) < 0.08 && lp.y > -0.01 && lp.y < poleH + 0.06) {
                float post = sdSegment(lp, vec2(0.0, -0.01), vec2(0.0, poleH)) - 0.0045;
                float arm = sdBez2Fast(lp, vec2(0.0, poleH), vec2(0.005, poleH + 0.032), vec2(0.04, poleH + 0.026)) - 0.004;
                col = mix(col, vec3(0.022, 0.035, 0.055), fillAA(min(post, arm), px) * w * 0.94);
            }
            float dBulb = length(p - bulbPos);
            col += blackbody(2450.0) * (exp(-sq(dBulb / 0.011)) * 5.2 + exp(-dBulb * 18.0) * 0.45 + exp(-dBulb * 7.0) * 0.14) * w;
        }

        if (uWeights[4] > 0.08 && abs(lp.x) < 0.14 && lp.y > -0.015 && lp.y < 0.38) {
            float w = uWeights[4];
            float h = 0.21 + hash11(cid * 43.7) * 0.10;
            float stemMask = fillAA(sdSegment(lp, vec2(0.0, -0.01), vec2(0.0, h * 0.18)) - 0.0075, px) * w * 0.92;
            col = mix(col, vec3(0.025, 0.022, 0.032), stemMask);

            if (lp.y > h * 0.06 && lp.y < h + 0.025) {
                float uY = clamp((lp.y - h * 0.08) / (h * 0.92), 0.0, 1.0);
                float droopY = clamp((lp.y + abs(lp.x) * 0.46 - h * 0.08) / (h * 0.92), 0.0, 1.0);
                float tPhase = fract(droopY * 5.0);
                float tierTooth = 0.60 + 0.44 * (1.0 - tPhase);
                float maxHalfW = (0.048 + 0.018 * hash11(cid * 11.3)) * (1.0 - smoothstep(0.0, 1.0, droopY));
                if (abs(lp.x) < maxHalfW * tierTooth + 0.025) {
                    float needleFringe = (fbm(vec2(lp.x * 48.0 + cid * 9.1, lp.y * 64.0), 2) - 0.5) * 0.020
                                       + (valueNoise(lp * 110.0) - 0.5) * 0.008;
                    float halfSpan = max(maxHalfW * tierTooth + needleFringe, 0.001);
                    float dVert = max(h * 0.08 - lp.y, lp.y - (h + needleFringe * 0.4));
                    float mask = fillAA(max(abs(lp.x) - halfSpan, dVert), px * 1.25) * w * 0.95;
                    if (mask > 0.01) {
                        float boughSnow = smoothstep(0.28, 0.76, tPhase) * smoothstep(-0.2, 0.5, uY);
                        float frostN = valueNoise(vec2(lp.x * 52.0 + cid * 3.0, lp.y * 70.0));
                        float snowAmt = saturate(boughSnow * (0.45 + 0.65 * frostN) + smoothstep(0.76, 0.96, uY) * 0.48);
                        vec3 darkBough = vec3(0.012, 0.028, 0.052) * (0.7 + 0.5 * frostN);
                        vec3 moonSnow = mix(vec3(0.32, 0.46, 0.66), vec3(0.68, 0.78, 0.90), frostN);
                        col = mix(col, mix(darkBough, moonSnow, snowAmt), mask);
                    }
                }
            }
        }
    }

    fragColor = vec4(max(col, vec3(0.0)), 1.0);
}

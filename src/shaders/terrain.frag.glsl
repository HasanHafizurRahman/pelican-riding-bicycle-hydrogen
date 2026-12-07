// ============================================================================
// Pelican & Spokes — Pass 1C: 3 Parallax Mountain Ranges, Far Landmarks,
// Dreamtime Cloudsea Inversion & Perspective Water / Salt-Flat / Ice Basin
// Reads sky+clouds from uSceneTex; outputs linear HDR radiance.
// ============================================================================

uniform sampler2D uSceneTex;
layout(location = 0) out vec4 fragColor;

const float HORIZON_Y       = -0.08;
const float FILM_PX_TO_VIEW = 2.0 / 720.0;
const float VIEW_TO_FILM_PX = 360.0;
const float VIEW_FOCAL      = 0.95;

float sq(float x) { return x * x; }

vec3 safeNormalize(vec3 v) {
    float l = length(v);
    return (l > 1e-5) ? (v / l) : vec3(0.0, 1.0, 0.0);
}

vec2 safeNormalize2(vec2 v) {
    float l = length(v);
    return (l > 1e-5) ? (v / l) : vec2(1.0, 0.0);
}

// Fast FXC-safe arch & Bezier SDFs (eliminates depressed-cubic pow/acos compile hangs)
float sdArchFast(vec2 p, float w, float h) {
    return max(sdEllipse(p, vec2(w, h)), -p.y);
}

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

vec3 evalSkyGradientFast(vec3 rd) {
    float yUp = max(rd.y, 0.0);
    vec3 baseSky = mix(uSkyHorizon, uSkyMid, smoothstep(0.0, 0.42, yUp));
    baseSky = mix(baseSky, uSkyTop, smoothstep(0.36, 0.96, yUp));
    float sunVis = smoothstep(-0.22, 0.08, uSunElevation) * (1.0 - uRainIntensity * 0.82);
    float mu = dot(rd, uSunDir);
    baseSky += uSunColor * (0.26 * phaseRayleigh(mu) + 0.14 * phaseCornetteShanks(mu, 0.72)) * sunVis;
    return baseSky;
}

float evalMountainHeight(float xPx, float ampPx, float freqPx, float seed, int detailOct) {
    float base = sin(xPx * freqPx + seed) * ampPx * 0.55
               + sin(xPx * freqPx * 2.13 + seed * 2.1) * ampPx * 0.28
               + cos(xPx * freqPx * 0.46 - seed) * ampPx * 0.34;
    float ridge = (uQuality <= 2)
        ? (1.0 - abs(valueNoise(vec2(xPx * freqPx * 0.85 + seed * 3.1, seed * 1.7)) * 2.0 - 1.0)) * 0.72
        : ridgedFbm(vec2(xPx * freqPx * 0.72 + seed * 3.1, seed * 1.7), detailOct);
    float crag = valueNoise(vec2(xPx * freqPx * 1.65 - seed * 1.3, seed * 0.9));
    float relief = (-abs(base) * 0.95 + base * 0.25) - (ridge * 0.50 + crag * 0.24) * ampPx * 0.62;
    return relief * FILM_PX_TO_VIEW;
}

float voronoiSeam2x2(vec2 p, float jitter) {
    vec2 ip = floor(p), fp = fract(p);
    vec2 side = step(vec2(0.5), fp) * 2.0 - 1.0;
    float f1 = 8.0, f2 = 8.0;
    for (int j = ZERO; j <= 1; j++) {
        for (int i = ZERO; i <= 1; i++) {
            vec2 g = vec2(float(i), float(j)) * side;
            vec2 r = g + jitter * hash22(ip + g) - fp;
            float d = dot(r, r);
            if (d < f1) { f2 = f1; f1 = d; }
            else if (d < f2) { f2 = d; }
        }
    }
    return sqrt(f2) - sqrt(f1);
}

void shadeMountainRange(
    vec2 p, float baseViewY, float parallax, float ampPx, float freqPx,
    float seed, vec3 layerAlbedo, float fogStrength, vec3 skyHorizonCol,
    float px, inout vec3 col, inout vec3 outNormal, inout float outDepth,
    inout vec3 outKey, inout vec3 outFill, inout vec3 outSpec,
    inout float hitMask, float layerDepth
) {
    float maxHeightView = ampPx * 1.85 * FILM_PX_TO_VIEW;
    if (p.y > baseViewY + maxHeightView + px * 2.0) return;

    float xPx = uWorldX * parallax + (p.x - uHeroOrigin.x) * VIEW_TO_FILM_PX;
    int detailOct = (uQuality <= 1) ? 2 : 3;
    float h0 = evalMountainHeight(xPx, ampPx, freqPx, seed, detailOct);
    float crestY = baseViewY - h0;
    float edgeAlpha = 1.0 - smoothstep(-px * 1.4, px * 1.4, p.y - crestY);
    if (edgeAlpha <= 0.001) return;

    float epsPx = max(3.5, VIEW_TO_FILM_PX * px * 1.5);
    float dhDx = 0.0;
    if (uQuality <= 2) {
        float x1 = xPx + epsPx;
        float base1 = sin(x1 * freqPx + seed) * ampPx * 0.55
                    + sin(x1 * freqPx * 2.13 + seed * 2.1) * ampPx * 0.28
                    + cos(x1 * freqPx * 0.46 - seed) * ampPx * 0.34;
        float h1Approx = (-abs(base1) * 0.95 + base1 * 0.25) * FILM_PX_TO_VIEW;
        dhDx = -(h1Approx - h0) / (epsPx * FILM_PX_TO_VIEW);
    } else {
        float h1 = evalMountainHeight(xPx + epsPx, ampPx, freqPx, seed, detailOct);
        dhDx = -(h1 - h0) / (epsPx * FILM_PX_TO_VIEW);
    }

    float depthBelow = max(crestY - p.y, 0.0);
    vec2 rockCoord = vec2(xPx * freqPx * 2.4, depthBelow * 9.5 + seed * 3.0);
    vec3 rockN = gradientNoiseD(rockCoord * 1.8);
    float strata = 0.5 + 0.5 * sin(depthBelow * 48.0 + rockN.x * 2.2);
    vec3 mN = safeNormalize(vec3(-dhDx * 0.55 + rockN.y * 0.28, 0.72 - rockN.z * 0.18, 0.68));

    vec3 alb = layerAlbedo * (0.86 + 0.22 * strata);
    float snowWeight = uWeights[4] * 0.92 + uWeights[0] * 0.42;
    if (snowWeight > 0.05) {
        float snowLine = smoothstep(0.03, 0.14, crestY - baseViewY) * smoothstep(0.32, 0.72, mN.y);
        vec3 snowAlb = mix(vec3(0.55, 0.65, 0.80), vec3(0.88, 0.92, 0.98), snowLine);
        alb = mix(alb, snowAlb, snowLine * snowWeight * 0.82);
    }
    if (uWeights[1] > 0.05) {
        float ledge = smoothstep(0.45, 0.82, mN.y);
        alb = mix(alb * vec3(1.12, 0.92, 0.78), alb * vec3(0.75, 1.24, 0.68), ledge * uWeights[1] * 0.65);
    }
    if (uWeights[2] > 0.05) {
        float heather = smoothstep(0.35, 0.75, valueNoise(rockCoord * 1.2));
        alb = mix(alb, alb * vec3(1.45, 0.88, 0.42), heather * uWeights[2] * 0.52);
    }

    float NoL = max(dot(mN, uSunDir), 0.0);
    float sunVis = smoothstep(-0.22, 0.15, uSunElevation) * (1.0 - uRainIntensity * 0.78);
    vec3 directL = uSunColor * (0.55 + 0.55 * uAmbientWarmth) * NoL * sunVis;
    vec3 skyFill = mix(uSkyHorizon * 0.35, uSkyMid * 0.65, 0.5 + 0.5 * mN.y)
                 + uLightningFlash * vec3(0.45, 0.65, 0.95) * 0.55;
    float rim = pow(clamp(1.0 - max(mN.z, 0.0), 0.0, 1.0), 3.0) * (0.35 + 0.65 * uSunColor.r);
    vec3 specL = uAccentLight * rim * 0.25 + uWaterTint * uWeights[3] * pow(max(dot(mN, safeNormalize(uSunDir + vec3(0.0, 0.2, 0.8))), 0.0), 18.0) * 0.35;

    if (uWeights[4] > 0.08) {
        float corniceLip = exp(-depthBelow * 45.0) * smoothstep(0.02, 0.10, crestY - baseViewY);
        specL += vec3(0.14, 0.48, 0.75) * corniceLip * uWeights[4] * 0.45;
    }

    vec3 litCol = alb * (directL + skyFill) + specL;
    float heightBand = exp(-depthBelow * 12.0);
    float mist = saturate(fogStrength * (0.35 + 0.65 * uFogAlpha + 0.35 * heightBand));
    litCol = mix(litCol, skyHorizonCol, mist);

    col = mix(col, litCol, edgeAlpha);
    outNormal = mix(outNormal, mN, edgeAlpha);
    outDepth = mix(outDepth, layerDepth, edgeAlpha);
    outKey = mix(outKey, alb * directL, edgeAlpha);
    outFill = mix(outFill, alb * skyFill, edgeAlpha);
    outSpec = mix(outSpec, specL, edgeAlpha);
    hitMask = max(hitMask, edgeAlpha);
}

void evalFarLandmarks(
    vec2 p, float px, vec3 horizonMistCol,
    inout vec3 col, inout float outDepth, inout vec3 outSpec, inout float hitMask
) {
    float birdW = max(uWeights[0], max(uWeights[1], uWeights[2] * 0.85));
    if (birdW > 0.06 && p.y > HORIZON_Y - 0.05 && p.y < 0.75) {
        for (int b = ZERO; b < 5; b++) {
            float fb = float(b);
            float span = 3.8;
            float bx = mod(-uWorldX * 0.06 * FILM_PX_TO_VIEW - uTime * 0.08 + fb * 0.28 + 1.9, span) - 1.9;
            float by = HORIZON_Y + 0.28 + float(b % 3) * 0.065 + 0.018 * sin(uTime * 1.8 + fb);
            vec2 lp = p - vec2(bx, by);
            if (abs(lp.x) < 0.045 && abs(lp.y) < 0.035) {
                float flap = 0.012 * sin(uTime * 5.2 + fb * 1.3);
                float dL = sdBez2Fast(lp, vec2(-0.022, -flap), vec2(-0.010, 0.008), vec2(0.0, 0.0));
                float dR = sdBez2Fast(lp, vec2(0.0, 0.0), vec2(0.010, 0.008), vec2(0.022, -flap));
                float mask = strokeAA(min(dL, dR), 0.0022, px) * birdW * 0.85;
                col = mix(col, mix(uMidMountain * 0.45, horizonMistCol, 0.22), mask);
                hitMask = max(hitMask, mask);
            }
        }
    }

    if (uWeights[0] > 0.05 && p.y > HORIZON_Y - 0.26 && p.y < HORIZON_Y + 0.28) {
        float w = uWeights[0];
        float scrollX = p.x + uWorldX * 0.14 * FILM_PX_TO_VIEW;
        float cellS = 1.25;
        float cid = floor(scrollX / cellS + 0.5);
        float lx = scrollX - cid * cellS;
        vec2 ap = vec2(lx, p.y - (HORIZON_Y - 0.09));
        if (mod(abs(cid), 2.0) < 0.5) {
            float outer = sdArchFast(ap, 0.22, 0.18);
            float inner = sdArchFast(ap, 0.15, 0.13);
            float archD = max(outer, -inner);
            float mask = fillAA(archD, px * 1.2) * w * 0.88;
            if (mask > 0.01) {
                vec3 stoneCol = mix(uMidMountain * 0.85, horizonMistCol, 0.25) + uAccentLight * 0.16 * smoothstep(0.0, 0.03, -inner);
                col = mix(col, stoneCol, mask);
                outDepth = mix(outDepth, 0.78, mask);
                hitMask = max(hitMask, mask);
            }
        } else {
            float bob = 0.006 * sin(uTime * 1.4 + cid);
            vec2 sp = vec2(lx, p.y - (HORIZON_Y - 0.08 + bob));
            float sail1 = sdTriangle(sp, vec2(-0.01, 0.005), vec2(0.005, 0.085), vec2(0.055, 0.012));
            float sail2 = sdTriangle(sp, vec2(-0.045, 0.010), vec2(-0.012, 0.072), vec2(-0.014, 0.008));
            float hull = sdBox(sp - vec2(0.005, -0.003), vec2(0.055, 0.006));
            float mask = fillAA(min(min(sail1, sail2), hull), px) * w * 0.88;
            if (mask > 0.01) {
                vec3 sailCol = mix(uMidMountain * 0.6, uCloudLit * 1.15, step(0.0, sp.y));
                col = mix(col, mix(sailCol, horizonMistCol, 0.2), mask);
                outDepth = mix(outDepth, 0.78, mask);
                hitMask = max(hitMask, mask);
            }
        }
    }

    if (uWeights[1] > 0.05 && p.y > HORIZON_Y - 0.16 && p.y < HORIZON_Y + 0.38) {
        float w = uWeights[1];
        float scrollX = p.x + uWorldX * 0.22 * FILM_PX_TO_VIEW;
        float cellS = 1.44;
        float cid = floor(scrollX / cellS + 0.5);
        float lx = scrollX - cid * cellS;
        float baseH = HORIZON_Y - 0.015 + (hash11(cid + 17.0) - 0.5) * 0.045;
        vec2 wp = vec2(lx, p.y - baseH);
        if (abs(wp.x) < 0.16 && abs(wp.y) < 0.24) {
            float tower = sdUnevenCapsule(wp - vec2(0.0, -0.04), 0.028, 0.014, 0.115);
            float roof = sdCircle(wp - vec2(0.0, 0.080), 0.016);
            vec2 hubP = rot2(uTime * 0.75 + cid) * (wp - vec2(0.0, 0.072));
            vec2 bladeP = domPolar(hubP, 4.0);
            float arm = sdSegment(bladeP, vec2(0.0), vec2(0.078, 0.0)) - 0.003;
            float canvas = sdBox(bladeP - vec2(0.048, 0.009), vec2(0.024, 0.008));
            float bodyD = min(tower, roof);
            float sailD = min(arm, canvas);
            float mask = fillAA(min(bodyD, sailD), px) * w * 0.94;
            if (mask > 0.01) {
                vec3 millCol = (bodyD < sailD) ? mix(uNearHill * 0.75, uSunColor * 0.42, 0.32) : uCloudLit * 1.1;
                col = mix(col, mix(millCol, horizonMistCol, 0.16), mask);
                outDepth = mix(outDepth, 0.65, mask);
                hitMask = max(hitMask, mask);
            }
        }
    }

    if (uWeights[3] > 0.05) {
        float w = uWeights[3];
        float lhX = 0.98;
        vec2 beaconPos = vec2(lhX, HORIZON_Y + 0.122);
        float sweepAngle = -0.14 + 0.24 * sin(uTime * 0.85);
        float sweepDir = (cos(uTime * 0.85) >= 0.0) ? 1.0 : -1.0;
        vec2 aim = safeNormalize2(vec2(sweepDir * 0.94, sweepAngle));

        vec2 v = p - beaconPos;
        float dist = length(v);
        if (dist > 0.004 && dist < 2.85) {
            vec2 dir = v / dist;
            float align = dot(dir, aim);
            float cone = 0.22 * smoothstep(0.954, 0.988, align) + 0.78 * smoothstep(0.986, 0.9985, align);
            float distFade = exp(-dist * 1.45) * (1.0 - smoothstep(1.05, 2.75, dist));
            float beamMist = 0.68 + 0.32 * valueNoise(p * 4.4 + vec2(uTime * 0.35, -uTime * 0.18));
            vec3 beamCol = uAccentLight * 2.1 * cone * distFade * beamMist * w;
            col += beamCol;
            outSpec += beamCol;
        }

        if (p.x > lhX - 0.56 && p.y < HORIZON_Y + 0.03 && p.y > HORIZON_Y - 0.10) {
            float ridge = HORIZON_Y - 0.080
                        + 0.068 * smoothstep(lhX - 0.48, lhX - 0.06, p.x)
                        + (valueNoise(vec2(p.x * 16.0, 2.3)) - 0.5) * 0.022;
            float capeMask = (1.0 - smoothstep(-px * 1.5, px * 1.5, p.y - ridge))
                           * smoothstep(HORIZON_Y - 0.095, HORIZON_Y - 0.068, p.y) * w * 0.94;
            if (capeMask > 0.005) {
                col = mix(col, mix(vec3(0.014, 0.024, 0.042), horizonMistCol * 0.45, 0.22), capeMask);
                outDepth = mix(outDepth, 0.74, capeMask);
                hitMask = max(hitMask, capeMask);
            }
        }

        vec2 lp = p - vec2(lhX, HORIZON_Y - 0.022);
        if (abs(lp.x) < 0.07 && lp.y > -0.025 && lp.y < 0.21) {
            float shaft = sdUnevenCapsule(lp, 0.022, 0.011, 0.135);
            float gallery = sdBox(lp - vec2(0.0, 0.136), vec2(0.015, 0.004));
            float cap = sdTriangle(lp - vec2(0.0, 0.156), vec2(-0.012, 0.0), vec2(0.012, 0.0), vec2(0.0, 0.014));
            float mask = fillAA(min(min(shaft, gallery), cap), px) * w * 0.96;
            if (mask > 0.005) {
                float rimLit = smoothstep(0.0, 0.012, lp.x * sweepDir + 0.008);
                vec3 towerCol = mix(vec3(0.020, 0.032, 0.055), vec3(0.085, 0.11, 0.14), rimLit * 0.55);
                col = mix(col, towerCol, mask);
                outDepth = mix(outDepth, 0.72, mask);
                hitMask = max(hitMask, mask);
            }
        }
        float bDist = length(p - beaconPos);
        col += uAccentLight * (exp(-sq(bDist / 0.009)) * 4.8 + exp(-bDist * 30.0) * 1.1) * w;
    }

    if (uWeights[5] > 0.05) {
        float w = uWeights[5];
        if (p.y > HORIZON_Y - 0.18 && p.y < HORIZON_Y + 0.48) {
            float scrollX = p.x + uWorldX * 0.20 * FILM_PX_TO_VIEW;
            float cellS = 1.0;
            float cid = floor(scrollX / cellS + 0.5);
            float lx = scrollX - cid * cellS;
            float cy = HORIZON_Y + 0.08 + 0.04 * sin(uTime * 0.9 + cid * 1.9) + hash11(cid + 31.0) * 0.14;
            float hSize = 0.065 + hash11(cid + 59.0) * 0.065;
            vec2 cp = vec2(lx, p.y - cy);
            float mask = fillAA(sdRhombus(cp, vec2(0.032, hSize)), px) * w * 0.88;
            if (mask > 0.01) {
                float facet = step(0.0, cp.x);
                vec3 crystalCol = mix(uMidMountain * 1.15, uAccentLight * 1.55, facet * 0.55 + 0.35 * smoothstep(-hSize, hSize, cp.y));
                float rune = exp(-abs(cp.y) * 90.0) * 1.6;
                crystalCol += uAccentLight * rune;
                col = mix(col, mix(crystalCol, horizonMistCol, 0.2), mask);
                outSpec += uAccentLight * rune * mask;
                hitMask = max(hitMask, mask);
            }
        }

        float spanW = 4.2;
        float whaleX = mod(-uWorldX * 0.05 * FILM_PX_TO_VIEW - uTime * 0.055 + 1.2, spanW) - 2.1;
        float whaleY = HORIZON_Y + 0.42 + 0.042 * sin(uTime * 0.7);
        vec2 wp = p - vec2(whaleX, whaleY);
        if (abs(wp.x) < 0.45 && abs(wp.y) < 0.22) {
            float swimWave = 0.016 * sin(wp.x * 8.0 - uTime * 1.9);
            vec2 bodyP = vec2(wp.x, wp.y - swimWave);
            float body = sdEllipsoid(vec3(bodyP, 0.0), vec3(0.24, 0.062, 0.06));
            float tail = sdSegment(bodyP, vec2(0.18, 0.0), vec2(0.32, 0.012)) - 0.018;
            float flukeUp = sdTriangle(bodyP, vec2(0.29, 0.008), vec2(0.37, 0.068), vec2(0.33, 0.002));
            float flukeDn = sdTriangle(bodyP, vec2(0.29, 0.005), vec2(0.36, -0.052), vec2(0.33, -0.005));
            float fin = sdTriangle(bodyP, vec2(-0.05, -0.03), vec2(-0.14, -0.095), vec2(-0.01, -0.045));
            float dWhale = min(min(body, tail), min(min(flukeUp, flukeDn), fin));
            float wMask = fillAA(dWhale, px * 1.4) * w * 0.65;
            float aura = exp(-max(dWhale, 0.0) * 26.0) * 0.45 * w;
            vec3 belly = mix(uCloudTint, uCloudLit * 1.45, 1.0 - smoothstep(-0.04, 0.04, bodyP.y));
            vec3 eyeGlow = uAccentLight * exp(-length(bodyP - vec2(-0.16, 0.008)) * 90.0) * 1.8;
            col = mix(col, belly + eyeGlow, wMask) + uCloudLit * aura * 0.55;
            outSpec += eyeGlow * wMask + uCloudLit * aura * 0.4;
            hitMask = max(hitMask, wMask);
        }
    }
}

vec4 evalCloudseaInversion(vec2 p, float baseY, float parallax, float seed) {
    float dreamW = uWeights[5];
    if (dreamW <= 0.03) return vec4(0.0);
    float sx = p.x + uWorldX * parallax * FILM_PX_TO_VIEW + uTime * 0.035;
    float ridgeN = valueNoise(vec2(sx * 2.2 + seed, 0.8 + uTime * 0.018));
    float topY = baseY + 0.065 * sin(sx * 2.1 + seed) + 0.095 * (ridgeN - 0.5);
    float d = p.y - topY;
    float band = (1.0 - smoothstep(-0.025, 0.04, d)) * smoothstep(-0.28, -0.02, d);
    float topRim = exp(-sq((d + 0.01) / 0.035));
    float swirl = 0.65 + 0.35 * sin(sx * 4.5 + ridgeN * 3.0 - uTime * 0.25);
    vec3 col = mix(uCloudTint * 0.9, uCloudLit * 1.35, clamp(topRim * 0.85 + 0.25 * swirl, 0.0, 1.0)) + uAccentLight * topRim * 0.35;
    return vec4(col, saturate(band * (0.42 + 0.45 * swirl) * dreamW));
}

vec2 evalRainRingsFast(vec2 uv, float footprint, float rainAmount) {
    if (rainAmount <= 0.04) return vec2(0.0);
    float detailFade = exp(-sq(footprint * 36.0)) * (1.0 - smoothstep(0.018, 0.075, footprint));
    if (detailFade <= 0.01) return vec2(0.0);

    vec2 slope = vec2(0.0);
    vec2 cellBase = floor(uv);
    vec2 fp = uv - cellBase;
    vec2 side = step(vec2(0.5), fp) * 2.0 - 1.0;
    for (int j = ZERO; j <= 1; j++) {
        for (int i = ZERO; i <= 1; i++) {
            vec2 id = cellBase + vec2(float(i), float(j)) * side;
            float tick = 0.62 * uTime + hash12(id + 9.7);
            vec2 event = id + floor(tick) * 13.37;
            float t = fract(tick);
            vec2 center = id + 0.20 + 0.60 * hash22(event + vec2(1.1, 7.8));
            vec2 delta = uv - center;
            float r = length(delta);
            float wave = r - 1.18 * t;
            float packet = exp(-sq((wave + 0.08) / (0.075 + 0.065 * t)));
            float life = smoothstep(0.0, 0.08, t) * (1.0 - smoothstep(0.50, 0.96, t));
            vec2 dir = (r > 1e-4) ? (delta / r) : vec2(0.0);
            float slopeMag = 0.11 * life * packet * cos((52.0 + 10.0 * hash12(event)) * wave + 18.0 * wave * wave);
            slope += dir * slopeMag;
        }
    }
    return clamp(slope * rainAmount * detailFade, vec2(-0.22), vec2(0.22));
}

void evalWaterBasinPlane(
    vec2 p, float px, vec3 rd, vec3 skyHorizonCol,
    inout vec3 col, inout vec3 outNormal, inout float outDepth,
    inout vec3 outKey, inout vec3 outFill, inout vec3 outSpec, inout float hitMask
) {
    float shoreY = HORIZON_Y - 0.075;
    float wetBlend = saturate(max(uWaterAlpha, max(uWeights[0] * 0.92, uWeights[4] * 0.85)));
    if (p.y >= shoreY || wetBlend <= 0.02) return;

    float dy = max(shoreY - p.y, 0.008);
    float shoreFade = smoothstep(0.0, 0.032, shoreY - p.y);
    float planeZ = 1.0 / (dy + 0.04);
    vec2 waterXZ = vec2(uWorldX * 0.015 + p.x * planeZ * 0.85, planeZ);
    float footprint = clamp(planeZ * px * 1.4, 0.002, 2.5);

    int waveCount = (uQuality <= 1) ? 3 : (uQuality == 2 ? 4 : 6);
    float ampScale = mix(0.20, 0.95, uWeights[3]) * (1.0 - uWeights[4] * 0.88);
    vec4 waves = vec4(0.0);
    for (int i = ZERO; i < 6; i++) {
        if (i >= waveCount) break;
        float fi = float(i);
        float ang = 0.55 + fi * 2.39996;
        float wl = 3.6 * pow(0.76, fi);
        float amp = 0.0085 * ampScale * pow(0.62, fi);
        waves += waterWaveD(waterXZ + vec2(fi * 1.4, fi * 0.9), uTime, vec2(cos(ang), sin(ang)), wl, amp, 2.5, footprint);
    }

    float nearRingW = (uQuality <= 2) ? 0.0 : uRainIntensity * 0.30 * (1.0 - smoothstep(2.2, 6.0, planeZ));
    vec2 rainSlope = (nearRingW > 0.01) ? evalRainRingsFast(waterXZ * 2.1, footprint, nearRingW) : vec2(0.0);
    vec3 wN = safeNormalize(vec3(-waves.y - rainSlope.x * 0.25, 1.0, -waves.z - rainSlope.y * 0.25));
    vec3 viewRay = safeNormalize(vec3(p.x, p.y - HORIZON_Y, -VIEW_FOCAL));
    float NoV = max(dot(wN, -viewRay), 0.01);

    vec3 reflDir = reflect(viewRay, wN);
    reflDir.y = max(reflDir.y, 0.012);
    vec3 envRefl = evalSkyGradientFast(reflDir);
    if (uAuroraAlpha > 0.03) {
        float aurBand = exp(-sq((reflDir.y - 0.34) / 0.18)) * (0.45 + 0.55 * sin(reflDir.x * 7.5 + uTime * 0.6 + sin(reflDir.x * 16.0)));
        envRefl += mix(vec3(0.08, 1.4, 0.62), vec3(0.85, 0.16, 0.45), smoothstep(0.25, 0.55, reflDir.y)) * aurBand * uAuroraAlpha * 0.65;
    }
    if (uSunElevation > -0.18) {
        float angS = acos(clamp(dot(reflDir, uSunDir), -1.0, 1.0));
        envRefl += uSunColor * (exp(-angS * 12.0) * 1.8 + exp(-angS * 55.0) * 8.0) * (1.0 - uRainIntensity * 0.82);
    }
    envRefl += uLightningFlash * vec3(0.7, 0.88, 1.2) * 0.65;
    envRefl = mix(envRefl, uFarMountain * 0.72, (1.0 - smoothstep(0.01, 0.16, reflDir.y)) * 0.45);

    float fres = fresnelDielectric(NoV, 1.0, 1.333);
    vec3 bodyT = beerTransmittance(vec3(0.45, 0.18, 0.14), 1.4 + 0.8 * clamp(dy * 4.0, 0.0, 1.0));
    vec3 bodyCol = mix(uWaterTint * 0.25, uWaterTint * 0.85, bodyT);

    vec3 glintDir = (uMoonAlpha > 0.45) ? safeNormalize(vec3(0.56, 0.40, -0.95)) : uSunDir;
    vec3 glintCol = (uMoonAlpha > 0.45) ? vec3(0.75, 0.88, 1.15) * uMoonAlpha : uSunColor * (1.0 - uRainIntensity * 0.85);
    float unresolved = smoothstep(0.018, 0.24, footprint);
    vec3 glint = min(specularGGX(wN, -viewRay, glintDir, mix(0.11, 0.30, unresolved), vec3(0.02)) * glintCol * 0.95, vec3(6.0));

    float streakN = 0.5 + 0.5 * valueNoise(waterXZ * vec2(0.32, 1.25) + vec2(uTime * 0.22, 0.0));
    float crestH = smoothstep(0.004, 0.019, waves.x) * smoothstep(0.46, 0.80, streakN);
    float lapFoam = smoothstep(0.40, 0.90, max(-waves.w, 0.0)) * smoothstep(0.56, 0.86, streakN);
    float foam = saturate(crestH * 0.22 + lapFoam * 0.12) * (1.0 - unresolved) * uWeights[3];
    vec3 waterCol = mix(mix(bodyCol, envRefl, fres) + glint, vec3(0.68, 0.78, 0.86), foam);

    if (uWeights[0] > 0.04) {
        float cellDiff = (uQuality <= 2)
            ? voronoiSeam2x2(waterXZ * 0.52, 0.82)
            : (voronoi(waterXZ * 0.52, 0.82).y - voronoi(waterXZ * 0.52, 0.82).x);
        float seam = exp(-cellDiff * 10.0) * (1.0 - smoothstep(0.15, 0.75, footprint));
        float dryPan = smoothstep(0.45, 0.82, valueNoise(waterXZ * 0.65 + vec2(4.2, 1.7)));
        vec3 saltCrust = mix(vec3(0.58, 0.50, 0.45), vec3(0.92, 0.88, 0.82), saturate(seam * 0.85 + 0.35));
        float brineMask = saturate(1.0 - dryPan * 0.45 - seam * 0.65);
        waterCol = mix(saltCrust * (uSunColor * 0.45 + uSkyHorizon * 0.55), waterCol, brineMask);
    }

    if (uWeights[4] > 0.06) {
        float crack1 = exp(-abs(waterXZ.y * 0.25 + 0.42 * waterXZ.x + 1.8 * sin(waterXZ.x * 0.22)) * 12.0);
        float crack2 = exp(-abs(waterXZ.x * 0.35 - 0.5 * waterXZ.y + 1.4 * cos(waterXZ.y * 0.3)) * 14.0);
        float cracks = saturate(crack1 + crack2) * (1.0 - unresolved);
        vec3 iceCol = mix(vec3(0.03, 0.075, 0.12), envRefl * 0.85, fres * 0.85) + vec3(0.52, 0.72, 0.86) * cracks * 0.65;
        waterCol = mix(waterCol, iceCol, uWeights[4]);
    }

    float horizonFog = exp(-dy * 14.0) * (0.42 + 0.52 * uFogAlpha) + uFogAlpha * 0.28;
    waterCol = mix(waterCol, skyHorizonCol, saturate(horizonFog));
    float waterAlphaBlend = saturate(wetBlend * shoreFade);

    col = mix(col, waterCol, waterAlphaBlend);
    outNormal = mix(outNormal, wN, waterAlphaBlend);
    outDepth = mix(outDepth, clamp(planeZ * 0.02, 0.08, 0.48), waterAlphaBlend);
    outKey = mix(outKey, glint, waterAlphaBlend);
    outFill = mix(outFill, bodyCol * (1.0 - fres), waterAlphaBlend);
    outSpec = mix(outSpec, envRefl * fres, waterAlphaBlend);
    hitMask = max(hitMask, waterAlphaBlend);
}

void main() {
    vec2 uv = clamp(gl_FragCoord.xy / max(uResolution, vec2(1.0)), 0.0, 1.0);
    vec4 sceneTap = texture(uSceneTex, uv);
    vec3 col = sceneTap.rgb;
    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    float px = 2.0 / max(uResolution.y, 1.0);
    float roadY;
    evalRoadSurfaceY(p.x, roadY);

    if (p.y < roadY - px * 2.0) {
        fragColor = vec4(max(col, vec3(0.0)), 1.0);
        return;
    }

    // Soften half-resolution volumetric cloud stippling without blurring stars/sun
    if (uQuality <= 2 && uDebugMode == 0 && sceneTap.a > 0.02 && p.y > HORIZON_Y - 0.14) {
        vec2 stepUv = vec2(1.15) / max(uResolution, vec2(1.0));
        vec3 cloudBlur = 0.25 * (
            texture(uSceneTex, uv + vec2(-stepUv.x, -stepUv.y)).rgb +
            texture(uSceneTex, uv + vec2( stepUv.x, -stepUv.y)).rgb +
            texture(uSceneTex, uv + vec2(-stepUv.x,  stepUv.y)).rgb +
            texture(uSceneTex, uv + vec2( stepUv.x,  stepUv.y)).rgb
        );
        float peakProtect = 1.0 - smoothstep(1.8, 3.6, max(col.r, max(col.g, col.b)));
        col = mix(col, cloudBlur, smoothstep(0.02, 0.28, sceneTap.a) * 0.72 * peakProtect);
    }

    vec3 rd = safeNormalize(vec3(p.x, p.y - HORIZON_Y, -VIEW_FOCAL));
    vec3 horizonMistCol = evalSkyGradientFast(safeNormalize(vec3(rd.x, max(rd.y, 0.03), rd.z)));
    vec3 outNormal = vec3(0.0, 1.0, 0.0);
    float outDepth = 1.0;
    vec3 outKey = vec3(0.0), outFill = vec3(0.0), outSpec = vec3(0.0);
    float hitMask = 0.0;

    shadeMountainRange(p, HORIZON_Y - 0.05, 0.08, 74.0, 0.0021, 1.3, uFarMountain, 0.42, horizonMistCol, px, col, outNormal, outDepth, outKey, outFill, outSpec, hitMask, 0.85);
    evalFarLandmarks(p, px, horizonMistCol, col, outDepth, outSpec, hitMask);

    vec4 cloudseaMid = evalCloudseaInversion(p, HORIZON_Y - 0.16, 0.24, 2.3);
    col = mix(col, cloudseaMid.rgb, cloudseaMid.a);
    hitMask = max(hitMask, cloudseaMid.a);

    shadeMountainRange(p, HORIZON_Y - 0.13, 0.18, 56.0, 0.0034, 2.7, uMidMountain, 0.26, horizonMistCol, px, col, outNormal, outDepth, outKey, outFill, outSpec, hitMask, 0.68);
    shadeMountainRange(p, HORIZON_Y - 0.22, 0.34, 38.0, 0.0052, 4.1, uNearHill, 0.14, horizonMistCol, px, col, outNormal, outDepth, outKey, outFill, outSpec, hitMask, 0.52);

    evalWaterBasinPlane(p, px, rd, horizonMistCol, col, outNormal, outDepth, outKey, outFill, outSpec, hitMask);

    vec4 cloudseaFore = evalCloudseaInversion(p, -0.58, 0.38, 7.1);
    col = mix(col, cloudseaFore.rgb, cloudseaFore.a * 0.72);
    hitMask = max(hitMask, cloudseaFore.a * 0.72);

    if (uDebugMode == 1 && hitMask > 0.05) {
        col = mix(col, debugNormal(outNormal), hitMask);
    } else if (uDebugMode == 2 && hitMask > 0.05) {
        col = mix(col, vec3(clamp(outDepth, 0.0, 1.0)), hitMask);
    } else if (uDebugMode == 3 && hitMask > 0.05) {
        col = mix(col, vec3(luminance(outKey), luminance(outFill), luminance(outSpec)), hitMask);
    }
    fragColor = vec4(max(col, vec3(0.0)), 1.0);
}

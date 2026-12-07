// ============================================================================
// Pelican & Spokes — Pass 2B: 3D SDF Articulated Pelican & Billowing Scarf
// Reads Bicycle color & hit depth from uBikeTex; outputs merged Hero color & alpha.
// ============================================================================

uniform sampler2D uBikeTex;
layout(location = 0) out vec4 fragColor;

const float MAT_FEATHER_BODY  = 10.0;
const float MAT_FEATHER_TIP   = 11.0;
const float MAT_BEAK_UPPER    = 12.0;
const float MAT_POUCH         = 13.0;
const float MAT_EYE_PATCH     = 14.0;
const float MAT_EYE_IRIS      = 15.0;
const float MAT_LEG_ORANGE    = 16.0;
const float MAT_SCARF_RED     = 17.0;
const float MAT_SCARF_GOLD    = 18.0;

const float HERO_CAM_Z_VIEW   = 2.85;
const vec2  HERO_CAM_ORIGIN_P = vec2(0.10, 0.05);

vec3 gBoxCenter, gBoxHalf, gScarfCenter, gScarfHalf;
vec3 gNeckP0, gNeckCA, gNeckM, gNeckCB, gNeckP3;
mat2 gTorsoRot, gHeadRot, gBeakRot;
vec3 gNearHip, gFarHip, gTailBase, gTailTip, gCrestRoot, gCrestTip, gNearShoulder, gFarShoulder;

vec3 safeNormalize(vec3 v) {
    return v * inversesqrt(max(dot(v, v), 1e-10));
}

float sdSegment3(vec3 p, vec3 a, vec3 b, out float uOut) {
    vec3 pa = p - a;
    vec3 ba = b - a;
    uOut = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-8), 0.0, 1.0);
    return length(pa - ba * uOut);
}

float sdBez3Fast(vec3 p, vec3 a, vec3 b, vec3 c) {
    vec3 m = 0.25 * a + 0.5 * b + 0.25 * c;
    return min(sdCapsule(p, a, m, 0.0), sdCapsule(p, m, c, 0.0));
}

void preparePelicanCache() {
    vec3 p0 = vec3(uNeckBez01.xy, 0.0), p1 = vec3(uNeckBez01.zw, 0.0);
    vec3 p2 = vec3(uNeckBez23.xy, 0.0), p3 = vec3(uNeckBez23.zw, 0.0);
    vec3 q25 = 0.421875 * p0 + 0.421875 * p1 + 0.140625 * p2 + 0.015625 * p3;
    vec3 q75 = 0.015625 * p0 + 0.140625 * p1 + 0.421875 * p2 + 0.421875 * p3;
    gNeckP0 = p0;
    gNeckM  = 0.125 * p0 + 0.375 * p1 + 0.375 * p2 + 0.125 * p3;
    gNeckCA = 2.0 * q25 - 0.5 * (p0 + gNeckM);
    gNeckCB = 2.0 * q75 - 0.5 * (gNeckM + p3);
    gNeckP3 = p3;

    gTorsoRot = rot2(-uTorsoData.z);
    gHeadRot  = rot2(-uHeadData.z);
    gBeakRot  = rot2(-uBeakData.z);

    gNearHip = vec3(uPelvisPos.x - 0.01, uPelvisPos.y - 0.02,  0.06);
    gFarHip  = vec3(uPelvisPos.x + 0.02, uPelvisPos.y - 0.01, -0.06);
    gTailBase = vec3(uPelvisPos.x - 0.10, uPelvisPos.y + 0.08, 0.0);
    gTailTip  = vec3(uPelvisPos.x - 0.34, uPelvisPos.y + 0.06 - uPouchEye.w, 0.0);

    vec2 headAnchor = uNeckBez23.zw;
    gCrestRoot = vec3(headAnchor.x - 0.06, headAnchor.y + 0.07, 0.0);
    gCrestTip  = vec3(headAnchor.x - 0.20, headAnchor.y + 0.07 - uHeadData.w, 0.0);

    gNearShoulder = vec3(uPelvisPos.x + 0.06, uPelvisPos.y + 0.12,  0.13);
    gFarShoulder  = vec3(uPelvisPos.x + 0.10, uPelvisPos.y + 0.14, -0.13);

    vec3 sMin = uScarfNodes[0], sMax = uScarfNodes[0];
    for (int i = 1 + ZERO; i < 11; i++) {
        sMin = min(sMin, uScarfNodes[i]);
        sMax = max(sMax, uScarfNodes[i]);
    }
    sMin -= vec3(0.095, 0.095, 0.11);
    sMax += vec3(0.095, 0.095, 0.11);
    gScarfCenter = 0.5 * (sMin + sMax);
    gScarfHalf   = 0.5 * (sMax - sMin);

    float beakTipX = uBeakData.x + cos(uBeakData.z) * 0.385;
    vec3 hMin = min(vec3(-0.66, 0.08, -0.26), sMin);
    vec3 hMax = max(vec3(max(0.55, beakTipX + 0.05), max(1.18, uHeadData.y + 0.18), 0.26), sMax);
    gBoxCenter = 0.5 * (hMin + hMax);
    gBoxHalf   = 0.5 * (hMax - hMin);
}

vec2 mapPelicanScarf(vec3 p) {
    vec2 res = vec2(1e5, MAT_FEATHER_BODY);

    float dBirdBox = sdBox(p - vec3(uTorsoData.x + 0.14, uTorsoData.y + 0.08, 0.0), vec3(0.66, 0.62, 0.24));
    if (dBirdBox < res.x) {
        vec3 pTorso = p - vec3(uTorsoData.xy, 0.0);
        pTorso.xy = gTorsoRot * pTorso.xy;
        float dTorso = sdEllipsoid(pTorso, vec3(0.225, 0.165, 0.145)) * 0.82;

        float tailU;
        float dTail = min(
            sdSegment3(p, gTailBase, gTailTip, tailU) - mix(0.048, 0.012, tailU),
            sdSegment3(vec3(p.x, p.y, abs(p.z)), vec3(gTailBase.x, gTailBase.y, 0.015), vec3(gTailTip.x + 0.02, gTailTip.y + 0.01, 0.040), tailU) - mix(0.036, 0.010, tailU)
        );
        float dNeck = min(sdBez3Fast(p, gNeckP0, gNeckCA, gNeckM), sdBez3Fast(p, gNeckM, gNeckCB, gNeckP3)) - 0.065;

        vec3 pHead = p - vec3(uHeadData.xy, 0.0);
        pHead.xy = gHeadRot * pHead.xy;
        float dHead = sdEllipsoid(pHead, vec3(0.112, 0.096, 0.092)) * 0.85;

        float crestU;
        float dCrest = min(
            sdSegment3(p, gCrestRoot, gCrestTip, crestU) - mix(0.024, 0.005, crestU),
            sdSegment3(p, gCrestRoot + vec3(0.01, -0.025, 0.0), gCrestTip + vec3(0.03, -0.035, 0.0), crestU) - mix(0.018, 0.004, crestU)
        );

        float dPlumage = sminCubic(dTorso, dTail, 0.055);
        dPlumage = sminCubic(dPlumage, dNeck, 0.050);
        dPlumage = sminCubic(dPlumage, dHead, 0.042);
        dPlumage = sminCubic(dPlumage, dCrest, 0.024);
        res = vec2(dPlumage, MAT_FEATHER_BODY + 0.85 * saturate(0.5 - 0.5 * (pTorso.y / 0.165)));

        for (int w = ZERO; w < 2; w++) {
            vec3 sh = (w == 0) ? gNearShoulder : gFarShoulder;
            vec4 wData = (w == 0) ? uNearWing : uFarWing;
            vec3 el = vec3(wData.xy, (w == 0) ? 0.15 : -0.14);
            vec3 tp = vec3(wData.zw, (w == 0) ? 0.12 : -0.12);
            if (length(p - 0.5 * (sh + tp)) - 0.28 < res.x) {
                float u1, u2;
                float dUpper = sdSegment3(p, sh, el, u1);
                float dFore  = sdSegment3(p, el, tp, u2);
                vec3 pw1 = p - mix(sh, el, u1);
                vec3 pw2 = p - mix(el, tp, u2);
                float w1 = (length(vec3(pw1.x * 0.7, (pw1.y + 0.015) / mix(0.058, 0.048, u1) * 0.045, pw1.z / mix(0.024, 0.018, u1) * 0.045)) - 0.045) * 0.55;
                float w2 = (length(vec3(pw2.x * 0.7, (pw2.y + 0.010) / mix(0.048, 0.016, u2) * 0.045, pw2.z / mix(0.018, 0.008, u2) * 0.045)) - 0.045) * 0.55;
                float dWing = min(sminCubic(w1, w2, 0.032), min(dUpper - 0.022, dFore - mix(0.022, 0.009, u2)));
                float tipBlend = smoothstep(0.62, 0.86, u2) * (1.0 - smoothstep(-0.014, 0.006, pw2.y));
                float wMat = (tipBlend > 0.5) ? MAT_FEATHER_TIP : (MAT_FEATHER_BODY + 0.25 + 0.45 * tipBlend);
                if (dWing < res.x) res = vec2(dWing, wMat);
            }
        }

        vec3 pBeak = p - vec3(uBeakData.xy, 0.0);
        if (length(pBeak - vec3(0.18, -0.02, 0.0)) - 0.26 < res.x) {
            pBeak.xy = gBeakRot * pBeak.xy;
            float tB = clamp(pBeak.x / 0.375, 0.0, 1.0);
            float culmenY = 0.011 * sin(tB * PI) - 0.015 * tB * tB;
            float rUpper = mix(0.029, 0.0085, pow(max(tB, 1e-5), 0.78));
            float dUpper = sdCapsule(vec3(pBeak.x, pBeak.y - culmenY, pBeak.z), vec3(-0.015, 0.004, 0.0), vec3(0.365, 0.0, 0.0), rUpper);
            dUpper = smin(dUpper, sdCapsule(pBeak, vec3(0.354, -0.002, 0.0), vec3(0.374, -0.022, 0.0), 0.0075), 0.009);
            dUpper = smax(dUpper, -(pBeak.y + 0.006 - 0.010 * tB), 0.005);
            if (dUpper < res.x) res = vec2(dUpper * 0.85, MAT_BEAK_UPPER + 0.90 * tB);

            float jawOpen = uBeakData.w;
            float pouchDepth = max(uPouchEye.x, 0.06);
            float pouchSpan = clamp(pBeak.x / 0.35, 0.0, 1.0);
            float pouchDrop = (pouchDepth * 0.86) * sin(pow(max(pouchSpan, 1e-5), 0.72) * PI);
            float dBag = sdEllipsoid(pBeak - vec3(0.145, -0.014 - pouchDrop * 0.45 - jawOpen * 0.07, 0.0),
                                     vec3(0.185, max(pouchDepth * 0.44, 0.03), 0.038)) * 0.78;
            float dRim = sdCapsule(pBeak, vec3(-0.01, -0.010, 0.0), vec3(0.358, -0.014 - jawOpen * 0.16, 0.0), mix(0.015, 0.008, pouchSpan));
            float dPouch = smax(sminCubic(dBag, dRim, 0.028), pBeak.y - (-0.003 - jawOpen * 0.08), 0.007);
            if (dPouch < res.x) res = vec2(dPouch, MAT_POUCH + 0.90 * saturate(-pBeak.y / max(pouchDepth, 0.05)));
        }

        vec3 pEyeSym = vec3(p.x, p.y, abs(p.z)) - vec3(uEyePos.xy, abs(uEyePos.z));
        if (length(pEyeSym) - 0.045 < res.x) {
            float dPatch = sdEllipsoid(pEyeSym, vec3(0.038, 0.030, 0.018)) * 0.85;
            if (dPatch < res.x) res = vec2(dPatch, MAT_EYE_PATCH);
            float dGlobe = sdSphere(pEyeSym - vec3(0.003, 0.0, 0.007), max(uEyePos.w, 0.022));
            if (dGlobe < res.x) res = vec2(dGlobe, MAT_EYE_IRIS);
        }

        for (int l = ZERO; l < 2; l++) {
            vec3 hip = (l == 0) ? gNearHip : gFarHip;
            vec4 legD = (l == 0) ? uNearLeg : uFarLeg;
            vec3 knee = vec3(legD.xy, (l == 0) ? 0.065 : -0.065);
            vec3 foot = vec3(legD.zw, (l == 0) ? 0.075 : -0.075);
            if (length(p - 0.5 * (hip + foot)) - 0.40 < res.x) {
                float dDrum = sdCapsule(p, hip, mix(hip, knee, 0.38), 0.036);
                if (dDrum < res.x) res = vec2(dDrum, MAT_FEATHER_BODY + 0.15);
                vec3 pf = p - foot;
                float dLeg = min(sdCapsule(p, hip, knee, 0.017), sdCapsule(p, knee, foot, 0.0155));
                float dWeb = min(sdCapsule(pf, vec3(-0.032, 0.006, 0.0), vec3(0.088, 0.002, 0.0), 0.011),
                                 sdEllipsoid(pf - vec3(0.030, 0.003, 0.0), vec3(0.058, 0.011, 0.026)) * 0.85);
                float dOrange = min(dLeg, dWeb);
                if (dOrange < res.x) res = vec2(dOrange, MAT_LEG_ORANGE + 0.5 * float(l));
            }
        }
    }

    float dScarfBox = sdBox(p - gScarfCenter, gScarfHalf);
    if (dScarfBox < res.x) {
        vec3 pCol = p - vec3(uScarfNodes[0].xy, 0.0);
        pCol.xy = rot2(0.18) * pCol.xy;
        float dMin = sdTorus(pCol, vec2(0.064, 0.024));
        float sBest = 0.02;
        for (int i = ZERO; i < 5; i++) {
            int i0 = i * 2;
            vec3 a = uScarfNodes[i0], b = uScarfNodes[i0 + 1], c = uScarfNodes[i0 + 2];
            vec3 ctrl = 2.0 * b - 0.5 * (a + c);
            float sSeg = (float(i) + 0.5) * 0.2;
            float rad = mix(0.021, 0.014, sSeg) + sin(sSeg * 11.0 - uTime * (3.5 + uPaceNorm * 3.0)) * 0.0015 * smoothstep(0.15, 0.9, sSeg);
            float dRib = (sdBez3Fast(p, a, ctrl, c) - rad) * 0.90;
            if (dRib < dMin) {
                dMin = dRib;
                float lenAC = max(length(c - a), 1e-4);
                sBest = (float(i) + clamp(dot(p - a, c - a) / (lenAC * lenAC), 0.0, 1.0)) * 0.2;
            }
        }
        if (dMin < res.x) {
            res = vec2(dMin, (sBest > 0.72) ? (MAT_SCARF_GOLD + 0.9 * sBest) : (MAT_SCARF_RED + 0.9 * sBest));
        }
    }

    return res;
}

vec3 calcPelicanNormal(vec3 p, float eps) {
    vec3 n = vec3(0.0);
    for (int i = ZERO; i < 4; i++) {
        vec3 e = 0.5773 * (2.0 * vec3(float(((i + 3) >> 1) & 1), float((i >> 1) & 1), float(i & 1)) - 1.0);
        n += e * mapPelicanScarf(p + e * eps).x;
    }
    return safeNormalize(n);
}

vec3 tracePelican(vec3 ro, vec3 rd, float tMin, float tMax, int maxSteps) {
    float t = tMin;
    for (int i = ZERO; i < 100; i++) {
        if (i >= maxSteps) break;
        vec2 h = mapPelicanScarf(ro + rd * t);
        if (h.x < max(0.0003 * t, 0.0005)) {
            return vec3(t + min(h.x, 0.0) * 0.5, h.y, float(i + 1));
        }
        t += h.x * 0.92;
        if (t > tMax) break;
    }
    return vec3(-1.0, -1.0, float(maxSteps));
}

vec2 wrinkleProfile(float u, float a) {
    float v = abs(u);
    float sg = (u < 0.0) ? -1.0 : 1.0;
    if (v >= a) {
        float k = PI / max(0.5 - a, 1e-3);
        float x = (v - a) * k;
        return vec2(0.5 + 0.5 * cos(x), -0.5 * k * sin(x) * sg);
    }
    float d = (a * a) / max((0.5 - a) * (0.5 - a), 1e-4);
    float k = PI / max(a, 1e-4);
    float x = (a - v) * k;
    return vec2(1.0 - 0.5 * d * (1.0 - cos(x)), 0.5 * d * k * sin(x) * sg);
}

vec2 featherSheen(vec3 T, vec3 n, vec3 L, vec3 V, float lod) {
    vec3 H = safeNormalize(L + V);
    float ndl = max(dot(n, L), 0.0);
    vec3 Tp = safeNormalize(T - n * dot(T, n));
    vec3 B = safeNormalize(cross(n, Tp));
    float th = dot(Tp, H), tb = dot(B, H);
    return vec2(pow(sqrt(max(1.0 - th * th, 0.0)), mix(36.0, 82.0, lod)),
                pow(sqrt(max(1.0 - tb * tb, 0.0)), mix(8.0, 22.0, lod))) * ndl;
}

vec3 shadePelicanHit(vec3 p, vec3 n, vec3 v, float rawMat, float footprint,
                     out vec3 outKey, out vec3 outFill, out vec3 outSpec) {
    float matId = floor(rawMat);
    float aux = fract(rawMat) / 0.99;

    float dayMix = smoothstep(-0.22, 0.08, uSunElevation);
    vec3 keyDir = safeNormalize(mix(vec3(0.45, 0.68, 0.58), vec3(uSunDir.x, max(uSunDir.y, 0.12), -uSunDir.z * 0.6 + 0.45), dayMix));
    vec3 sunRad = uSunColor * mix(0.35, 1.55, clamp(uSunElevation + 0.2, 0.0, 1.0)) * (1.0 - 0.65 * uRainIntensity);
    vec3 moonRad = vec3(0.42, 0.56, 0.82) * (0.35 + 0.65 * uMoonAlpha) + vec3(0.24, 0.72, 0.58) * (0.38 * uAuroraAlpha);
    vec3 keyCol = mix(moonRad, sunRad, dayMix);

    float sha = 0.52 + 0.48 * max(dot(n, keyDir), 0.0);
    float ao = 0.55 + 0.45 * clamp(n.y * 0.5 + 0.5, 0.0, 1.0);
    vec3 skyFillCol = mix(uSkyMid, uSkyTop, 0.45) * (0.55 + 0.45 * dayMix) + uAccentLight * (0.12 * uAmbientWarmth);
    vec3 gndBounceCol = mix(uRoadTop * 0.55, uWaterTint * 0.50, uWaterAlpha * 0.55) + vec3(0.03, 0.035, 0.05);
    float rimFres = rimLight(n, v, 3.0);
    vec3 rimCol = mix(uAccentLight * 0.85, uSunColor * 0.75, dayMix * 0.5) * (0.35 + 0.65 * uAmbientWarmth + 0.5 * uHeadlampData.z);

    vec3 albedo = vec3(0.8);
    float rough = 0.55, metal = 0.0;
    vec3 specExtra = vec3(0.0), sssExtra = vec3(0.0);
    vec3 nShade = n;

    if (matId == MAT_FEATHER_BODY || matId == MAT_FEATHER_TIP) {
        float featherRim = smoothstep(0.35, 0.85, valueNoise(p.xy * 26.0 + vec2(0.0, p.z * 14.0)));
        albedo = (matId == MAT_FEATHER_TIP)
            ? mix(vec3(0.32, 0.35, 0.42), vec3(0.42, 0.45, 0.52), featherRim * 0.4)
            : mix(vec3(0.88, 0.83, 0.76), vec3(0.56, 0.59, 0.66), aux * 0.48 + featherRim * 0.08);
        rough = 0.62;
        vec2 sheen = featherSheen(safeNormalize(vec3(-0.92, -0.35, 0.12)), n, keyDir, v, 1.0 - smoothstep(0.004, 0.020, footprint));
        specExtra += mix(vec3(1.0, 0.95, 0.88), keyCol, 0.45) * (sheen.x * 0.16 + sheen.y * 0.08) * sha;
        sssExtra += albedo * keyCol * wrapDiffuse(n, keyDir, 0.42) * 0.25 * (0.4 + 0.6 * sha);
    } else if (matId == MAT_BEAK_UPPER) {
        albedo = mixOklab(vec3(0.88, 0.54, 0.10), vec3(0.68, 0.09, 0.06), smoothstep(0.68, 0.96, aux));
        rough = 0.28;
    } else if (matId == MAT_POUCH) {
        vec3 pBeak = p - vec3(uBeakData.xy, 0.0);
        pBeak.xy = gBeakRot * pBeak.xy;
        float pleat = sin(pBeak.x * 85.0 + sin(pBeak.y * 40.0) * 1.4);
        nShade = safeNormalize(n + vec3(pleat * 0.07, 0.0, 0.0));
        albedo = mix(vec3(0.84, 0.24, 0.065), vec3(0.62, 0.10, 0.045), aux * 0.85 + (0.5 - 0.5 * pleat) * 0.12);
        rough = 0.38;
        float sss = translucency(nShade, v, keyDir, 0.35, 2.8, 0.28);
        sssExtra += vec3(0.95, 0.32, 0.08) * keyCol * sss * 0.85;
    } else if (matId == MAT_EYE_PATCH) {
        albedo = vec3(0.90, 0.62, 0.18); rough = 0.45;
    } else if (matId == MAT_EYE_IRIS) {
        vec3 pe = vec3(p.x, p.y, abs(p.z)) - vec3(uEyePos.xy, abs(uEyePos.z));
        float rEye = max(uEyePos.w, 0.022);
        float lidOpen = (1.0 - uPouchEye.y) * mix(0.55, 1.0, uPouchEye.z);
        if (abs(pe.y) - rEye * lidOpen * 0.88 > 0.0) {
            albedo = vec3(0.84, 0.78, 0.68); rough = 0.65;
        } else {
            float isPupil = 1.0 - smoothstep(rEye * 0.38, rEye * 0.50, length(pe.xy - vec2(0.004, 0.0)));
            albedo = mix(vec3(0.18, 0.11, 0.04), vec3(0.014, 0.016, 0.022), isPupil);
            rough = 0.06;
            specExtra += vec3(2.8) * pow(max(dot(reflect(-v, n), safeNormalize(vec3(0.35, 0.65, 0.70))), 0.0), 64.0);
        }
    } else if (matId == MAT_LEG_ORANGE) {
        albedo = mix(vec3(0.86, 0.31, 0.045), vec3(0.62, 0.21, 0.032), step(0.25, aux));
        rough = 0.44;
    } else if (matId == MAT_SCARF_RED || matId == MAT_SCARF_GOLD) {
        vec2 wp = wrinkleProfile(fract(aux * 16.0 - uTime * (2.6 + uPaceNorm * 3.0)) - 0.5, 0.16);
        nShade = safeNormalize(n + vec3(wp.y * 0.055, wp.y * 0.045, wp.y * 0.035));
        albedo = ((matId == MAT_SCARF_GOLD) ? vec3(0.90, 0.56, 0.11) : vec3(0.66, 0.048, 0.036)) * mix(0.72, 1.0, wp.x);
        rough = 0.72;
        sssExtra += albedo * keyCol * wrapDiffuse(nShade, keyDir, 0.5) * 0.22;
    }

    vec3 directKey = shadePBR(nShade, v, keyDir, albedo, rough, metal) * keyCol * sha;
    vec3 fillHemi = albedo * hemisphereLight(nShade, skyFillCol, gndBounceCol) * ao;
    vec3 rimGlow = rimCol * rimFres * 0.38;

    outKey  = directKey + sssExtra + uLightningFlash * albedo * 0.85;
    outFill = fillHemi;
    outSpec = specExtra + rimGlow;
    return outKey + outFill + outSpec;
}

void main() {
    preparePelicanCache();
    vec4 bikeSample = texelFetch(uBikeTex, ivec2(gl_FragCoord.xy), 0);
    bool bikeHit = bikeSample.a > 0.002;
    float bikeDepth = bikeSample.a * 6.0;

    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    float hScale = (uHeroScale > 1e-4) ? uHeroScale : 0.328;
    vec3 roP = vec3((HERO_CAM_ORIGIN_P - uHeroOrigin) / hScale, HERO_CAM_Z_VIEW / hScale);
    vec3 hit0P = vec3((p - uHeroOrigin) / hScale, 0.0);
    vec3 rdP = safeNormalize(hit0P - roP);
    mat2 invP = rot2(-uHeroPitch);
    vec3 ro = vec3(invP * roP.xy, roP.z);
    vec3 rd = vec3(invP * rdP.xy, rdP.z);

    vec2 hitBox = iBox(ro - gBoxCenter, rd, gBoxHalf);
    if (hitBox.y <= 0.0) {
        fragColor = bikeHit ? vec4(bikeSample.rgb, 1.0) : vec4(0.0);
        return;
    }

    int steps = (uQuality == 1) ? 32 : ((uQuality == 2) ? 48 : 68);
    vec3 hit = tracePelican(ro, rd, max(hitBox.x, 0.05), hitBox.y, steps);
    bool pelHit = hit.x > 0.0;

    if (!pelHit) {
        fragColor = bikeHit ? vec4(bikeSample.rgb, 1.0) : vec4(0.0);
        return;
    }
    if (bikeHit && bikeDepth < hit.x) {
        fragColor = vec4(bikeSample.rgb, 1.0);
        return;
    }

    vec3 pHit = ro + rd * hit.x;
    vec3 nHit = calcPelicanNormal(pHit, clamp(0.0003 * hit.x, 0.0007, 0.0025));
    float footprint = (2.0 * hit.x) / (max(uResolution.y, 1.0) * HERO_CAM_Z_VIEW);

    vec3 k, f, s;
    vec3 col = shadePelicanHit(pHit, nHit, -rd, hit.y, footprint, k, f, s);
    if (uDebugMode == 1) col = debugNormal(nHit);
    else if (uDebugMode == 2) col = debugHeat(saturate((hit.x - hitBox.x) / max(hitBox.y - hitBox.x, 0.15)));
    else if (uDebugMode == 3) col = vec3(luminance(k), luminance(f), luminance(s));
    else if (uDebugMode == 4) col = debugHeat(saturate(hit.z / float(steps)));

    fragColor = vec4(max(col, vec3(0.0)), 1.0);
}

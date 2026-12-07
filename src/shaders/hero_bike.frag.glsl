// ============================================================================
// Pelican & Spokes — Pass 2A: 3D SDF Vintage Bicycle
// Concatenated after common.glsl + lib.glsl by WebGLFilmRenderer.
// Outputs linear HDR color in .rgb and ray hit distance in .a (0.0 on miss).
// ============================================================================

layout(location = 0) out vec4 fragColor;

const float MAT_TIRE          = 1.0;
const float MAT_RIM_ALU       = 2.0;
const float MAT_SPOKE         = 3.0;
const float MAT_FRAME_ENAMEL  = 4.0;
const float MAT_BRASS         = 5.0;
const float MAT_LEATHER       = 6.0;
const float MAT_WICKER        = 7.0;
const float MAT_FISH          = 8.0;
const float MAT_HEADLAMP_LENS = 9.0;

const float HERO_CAM_Z_VIEW   = 2.85;
const vec2  HERO_CAM_ORIGIN_P = vec2(0.10, 0.05);

vec3 gBBPos, gSeatCluster, gHeadTubeBot, gHeadTubeTop, gSeatPostTop, gStemTop;
vec3 gNearPedal, gFarPedal;
mat2 gWheelRot, gFenderRot;
float gBob;

vec3 safeNormalize(vec3 v) {
    return v * inversesqrt(max(dot(v, v), 1e-10));
}

float safeAtan(float y, float x) {
    return (abs(x) + abs(y) > 1e-7) ? atan(y, x) : 0.0;
}

float sdBez3Fast(vec3 p, vec3 a, vec3 b, vec3 c) {
    vec3 m = 0.25 * a + 0.5 * b + 0.25 * c;
    return min(sdCapsule(p, a, m, 0.0), sdCapsule(p, m, c, 0.0));
}

void prepareBikeCache() {
    gBob = uHeroBob;
    float bob35 = gBob * 0.35;
    float bob30 = gBob * 0.30;
    float bob25 = gBob * 0.25;

    gBBPos       = vec3(-0.04, 0.22 - bob25, 0.0);
    gSeatCluster = vec3(-0.20, 0.56 - bob35, 0.0);
    gHeadTubeBot = vec3( 0.26, 0.54 - bob30, 0.0);
    gHeadTubeTop = vec3( 0.22, 0.68 - bob30, 0.0);
    gSeatPostTop = vec3(-0.225, 0.62 - bob35, 0.0);
    gStemTop     = vec3( 0.195, 0.75 - bob30, 0.0);

    float ca = cos(uCrankAngle);
    float sa = sin(uCrankAngle);
    const float crankR = 0.125;
    gNearPedal = vec3(gBBPos.x + ca * crankR, gBBPos.y - sa * crankR,  0.08);
    gFarPedal  = vec3(gBBPos.x - ca * crankR, gBBPos.y + sa * crankR, -0.08);

    gWheelRot  = rot2(uWheelAngle);
    gFenderRot = rot2(0.03);
}

vec2 mapWheelAssembly(vec3 pw) {
    vec2 res = vec2(sdTorus(pw.xzy, vec2(0.221, 0.019)), MAT_TIRE);

    float dRim = sdTorus(pw.xzy, vec2(0.200, 0.010));
    if (dRim < res.x) res = vec2(dRim, MAT_RIM_ALU);

    float dHub = min(sdCylinder(pw.xzy, 0.024, 0.028), sdCylinder(pw.xzy, 0.032, 0.012));
    if (dHub < res.x) res = vec2(dHub, MAT_BRASS);

    vec2 sp = domPolar(gWheelRot * pw.xy, 12.0);
    float dSpoke = sdCapsule(vec3(sp.x, sp.y, abs(pw.z) - 0.007), vec3(0.024, 0.0, 0.0), vec3(0.198, 0.0, 0.0), 0.0032);
    if (dSpoke < res.x) res = vec2(dSpoke, MAT_SPOKE);

    vec3 pf = vec3(gFenderRot * pw.xy, pw.z);
    float dFender = max(sdCappedTorus(pf, vec2(0.976, 0.218), 0.264, 0.0085), abs(pw.z) - 0.022);
    if (dFender < res.x) res = vec2(dFender, MAT_FRAME_ENAMEL + 0.15);

    return res;
}

vec2 mapBike(vec3 p) {
    vec2 res = vec2(1e5, MAT_FRAME_ENAMEL);
    float bob30 = gBob * 0.30;
    float bob35 = gBob * 0.35;

    float dRearBound = length(p - vec3(-0.36, 0.24, 0.0)) - 0.285;
    if (dRearBound < res.x) {
        vec2 wR = mapWheelAssembly(p - vec3(-0.36, 0.24, 0.0));
        if (wR.x < res.x) res = wR;
    }
    float dFrontBound = length(p - vec3(0.36, 0.24, 0.0)) - 0.285;
    if (dFrontBound < res.x) {
        vec2 wF = mapWheelAssembly(p - vec3(0.36, 0.24, 0.0));
        if (wF.x < res.x) res = wF;
    }

    float dFrameBox = sdBox(p - vec3(0.0, 0.46, 0.0), vec3(0.42, 0.32, 0.16));
    if (dFrameBox < res.x) {
        vec3 ps = vec3(p.x, p.y, abs(p.z));
        float dStay = min(
            sdCapsule(ps, vec3(-0.36, 0.24, 0.030), vec3(gBBPos.x, gBBPos.y, 0.018), 0.0085),
            sdCapsule(ps, vec3(-0.36, 0.24, 0.030), vec3(gSeatCluster.x, gSeatCluster.y, 0.016), 0.0075)
        );
        float dSeatTube = sdCapsule(p, gBBPos, gSeatCluster, 0.0145);
        float dDownTube = sdCapsule(p, gBBPos, gHeadTubeBot, 0.0155);
        float dTopTube  = sdCapsule(p, gSeatCluster, gHeadTubeTop - vec3(0.0, 0.02, 0.0), 0.0135);
        float dHeadTube = sdCapsule(p, gHeadTubeBot, gHeadTubeTop, 0.0185);
        float dFork     = sdBez3Fast(ps, vec3(gHeadTubeBot.x, gHeadTubeBot.y, 0.015),
                                     vec3(0.295, 0.39 - bob30 * 0.5, 0.026),
                                     vec3(0.36, 0.24, 0.030)) - 0.0095;

        float dFrame = smin(dSeatTube, dDownTube, 0.010);
        dFrame = smin(dFrame, dTopTube, 0.010);
        dFrame = smin(dFrame, dHeadTube, 0.010);
        dFrame = smin(dFrame, dStay, 0.008);
        dFrame = smin(dFrame, dFork, 0.009);
        if (dFrame < res.x) {
            float lug = 1.0 - smoothstep(0.01, 0.06, min(length(p - gHeadTubeTop), length(p - gSeatCluster)));
            res = vec2(dFrame, MAT_FRAME_ENAMEL + 0.85 * lug);
        }

        float dPost = sdCapsule(p, gSeatCluster, gSeatPostTop, 0.010);
        float dStem = sdCapsule(p, gHeadTubeTop, gStemTop, 0.011);
        float dBar  = sdBez3Fast(ps, gStemTop,
                                 vec3(0.185, 0.755 - bob30, 0.085),
                                 vec3(0.11,  0.72  - bob30, 0.12)) - 0.0095;
        float dChainring = sdCylinder((p - vec3(gBBPos.x, gBBPos.y, 0.024)).xzy, 0.005, 0.070);
        float dCrankArms = min(
            sdCapsule(p, vec3(gBBPos.xy,  0.034), vec3(gNearPedal.xy,  0.056), 0.0085),
            sdCapsule(p, vec3(gBBPos.xy, -0.034), vec3(gFarPedal.xy,  -0.056), 0.0085)
        );
        float dAlu = min(min(dPost, dStem), min(dBar, min(dChainring, dCrankArms)));
        if (dAlu < res.x) res = vec2(dAlu, MAT_RIM_ALU);

        float dGrips = sdCapsule(ps, vec3(0.135, 0.728 - bob30, 0.106), vec3(0.102, 0.718 - bob30, 0.124), 0.014);
        float dPedals = min(
            sdRoundBox(p - gNearPedal, vec3(0.034, 0.009, 0.024), 0.003),
            sdRoundBox(p - gFarPedal,  vec3(0.034, 0.009, 0.024), 0.003)
        );
        vec3 pSad = p - vec3(-0.245, 0.625 - bob35, 0.0);
        float dSaddle = smin(sdEllipsoid(pSad, vec3(0.068, 0.020, 0.066)),
                             sdCapsule(p, vec3(-0.22, 0.624 - bob35, 0.0), vec3(-0.13, 0.624 - bob35, 0.0), 0.017), 0.022);
        float dLeather = min(min(dGrips, dPedals), dSaddle);
        if (dLeather < res.x) res = vec2(dLeather, MAT_LEATHER);
    }

    float dRackBound = sdBox(p - vec3(-0.34, 0.42, 0.0), vec3(0.18, 0.20, 0.09));
    if (dRackBound < res.x) {
        vec3 ps = vec3(p.x, p.y, abs(p.z));
        float dRack = min(
            sdCapsule(ps, vec3(-0.36, 0.24, 0.032), vec3(-0.44, 0.52 - bob30, 0.052), 0.0065),
            sdCapsule(ps, vec3(-0.48, 0.52 - bob30, 0.052), vec3(-0.20, 0.52 - bob30, 0.052), 0.0065)
        );
        dRack = min(dRack, sdCapsule(p, vec3(-0.48, 0.52 - bob30, -0.052), vec3(-0.48, 0.52 - bob30, 0.052), 0.0065));
        if (dRack < res.x) res = vec2(dRack, MAT_BRASS);
    }

    vec3 pb = p - (vec3(uBellData.xy, 0.025) + vec3(0.0, uBellData.z * sin(uTime * 46.0) * 0.0025, 0.0));
    float dBell = max(length(pb) - max(uBellData.w, 0.024), -pb.y - 0.006);
    if (dBell < res.x) res = vec2(dBell, MAT_BRASS);

    float dFrontPropBound = sdBox(p - vec3(0.36, 0.55 - bob30, 0.0), vec3(0.16, 0.24, 0.13));
    if (dFrontPropBound < res.x) {
        vec3 ps = vec3(p.x, p.y, abs(p.z));
        float dStayB = sdCapsule(ps, vec3(0.36, 0.24, 0.032), vec3(0.355, 0.50 - bob30, 0.055), 0.006);
        if (dStayB < res.x) res = vec2(dStayB, MAT_BRASS);

        vec3 pk = p - vec3(0.355, 0.575 - bob30, 0.0);
        float flare = mix(0.84, 1.08, clamp((pk.y + 0.075) / 0.15, 0.0, 1.0));
        vec3 pkTaper = vec3(pk.x / flare, pk.y, pk.z / flare);
        float dBasket = max(sdRoundBox(pkTaper, vec3(0.074, 0.074, 0.072), 0.010) * 0.85,
                            -sdBox(pkTaper - vec3(0.0, 0.026, 0.0), vec3(0.060, 0.062, 0.058)));
        dBasket = min(dBasket, sdRoundBox(pk - vec3(0.0, 0.073, 0.0), vec3(0.082, 0.010, 0.080), 0.008));
        if (dBasket < res.x) res = vec2(dBasket, MAT_WICKER);

        vec3 pf = p - vec3(0.405, 0.655 - bob30, 0.0);
        pf.xy = rot2(-0.55) * pf.xy;
        float dFishBody = sdEllipsoid(pf, vec3(0.052, 0.022, 0.014));
        float dFishTail = max(sdRoundBox(pf - vec3(0.052, 0.0, 0.0), vec3(0.020, 0.020, 0.005), 0.003),
                              -(length(pf - vec3(0.074, 0.0, 0.0)) - 0.015));
        float dFish = min(dFishBody, dFishTail) * 0.85;
        if (dFish < res.x) res = vec2(dFish, MAT_FISH);

        vec3 ph = p - vec3(uHeadlampData.xy, 0.0);
        float dLampShell = max(sdEllipsoid(ph, vec3(0.042, 0.032, 0.032)), ph.x - 0.026);
        if (dLampShell < res.x) res = vec2(dLampShell, MAT_BRASS);

        vec3 pl = p - vec3(uHeadlampData.x + 0.028, uHeadlampData.y, 0.0);
        float dLens = sdEllipsoid(pl, vec3(0.013, 0.025, 0.025));
        if (dLens < res.x) res = vec2(dLens, MAT_HEADLAMP_LENS);
    }
    return res;
}

vec3 calcBikeNormal(vec3 p, float eps) {
    vec3 n = vec3(0.0);
    for (int i = ZERO; i < 4; i++) {
        vec3 e = 0.5773 * (2.0 * vec3(float(((i + 3) >> 1) & 1), float((i >> 1) & 1), float(i & 1)) - 1.0);
        n += e * mapBike(p + e * eps).x;
    }
    return safeNormalize(n);
}

vec3 traceBike(vec3 ro, vec3 rd, float tMin, float tMax, int maxSteps) {
    float t = tMin;
    for (int i = ZERO; i < 100; i++) {
        if (i >= maxSteps) break;
        vec2 h = mapBike(ro + rd * t);
        if (h.x < max(0.0003 * t, 0.0005)) {
            return vec3(t + min(h.x, 0.0) * 0.5, h.y, float(i + 1));
        }
        t += h.x * 0.88;
        if (t > tMax) break;
    }
    return vec3(-1.0, -1.0, float(maxSteps));
}

vec3 sampleBikeEnv(vec3 rd, vec3 keyDir, vec3 keyCol) {
    float up = clamp(rd.y, 0.0, 1.0);
    vec3 sky = mix(uSkyHorizon, mix(uSkyMid, uSkyTop, smoothstep(0.15, 0.85, up)), smoothstep(0.0, 0.45, up));
    vec3 ground = mix(uRoadEdge * 0.45, uWaterTint * 0.65, uWaterAlpha * 0.6);
    vec3 env = mix(ground, sky, smoothstep(-0.12, 0.14, rd.y));
    float mu = max(dot(rd, keyDir), 0.0);
    env += keyCol * (0.18 * pow(mu, 8.0) + 0.45 * pow(mu, 48.0));
    env += uAccentLight * (0.28 * pow(max(dot(rd, safeNormalize(vec3(0.4, 0.25, 0.85))), 0.0), 12.0)) * (0.25 + 0.75 * uHeadlampData.z);
    return env;
}

vec3 shadeBikeHit(vec3 p, vec3 n, vec3 v, float rawMat, float footprint,
                  out vec3 outKey, out vec3 outFill, out vec3 outSpec) {
    float matId = floor(rawMat);
    float aux = fract(rawMat) / 0.99;

    float dayMix = smoothstep(-0.22, 0.08, uSunElevation);
    vec3 sunD = safeNormalize(vec3(uSunDir.x, max(uSunDir.y, 0.12), -uSunDir.z * 0.6 + 0.45));
    vec3 moonD = safeNormalize(vec3(0.45, 0.68, 0.58));
    vec3 keyDir = safeNormalize(mix(moonD, sunD, dayMix));
    vec3 sunRad = uSunColor * mix(0.35, 1.55, clamp(uSunElevation + 0.2, 0.0, 1.0)) * (1.0 - 0.65 * uRainIntensity);
    vec3 moonRad = vec3(0.42, 0.56, 0.82) * (0.35 + 0.65 * uMoonAlpha) + vec3(0.24, 0.72, 0.58) * (0.38 * uAuroraAlpha);
    vec3 keyCol = mix(moonRad, sunRad, dayMix);

    float sha = 0.48 + 0.52 * max(dot(n, keyDir), 0.0);
    float ao = 0.55 + 0.45 * clamp(n.y * 0.5 + 0.5, 0.0, 1.0);

    vec3 skyFillCol = mix(uSkyMid, uSkyTop, 0.45) * (0.55 + 0.45 * dayMix) + uAccentLight * (0.12 * uAmbientWarmth);
    vec3 gndBounceCol = mix(uRoadTop * 0.55, uWaterTint * 0.50, uWaterAlpha * 0.55) + vec3(0.03, 0.035, 0.05);
    float rimFres = rimLight(n, v, 3.0);
    vec3 rimCol = mix(uAccentLight * 0.85, uSunColor * 0.75, dayMix * 0.5) * (0.35 + 0.65 * uAmbientWarmth + 0.5 * uHeadlampData.z);

    vec3 lampPos = vec3(uHeadlampData.xy, 0.0);
    vec3 toLamp = lampPos - p;
    float lampDist = max(length(toLamp), 0.02);
    vec3 lampL = toLamp / lampDist;
    float lampPower = uHeadlampData.z * uHeadlampData.w;
    vec3 lampSpill = vec3(1.0, 0.84, 0.52) * lampPower * (0.35 + 0.9 * smoothstep(-0.15, 0.35, p.x - lampPos.x)) / (0.15 + 3.8 * lampDist * lampDist);

    vec3 albedo = vec3(0.5);
    float rough = 0.5, metal = 0.0;
    vec3 specExtra = vec3(0.0), emitExtra = vec3(0.0);
    vec3 nShade = n;

    if (matId == MAT_TIRE) {
        float ang = safeAtan(p.y - 0.24, p.x - ((p.x < 0.0) ? -0.36 : 0.36)) + uWheelAngle;
        float tread = sin(ang * 48.0 + abs(p.z) * 180.0);
        albedo = mix(vec3(0.026, 0.029, 0.036), vec3(0.048, 0.052, 0.062), 0.5 + 0.5 * tread);
        rough = 0.78 - 0.18 * uWaterAlpha;
    } else if (matId == MAT_RIM_ALU || matId == MAT_SPOKE) {
        vec2 pw = p.xy - vec2((p.x < 0.0) ? -0.36 : 0.36, 0.24);
        float latGroove = cos(length(pw) * 420.0) * exp(-0.5 * pow(max(footprint * 260.0, 0.0), 2.0));
        nShade = safeNormalize(n + safeNormalize(vec3(-pw.y, pw.x, 0.0)) * (0.06 * latGroove));
        albedo = (matId == MAT_SPOKE) ? vec3(0.76, 0.79, 0.84) : vec3(0.84, 0.87, 0.90);
        rough = (matId == MAT_SPOKE) ? 0.24 : 0.20;
        metal = 0.96;
    } else if (matId == MAT_FRAME_ENAMEL) {
        float ndv = max(dot(n, v), 0.02);
        float flop = 1.0 - ndv;
        albedo = mix(vec3(0.68, 0.042, 0.065), vec3(0.84, 0.135, 0.040), smoothstep(0.08, 0.55, flop));
        albedo = mix(albedo, vec3(0.16, 0.012, 0.025), smoothstep(0.45, 0.92, flop));
        if (aux > 0.45) {
            albedo = mix(albedo, vec3(0.82, 0.58, 0.16), smoothstep(0.55, 0.65, aux) * (1.0 - smoothstep(0.72, 0.82, aux)));
        }
        float flakeSparkle = smoothstep(0.78, 0.96, valueNoise(p * 145.0));
        specExtra += vec3(1.0, 0.48, 0.36) * keyCol * flakeSparkle * sha * 0.45;
        rough = 0.32; metal = 0.22;
        float Fcc = 0.04 + 0.96 * pow(clamp(1.0 - ndv, 0.0, 1.0), 5.0);
        specExtra += specularGGX(n, v, keyDir, 0.045, vec3(0.04)) * keyCol * sha * 1.4;
        specExtra += sampleBikeEnv(reflect(-v, n), keyDir, keyCol) * Fcc * ao * 0.85;
    } else if (matId == MAT_BRASS) {
        float gr = hash12(floor(p.xy * 42.0));
        albedo = mix(vec3(0.56, 0.36, 0.10), vec3(0.84, 0.62, 0.22), 0.35 + 0.65 * gr);
        rough = 0.24; metal = 0.92;
    } else if (matId == MAT_LEATHER) {
        float grain = valueNoise(p.xz * 85.0 + p.y * 40.0);
        albedo = mix(vec3(0.11, 0.038, 0.016), vec3(0.20, 0.075, 0.032), grain);
        rough = 0.52;
    } else if (matId == MAT_WICKER) {
        vec3 pk = p - vec3(0.355, 0.575 - gBob * 0.30, 0.0);
        float u = (pk.x + pk.z) * 52.0, w = pk.y * 52.0;
        float reedH = cos(w * PI), reedV = cos(u * PI);
        float weave = mix(reedH, reedV, step(0.5, fract((floor(u) + floor(w)) * 0.5)));
        nShade = safeNormalize(n + vec3(0.0, reedH * 0.12, reedV * 0.12));
        albedo = mix(vec3(0.18, 0.09, 0.03), vec3(0.46, 0.25, 0.09), 0.5 + 0.5 * weave);
        rough = 0.68;
    } else if (matId == MAT_FISH) {
        float scales = 0.5 + 0.5 * sin(p.x * 160.0) * cos(p.y * 160.0);
        albedo = mix(vec3(0.30, 0.42, 0.52), vec3(0.68, 0.78, 0.86), scales * (0.4 + 0.6 * clamp(n.y + 0.4, 0.0, 1.0)));
        rough = 0.24; metal = 0.45;
    } else if (matId == MAT_HEADLAMP_LENS) {
        albedo = vec3(0.75, 0.82, 0.88);
        rough = 0.08;
        emitExtra = mix(vec3(0.04, 0.05, 0.06), vec3(4.5, 3.3, 1.65), lampPower) * (0.7 + 0.3 * max(dot(n, v), 0.0));
    }

    vec3 directKey = shadePBR(nShade, v, keyDir, albedo, rough, metal) * keyCol * sha;
    vec3 directLamp = (lampPower > 0.02) ? shadePBR(nShade, v, lampL, albedo, rough, metal) * lampSpill : vec3(0.0);
    vec3 fillHemi = albedo * (1.0 - metal) * hemisphereLight(nShade, skyFillCol, gndBounceCol) * ao;
    vec3 f0 = mix(vec3(0.04), albedo, metal);
    vec3 refl = reflect(-v, nShade);
    vec3 envSpec = envBRDFApprox(f0, max(dot(nShade, v), 0.0), rough) * sampleBikeEnv(refl, keyDir, keyCol) * ao * smoothstep(-0.25, 0.35, refl.y);
    vec3 rimGlow = rimCol * rimFres * mix(0.28, 0.45, 1.0 - metal);

    outKey  = directKey + uLightningFlash * albedo * 0.85;
    outFill = fillHemi + emitExtra;
    outSpec = envSpec + specExtra + rimGlow + directLamp;
    return outKey + outFill + outSpec;
}

void main() {
    prepareBikeCache();
    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    float hScale = (uHeroScale > 1e-4) ? uHeroScale : 0.328;

    vec3 roP = vec3((HERO_CAM_ORIGIN_P - uHeroOrigin) / hScale, HERO_CAM_Z_VIEW / hScale);
    vec3 hit0P = vec3((p - uHeroOrigin) / hScale, 0.0);
    vec3 rdP = safeNormalize(hit0P - roP);
    mat2 invP = rot2(-uHeroPitch);
    vec3 ro = vec3(invP * roP.xy, roP.z);
    vec3 rd = vec3(invP * rdP.xy, rdP.z);

    vec2 hitBox = iBox(ro - vec3(0.0, 0.42, 0.0), rd, vec3(0.70, 0.48, 0.22));
    if (hitBox.y <= 0.0) {
        fragColor = vec4(0.0);
        return;
    }

    int steps = (uQuality == 1) ? 48 : ((uQuality == 2) ? 68 : 88);
    vec3 hit = traceBike(ro, rd, max(hitBox.x, 0.05), hitBox.y, steps);
    if (hit.x <= 0.0) {
        fragColor = vec4(0.0);
        return;
    }

    vec3 pHit = ro + rd * hit.x;
    vec3 nHit = calcBikeNormal(pHit, clamp(0.0003 * hit.x, 0.0007, 0.0025));
    float footprint = (2.0 * hit.x) / (max(uResolution.y, 1.0) * HERO_CAM_Z_VIEW);

    vec3 k, f, s;
    vec3 col = shadeBikeHit(pHit, nHit, -rd, hit.y, footprint, k, f, s);
    if (uDebugMode == 1) col = debugNormal(nHit);
    else if (uDebugMode == 2) col = debugHeat(saturate((hit.x - hitBox.x) / max(hitBox.y - hitBox.x, 0.15)));
    else if (uDebugMode == 3) col = vec3(luminance(k), luminance(f), luminance(s));
    else if (uDebugMode == 4) col = debugHeat(saturate(hit.z / float(steps)));

    fragColor = vec4(max(col, vec3(0.0)), clamp(hit.x / 6.0, 0.004, 1.0));
}

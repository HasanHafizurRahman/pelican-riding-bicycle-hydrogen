// ============================================================================
// Pelican & Spokes — Pass 1A: Sky Dome, Twilight Limb, Stars, Moon, Sun,
// Crepuscular God-Rays & Dual-Curtain Aurora Borealis
// Concatenated after `common.glsl` + `lib.glsl` by WebGLFilmRenderer.
// ============================================================================

layout(location = 0) out vec4 fragColor;

const float HORIZON_Y       = -0.08;
const float FILM_PX_TO_VIEW = 2.0 / 720.0;
const float VIEW_FOCAL      = 0.95;

float sq(float x) { return x * x; }

vec3 safeNormalize(vec3 v) {
    float l = length(v);
    return (l > 1e-5) ? (v / l) : vec3(0.0, 1.0, 0.0);
}

void evalRoadSurface(float viewX, out float roadY) {
    float worldX_px = uWorldX + (viewX - uHeroOrigin.x) * 360.0;
    vec2 heroTerr  = sampleTerrainGLSL(uWorldX, uTerrainAmp, uTerrainFreq);
    vec2 localTerr = sampleTerrainGLSL(worldX_px, uTerrainAmp, uTerrainFreq);
    roadY = uHeroOrigin.y - (localTerr.x - heroTerr.x) * FILM_PX_TO_VIEW;
}

vec3 evalSkyGradient(vec3 rd) {
    float yUp = max(rd.y, 0.0);
    float midT = smoothstep(0.0, 0.42, yUp);
    float topT = smoothstep(0.36, 0.96, yUp);
    vec3 baseSky = mix(uSkyHorizon, uSkyMid, midT);
    baseSky = mix(baseSky, uSkyTop, topT);

    float mu = dot(rd, uSunDir);
    float airMass = clamp(1.0 / max(yUp + 0.09, 0.09) - 1.0, 0.0, 7.0);
    vec3 ext = exp(-vec3(0.70, 1.45, 3.40) * 0.055 * airMass);
    float twilightWeight = (1.0 - smoothstep(-0.05, 0.45, uSunElevation)) * (1.0 - uRainIntensity * 0.8);
    baseSky *= mix(vec3(1.0), ext, 0.48 * twilightWeight);

    float sunVis = smoothstep(-0.22, 0.08, uSunElevation) * (1.0 - uRainIntensity * 0.82);
    float rayleigh = phaseRayleigh(mu);
    float mie = phaseCornetteShanks(mu, 0.72);
    vec3 scatterGlow = uSunColor * (0.28 * rayleigh + 0.16 * mie * (1.0 - 0.5 * yUp)) * sunVis;
    return baseSky + scatterGlow;
}

vec3 evalStarfield(vec3 rd) {
    if (uStarAlpha <= 0.015 || rd.y < -0.02) return vec3(0.0);
    float horizonFade = smoothstep(-0.01, 0.24, rd.y);
    float cloudMask = 1.0 - saturate(uCloudDensity * 0.55);
    vec2 proj = rd.xy / max(abs(rd.z) + 0.45, 0.45);
    vec3 stars = vec3(0.0);

    for (int layer = ZERO; layer < 2; layer++) {
        float scale = (layer == 0) ? 26.0 : 54.0;
        vec2 uv = proj * scale + vec2(uWorldX * 0.00018 * (1.0 + float(layer) * 0.5), float(layer) * 19.3);
        vec2 id = floor(uv);
        vec2 f = fract(uv) - 0.5;
        vec3 h = hash32(id + float(layer) * 137.0);
        if (h.x > (layer == 0 ? 0.80 : 0.88)) {
            vec2 offset = (h.yz - 0.5) * 0.62;
            float d = length(f - offset);
            float radius = (layer == 0 ? 0.048 : 0.032) * (0.7 + 0.7 * h.y);
            float twinkle = 0.58 + 0.42 * sin(uTime * (1.4 + h.z * 3.8) + h.x * TAU);
            float core = exp(-sq(d / max(radius, 0.01))) + 0.18 * exp(-d * 18.0);
            vec3 tint = blackbody(mix(4200.0, 10800.0, h.z));
            stars += tint * core * twinkle * (layer == 0 ? 1.8 : 0.95);
        }
    }
    return stars * uStarAlpha * horizonFade * cloudMask;
}

vec3 evalMoon(vec3 rd, float px) {
    if (uMoonAlpha <= 0.015 || rd.y < -0.05) return vec3(0.0);
    vec3 moonDir = safeNormalize(vec3(0.56, 0.40, -0.95));
    float cosAng = clamp(dot(rd, moonDir), -1.0, 1.0);
    float ang = acos(cosAng);

    vec3 moonCol = vec3(0.68, 0.82, 1.05) * (exp(-ang * 13.0) * 0.55 + exp(-ang * 3.8) * 0.14);

    if (ang < 0.08) {
        vec3 mRight = safeNormalize(cross(vec3(0.0, 1.0, 0.0), moonDir));
        vec3 mUp = cross(moonDir, mRight);
        float moonR = 0.042;
        vec2 mxy = vec2(dot(rd, mRight), dot(rd, mUp)) / moonR;
        float dCrescent = sdMoon(mxy, 0.36, 1.0, 0.86);
        float mask = fillAA(dCrescent, px / moonR * 1.1);
        float mare = 0.85 + 0.15 * fbm(mxy * 3.8 + vec2(2.1, -1.3), 2);
        float lit = 0.35 + 0.65 * lunarDiskLight(mxy, safeNormalize(vec3(0.75, 0.38, 0.52)));
        moonCol += vec3(2.8, 3.0, 3.4) * mask * mare * lit;
    }
    return moonCol * uMoonAlpha * smoothstep(-0.04, 0.12, rd.y);
}

vec3 evalSunAndRays(vec3 rd, vec2 p, float px) {
    float sunVis = smoothstep(-0.20, 0.08, uSunElevation) * (1.0 - uRainIntensity * 0.86);
    if (sunVis <= 0.01) return vec3(0.0);

    float mu = clamp(dot(rd, uSunDir), -1.0, 1.0);
    float ang = acos(mu);
    vec3 disk = sunDisk(rd, uSunDir, 0.048, px * 1.15) * uSunColor * 16.0;
    vec3 corona = uSunColor * (exp(-ang * 8.5) * 1.35 + exp(-ang * 2.4) * 0.32);

    vec2 sunP = vec2(uSunDir.x, uSunDir.y) * (VIEW_FOCAL / max(-uSunDir.z, 0.2)) + vec2(0.0, HORIZON_Y);
    vec2 delta = p - sunP;
    float dist = length(delta);
    float az = (dist > 1e-4) ? atan(delta.y, delta.x) : 0.0;
    float slats = 0.5 + 0.5 * fbm(vec2(az * 7.5 - uTime * 0.06, dist * 0.6), 2);
    float beamS = smoothstep(0.32, 0.86, slats);
    float beam = beamS * beamS;
    float downward = 1.0 - smoothstep(-0.45, 0.18, delta.y);
    float rays = beam * downward * exp(-dist * 1.45) * (0.35 + 0.65 * uFogAlpha);

    return (disk + corona + uSunColor * rays * 0.42) * sunVis;
}

vec3 evalAurora(vec3 rd) {
    if (uAuroraAlpha <= 0.015 || rd.y < -0.01) return vec3(0.0);
    float horizonFade = smoothstep(0.0, 0.14, rd.y);
    int steps = (uQuality <= 1) ? 8 : (uQuality == 2 ? 12 : 16);
    float dt = 0.11;
    vec3 accum = vec3(0.0);
    vec3 trans = vec3(1.0);

    for (int i = ZERO; i < 16; i++) {
        if (i >= steps) break;
        float t = 1.05 + (float(i) + 0.5) * dt;
        vec3 ap = rd * t;
        ap.x += uWorldX * 0.00018;

        float z1 = 0.46 * sin(2.9 * ap.x + 0.52 * sin(0.36 * uTime))
                 + 0.18 * sin(6.0 * ap.x - 0.20 * uTime);
        float sheet = exp(-sq((ap.z + 1.55 - z1) / 0.12));
        float fold = z1 + 0.34 + 0.14 * sin(5.0 * ap.x - 0.32 * uTime);
        sheet += 0.48 * exp(-sq((ap.z + 1.55 - fold) / 0.16));

        float bottom = 0.18 + 0.09 * sin(3.5 * ap.x + 0.30 * uTime);
        float h = ap.y - bottom;
        float band = smoothstep(-0.06, 0.10, h) * exp(-2.4 * max(h, 0.0));
        float grain = valueNoise(vec3(ap.x * 8.5, h * 1.1, 0.22 * uTime));
        float rayOsc = 0.5 + 0.5 * sin(42.0 * ap.x + 3.4 * grain + 4.5 * sin(6.3 * ap.x) + uTime * 0.9);
        float rays = 0.27 + 0.73 * sq(rayOsc);

        vec3 curtainCol = mix(vec3(0.08, 3.2, 1.05), vec3(2.2, 0.22, 0.56), smoothstep(0.22, 0.78, h));
        float dens = 0.28 * sheet * band;
        vec3 emit = curtainCol * sheet * band * rays * 1.45;
        volumeStep(accum, trans, vec3(dens), emit, dt);
        if (trans.x < 0.05) break;
    }
    return accum * uAuroraAlpha * horizonFade;
}

void main() {
    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    float px = 2.0 / max(uResolution.y, 1.0);
    float roadY;
    evalRoadSurface(p.x, roadY);

    vec3 rd = safeNormalize(vec3(p.x, p.y - HORIZON_Y, -VIEW_FOCAL));
    vec3 horizonMistCol = evalSkyGradient(safeNormalize(vec3(rd.x, max(rd.y, 0.03), rd.z)));

    if (p.y < roadY - px * 2.0) {
        vec3 outCol = horizonMistCol;
        if (uDebugMode == 1) outCol = debugNormal(vec3(0.0, 1.0, 0.0));
        else if (uDebugMode == 2) outCol = vec3(0.2);
        else if (uDebugMode == 3) outCol = vec3(0.0);
        else if (uDebugMode == 4) outCol = debugDistance(p.y - roadY);
        fragColor = vec4(outCol, 1.0);
        return;
    }

    vec3 skyCol = evalSkyGradient(rd);
    skyCol += uLightningFlash * vec3(0.55, 0.72, 1.05) * (0.28 + 0.35 * smoothstep(-0.1, 0.65, p.y));
    vec3 stars = evalStarfield(rd);
    vec3 moon = evalMoon(rd, px);
    vec3 sun = evalSunAndRays(rd, p, px);
    vec3 aurora = evalAurora(rd);

    vec3 col = skyCol + stars + moon + sun + aurora;
    if (uDebugMode == 1) {
        col = debugNormal(safeNormalize(vec3(-rd.x, 0.5, -rd.z)));
    } else if (uDebugMode == 2) {
        col = vec3(1.0);
    } else if (uDebugMode == 3) {
        col = vec3(luminance(sun + moon), luminance(skyCol), luminance(stars + aurora));
    } else if (uDebugMode == 4) {
        col = debugDistance(p.y - roadY);
    }
    fragColor = vec4(max(col, vec3(0.0)), 1.0);
}

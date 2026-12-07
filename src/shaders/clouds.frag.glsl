// ============================================================================
// Pelican & Spokes — Pass 1B: Volumetric Cloud Deck & Storm Lightning Bolt
// Reads sky from uSceneTex; outputs linear HDR radiance.
// ============================================================================

uniform sampler2D uSceneTex;
layout(location = 0) out vec4 fragColor;

const float HORIZON_Y       = -0.08;
const float FILM_PX_TO_VIEW = 2.0 / 720.0;
const float VIEW_FOCAL      = 0.95;
const float CLOUD_R_EARTH   = 26.0;
const float CLOUD_R_BOT     = 27.35;
const float CLOUD_R_TOP     = 29.25;

vec3 safeNormalize(vec3 v) {
    float l = length(v);
    return (l > 1e-5) ? (v / l) : vec3(0.0, 1.0, 0.0);
}

void evalRoadSurfaceY(float viewX, out float roadY) {
    float worldX_px = uWorldX + (viewX - uHeroOrigin.x) * 360.0;
    vec2 heroTerr  = sampleTerrainGLSL(uWorldX, uTerrainAmp, uTerrainFreq);
    vec2 localTerr = sampleTerrainGLSL(worldX_px, uTerrainAmp, uTerrainFreq);
    roadY = uHeroOrigin.y - (localTerr.x - heroTerr.x) * FILM_PX_TO_VIEW;
}

float cloudFbm3(vec3 p, int octaves) {
    float n1 = valueNoise(p);
    if (octaves <= 1) return n1;
    float n2 = valueNoise(p * 2.09 + vec3(3.7, -1.9, 2.6));
    if (octaves == 2) return 0.66 * n1 + 0.34 * n2;
    float n3 = valueNoise(p * 4.27 - vec3(2.9, 1.5, -3.8));
    float base = 0.56 * n1 + 0.29 * n2 + 0.15 * n3;
    if (octaves <= 3) return base;
    float n4 = valueNoise(p * 8.51 + vec3(1.4, 4.1, -2.3));
    return clamp(base + (n4 - 0.5) * 0.18, 0.0, 1.0);
}

float sampleCloudDensity(vec3 cp, int octaves) {
    if (uCloudDensity <= 0.02) return 0.0;
    float r = length(cp);
    float h = (r - CLOUD_R_BOT) / (CLOUD_R_TOP - CLOUD_R_BOT);
    if (h <= 0.0 || h >= 1.0) return 0.0;

    float profile = smoothstep(0.0, 0.14, h) * (1.0 - smoothstep(0.42, 1.0, h));
    if (profile <= 0.002) return 0.0;

    float windDrift = uTime * (0.042 + 0.032 * uWindStrength);
    vec3 pRel = cp - vec3(0.0, CLOUD_R_EARTH, 0.0);
    vec3 q = vec3(pRel.x * 0.46 + windDrift + uWorldX * 0.00032, h * 1.65, pRel.z * 0.46);
    float curl = valueNoise(q * 0.55 + vec3(2.1, 0.0, -1.7)) - 0.5;
    q.xz += vec2(curl * 0.68, -curl * 0.54);

    float nRaw = cloudFbm3(q, octaves);
    float n = clamp(0.5 + (nRaw - 0.5) * 2.15, 0.0, 1.0);
    float cov = clamp(0.30 + 0.54 * uCloudDensity, 0.14, 0.90);
    float d = saturate((n * profile - (1.0 - cov)) / max(cov, 0.05));
    return d * (4.0 + 5.4 * uCloudDensity);
}

vec4 evalVolumetricClouds(vec3 rd, vec2 p, out float stepRatio) {
    stepRatio = 0.0;
    if (uCloudDensity <= 0.02 || rd.y <= -0.015) return vec4(0.0, 0.0, 0.0, 1.0);

    vec3 ro = vec3(0.0, CLOUD_R_EARTH, 0.0);
    float b = ro.y * rd.y;
    const float C_BOT = CLOUD_R_BOT * CLOUD_R_BOT - CLOUD_R_EARTH * CLOUD_R_EARTH;
    const float C_TOP = CLOUD_R_TOP * CLOUD_R_TOP - CLOUD_R_EARTH * CLOUD_R_EARTH;
    float t0 = sqrt(max(b * b + C_BOT, 0.0)) - b;
    float t1 = sqrt(max(b * b + C_TOP, 0.0)) - b;
    if (t1 <= t0) return vec4(0.0, 0.0, 0.0, 1.0);

    int steps = (uQuality <= 1) ? 14 : (uQuality == 2 ? 20 : 32);
    int lightSteps = (uQuality <= 1) ? 1 : (uQuality == 2 ? 2 : 3);
    float dt = (t1 - t0) / float(steps);
    float jitter = (uQuality <= 2)
        ? 0.22 * interleavedGradientNoise(floor(gl_FragCoord.xy), 0)
        : 0.38 * interleavedGradientNoise(floor(gl_FragCoord.xy), uFrame);
    float t = t0 + dt * jitter;

    float mu = dot(rd, uSunDir);
    float phase = 4.0 * PI * phaseDualHG(mu, 0.72, -0.24, 0.75);
    float aspect = uResolution.x / max(uResolution.y, 1.0);
    float boltX = (uLightningX * 2.0 - 1.0) * aspect;

    vec3 radiance = vec3(0.0);
    vec3 transmittance = vec3(1.0);
    int usedSteps = 0;

    for (int i = ZERO; i < 32; i++) {
        if (i >= steps) break;
        vec3 cp = ro + rd * t;
        float sigma = sampleCloudDensity(cp, (uQuality <= 1) ? 3 : 4);
        if (sigma > 0.003) {
            float depth = 0.0;
            for (int j = ZERO; j < 3; j++) {
                if (j >= lightSteps) break;
                depth += sampleCloudDensity(cp + uSunDir * (0.14 + 0.28 * float(j)), 2) * 0.28;
            }
            float h = clamp((length(cp) - CLOUD_R_BOT) / (CLOUD_R_TOP - CLOUD_R_BOT), 0.0, 1.0);
            float directAtten = mix(exp(-depth), beerPowder(depth), 0.5 - 0.5 * mu);
            float dayLift = 0.55 + 1.25 * smoothstep(-0.35, 0.45, uSunElevation);
            vec3 sunLight = uCloudLit * dayLift * phase * directAtten * (1.0 - 0.45 * uRainIntensity);

            vec3 ambient = mix(uCloudTint * 0.88, uCloudLit * 0.48, 0.25 + 0.75 * h)
                         + uSkyHorizon * 0.14 * (1.0 - h);

            vec3 stormFlash = uLightningFlash * vec3(0.75, 1.05, 1.55)
                            * exp(-abs(p.x - boltX) * 2.2) * (0.45 + 0.55 * (1.0 - h));

            volumeStep(radiance, transmittance, vec3(sigma), sigma * (sunLight + ambient + stormFlash), dt);
        }
        usedSteps++;
        if (transmittance.x < 0.015) break;
        t += dt;
    }
    stepRatio = float(usedSteps) / float(steps);
    float fade = smoothstep(-0.01, 0.10, rd.y) * exp(-0.052 * max(t0 - 2.8, 0.0));
    radiance *= fade;
    float finalT = mix(1.0, transmittance.x, fade);
    return vec4(radiance, finalT);
}

vec3 evalLightningBolt(vec2 p) {
    if (uLightningFlash <= 0.08) return vec3(0.0);
    float aspect = uResolution.x / max(uResolution.y, 1.0);
    float boltX = (uLightningX * 2.0 - 1.0) * aspect;
    if (abs(p.x - boltX) > 0.45 || p.y < HORIZON_Y - 0.02) return vec3(0.0);

    float seed = floor(uLightningSeed * 4096.0);
    float minD = 1e4;
    float minBranchD = 1e4;
    vec2 prevPt = vec2(boltX, 1.02);

    for (int i = 1 + ZERO; i <= 7; i++) {
        float fi = float(i);
        float j = hash12(vec2(fi * 7.3, seed)) - 0.5;
        vec2 nextPt = vec2(boltX + j * 0.14 * (1.0 - fi / 10.0), mix(1.02, HORIZON_Y - 0.01, fi / 7.0));
        minD = min(minD, sdSegment(p, prevPt, nextPt));
        if (i == 3 || i == 5) {
            float dirS = (i == 3) ? 1.0 : -1.0;
            vec2 bMid = nextPt + vec2(dirS * 0.07, -0.10) + (hash22(vec2(fi, seed + 5.0)) - 0.5) * 0.04;
            vec2 bEnd = bMid + vec2(dirS * 0.06, -0.11);
            minBranchD = min(minBranchD, sdSegment(p, nextPt, bMid));
            minBranchD = min(minBranchD, sdSegment(p, bMid, bEnd));
        }
        prevPt = nextPt;
    }

    float core = exp(-minD * 260.0) * 9.0 + exp(-minD * 42.0) * 1.6;
    float branch = exp(-minBranchD * 310.0) * 4.5 + exp(-minBranchD * 55.0) * 0.7;
    return vec3(0.82, 0.92, 1.25) * (core + branch) * uLightningFlash;
}

void main() {
    vec3 col = texelFetch(uSceneTex, ivec2(gl_FragCoord.xy), 0).rgb;
    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    float px = 2.0 / max(uResolution.y, 1.0);
    float roadY;
    evalRoadSurfaceY(p.x, roadY);

    if (p.y < roadY - px * 2.0 || (uDebugMode > 0 && uDebugMode != 4)) {
        fragColor = vec4(max(col, vec3(0.0)), 0.0);
        return;
    }

    vec3 rd = safeNormalize(vec3(p.x, p.y - HORIZON_Y, -VIEW_FOCAL));
    float cloudStepRatio = 0.0;
    vec4 clouds = evalVolumetricClouds(rd, p, cloudStepRatio);
    col = col * clouds.a + clouds.rgb + evalLightningBolt(p);

    if (uDebugMode == 4 && p.y > HORIZON_Y) {
        col = debugHeat(cloudStepRatio);
    }
    float cloudCov = (uDebugMode == 0) ? clamp(1.0 - clouds.a, 0.0, 1.0) : 0.0;
    fragColor = vec4(max(col, vec3(0.0)), cloudCov);
}

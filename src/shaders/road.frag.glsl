// ============================================================================
// Pelican & Spokes — Pass 1E: Roadway Aggregate, Dawn Salt-Pan Mirror,
// Monsoon Wet Puddles, Rain Rings, Thin-Film Oil, Lamp Pools, Contact Shadow,
// Winter Stone Viaduct & Horizon Atmospheric Mist
// Reads props+terrain from uSceneTex; outputs linear HDR radiance.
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

float sdArchFast(vec2 p, float w, float h) {
    return max(sdEllipse(p, vec2(w, h)), -p.y);
}

void evalRoadSurface(float viewX, out float roadY, out float roadDyDx, out float worldX_px) {
    worldX_px = uWorldX + (viewX - uHeroOrigin.x) * VIEW_TO_FILM_PX;
    vec2 heroTerr  = sampleTerrainGLSL(uWorldX, uTerrainAmp, uTerrainFreq);
    vec2 localTerr = sampleTerrainGLSL(worldX_px, uTerrainAmp, uTerrainFreq);
    roadY    = uHeroOrigin.y - (localTerr.x - heroTerr.x) * FILM_PX_TO_VIEW;
    roadDyDx = -localTerr.y;
}

vec3 evalSkyGradientFast(vec3 rd) {
    float yUp = max(rd.y, 0.0);
    vec3 baseSky = mix(uSkyHorizon, uSkyMid, smoothstep(0.0, 0.42, yUp));
    baseSky = mix(baseSky, uSkyTop, smoothstep(0.36, 0.96, yUp));
    return baseSky;
}

vec3 evalThinFilmOil(float cosTheta, float thicknessNm) {
    float n1 = 1.485;
    float sinT2 = (1.0 / (n1 * n1)) * max(0.0, 1.0 - cosTheta * cosTheta);
    float cosT = sqrt(max(1e-4, 1.0 - sinT2));
    float opd = 4.0 * PI * n1 * thicknessNm * cosT;
    vec3 phase = opd / vec3(645.0, 550.0, 465.0);
    return clamp(mix(vec3(0.04), (0.5 + 0.5 * cos(phase)) * 0.24, 0.85), 0.0, 0.38);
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

vec2 evalRainRingsFast(vec2 uv, float footprint, float rainAmount) {
    if (rainAmount <= 0.04) return vec2(0.0);
    float detailFade = exp(-sq(footprint * 36.0)) * (1.0 - smoothstep(0.018, 0.075, footprint));
    if (detailFade <= 0.01) return vec2(0.0);

    vec2 slope = vec2(0.0);
    vec2 cellBase = floor(uv);
    if (uQuality <= 1) {
        float tick = 0.62 * uTime + hash12(cellBase + 9.7);
        vec2 event = cellBase + floor(tick) * 13.37;
        float t = fract(tick);
        vec2 delta = uv - (cellBase + 0.25 + 0.50 * hash22(event + vec2(1.1, 7.8)));
        float r = length(delta);
        float wave = r - 1.18 * t;
        float packet = exp(-sq((wave + 0.08) / (0.075 + 0.065 * t)));
        float life = smoothstep(0.0, 0.08, t) * (1.0 - smoothstep(0.50, 0.96, t));
        vec2 dir = (r > 1e-4) ? (delta / r) : vec2(0.0);
        slope = dir * (0.11 * life * packet * cos(52.0 * wave + 18.0 * wave * wave));
    } else {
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
                slope += dir * (0.11 * life * packet * cos((52.0 + 10.0 * hash12(event)) * wave + 18.0 * wave * wave));
            }
        }
    }
    return clamp(slope * rainAmount * detailFade, vec2(-0.22), vec2(0.22));
}

void main() {
    vec3 col = texelFetch(uSceneTex, ivec2(gl_FragCoord.xy), 0).rgb;
    vec2 p = pixelToView(gl_FragCoord.xy) + uCamShake;
    float px = 2.0 / max(uResolution.y, 1.0);
    vec3 rd = safeNormalize(vec3(p.x, p.y - HORIZON_Y, -VIEW_FOCAL));
    vec3 skyHorizonCol = evalSkyGradientFast(safeNormalize(vec3(rd.x, max(rd.y, 0.03), rd.z)));

    float roadY, roadDyDx, worldX_px;
    evalRoadSurface(p.x, roadY, roadDyDx, worldX_px);
    float dy = roadY - p.y;

    if (dy >= -px * 2.0) {
        float roadMask = smoothstep(-px * 1.4, px * 1.4, dy);
        float roadS = worldX_px * 0.015;
        float roadW = clamp(dy / 0.56, 0.0, 1.4);
        vec2 roadUV = vec2(roadS, roadW * 4.5);
        float footprint = clamp(px * 4.2, 0.002, 0.25);

        float stoneMask = smoothstep(0.38, 0.76, valueNoise(roadUV * 18.0));
        float grit = valueNoise(roadUV * 26.0);
        float bankStrata = valueNoise(roadUV * vec2(3.2, 8.5));
        float dawnW = uWeights[0];

        vec3 roadAlbedo = mix(uRoadTop, uRoadEdge, smoothstep(0.0, 0.28, roadW));
        roadAlbedo = mix(roadAlbedo, uRoadEdge * mix(0.35, 0.78, dawnW), smoothstep(0.28, 0.95, roadW));
        roadAlbedo *= 0.86 + 0.16 * stoneMask + 0.12 * (grit - 0.5) + 0.10 * (bankStrata - 0.5) * smoothstep(0.18, 0.75, roadW);

        float dawnSaltSeam = 0.0;
        if (dawnW > 0.02) {
            float cellDiff = voronoiSeam2x2(roadUV * vec2(1.15, 0.85), 0.76);
            dawnSaltSeam = exp(-cellDiff * 10.0) * (1.0 - smoothstep(0.18, 0.95, roadW * 0.35));
            vec3 dawnPanCol = mix(mix(uRoadTop, uWaterTint, 0.38), vec3(0.86, 0.80, 0.74), 0.32 + 0.34 * dawnSaltSeam);
            roadAlbedo = mix(roadAlbedo, dawnPanCol * (0.90 + 0.10 * stoneMask), dawnW * (0.68 + 0.24 * smoothstep(0.08, 0.52, roadW)));
        }

        float stripeBand = smoothstep(0.018, 0.022, dy) * (1.0 - smoothstep(0.032, 0.036, dy));
        float dashes = filteredStripes(roadS * 0.45, max(px * 1.8, 0.005));
        roadAlbedo = mix(roadAlbedo, mix(uRoadEdge, vec3(0.72), 0.35), stripeBand * dashes * 0.42 * (1.0 - dawnW * 0.72));

        float lip = exp(-sq((dy - 0.002) / max(px * 1.6, 0.004)));
        vec3 lipCol = mix(uRoadTop, uAccentLight, 0.35 + uHeadlampData.z * 0.18);

        vec3 slopeN = safeNormalize(vec3(-roadDyDx * 0.45, 1.0, 0.22));
        float wetness = saturate(uWaterAlpha * 0.55 + uRainIntensity * 0.95);
        float rainPuddleEnable = smoothstep(0.08, 0.40, uRainIntensity);
        float basin = valueNoise(roadUV * vec2(0.85, 2.4));
        float puddleDepth = saturate((basin - 0.46) * 2.6) * smoothstep(0.015, 0.075, dy);
        float puddleMask = smoothstep(0.02, 0.52, puddleDepth) * rainPuddleEnable;
        float dawnBrine = dawnW * smoothstep(0.05, 0.34, roadW) * saturate(0.48 + 0.52 * smoothstep(0.32, 0.70, basin) - dawnSaltSeam * 0.48);

        vec3 surfN = slopeN;
        vec3 puddleSpec = vec3(0.0);
        if (puddleMask > 0.01 || wetness > 0.12 || dawnBrine > 0.02) {
            vec2 ringSlope = (uRainIntensity > 0.04 && puddleMask > 0.04)
                ? evalRainRingsFast(roadUV * 1.85, footprint, uRainIntensity)
                : vec2(0.0);
            vec3 puddleN = safeNormalize(vec3(-roadDyDx * 0.15 - ringSlope.x * 0.55, 1.0, 0.18 - ringSlope.y * 0.55));
            surfN = normalize(mix(slopeN, puddleN, saturate(puddleMask + dawnBrine * 0.65)));

            roadAlbedo *= mix(1.0, 0.56, saturate(wetness * 0.45 + puddleMask * 0.25) * (1.0 - dawnW * 0.90));

            float NoV = max(dot(surfN, -rd), 0.04);
            vec3 reflDir = reflect(rd, surfN);
            reflDir.y = max(reflDir.y, 0.02);
            vec3 skyRefl = mix(skyHorizonCol, uSkyMid, 0.35) + uLightningFlash * vec3(0.75, 0.9, 1.25) * 0.6;
            float fres = fresnelDielectric(NoV, 1.0, 1.333);
            float sheenRefl = mix(0.06, 0.42, fres) * wetness * 0.35 * (1.0 - dawnW * 0.75)
                            + mix(0.09, 0.68, fres) * puddleMask * 0.72
                            + mix(0.20, 0.78, fres) * dawnBrine * 0.85;

            if (uRainIntensity > 0.12 && puddleMask > 0.05) {
                float oilNoise = valueNoise(roadUV * 3.6 + vec2(uTime * 0.03, -uTime * 0.02));
                float oilMask = smoothstep(0.52, 0.74, oilNoise) * puddleMask * uRainIntensity;
                puddleSpec += (skyRefl * 0.65 + uAccentLight * 0.25) * evalThinFilmOil(NoV, mix(220.0, 680.0, oilNoise)) * oilMask * 0.52;
            }
            puddleSpec += skyRefl * sheenRefl;
            if (dawnBrine > 0.02) {
                puddleSpec += uSunColor * pow(max(dot(reflDir, uSunDir), 0.0), 14.0) * dawnBrine * 0.38;
            }
        }

        vec3 lampPool = vec3(0.0);
        if (uWeights[3] > 0.05) {
            float cellS = 0.52;
            float scrollX = p.x + uWorldX * 0.78 * FILM_PX_TO_VIEW;
            float baseCid = floor(scrollX / cellS + 0.5);
            for (int cOff = -1 + ZERO; cOff <= 1; cOff++) {
                float cid = baseCid + float(cOff);
                if (mod(abs(cid), 2.0) < 0.5) {
                    float jitter = (hash11(cid * 17.3) - 0.5) * 0.16;
                    float lScreenX = cid * cellS + jitter - uWorldX * 0.78 * FILM_PX_TO_VIEW + 0.04;
                    vec2 dL = vec2(p.x - lScreenX, dy * 1.9);
                    float pool = exp(-dot(dL, dL) * 14.0);
                    float streak = exp(-sq((p.x - lScreenX) / 0.035)) * exp(-dy * 4.5) * (0.3 + 0.7 * wetness);
                    lampPool += blackbody(2450.0) * (pool * 0.45 + streak * 0.85) * uWeights[3];
                }
            }
        }

        vec3 headlampRoad = vec3(0.0);
        if (uHeadlampData.z > 0.04) {
            vec2 hp = rot2(-uHeroPitch) * (p - uHeroOrigin) / max(uHeroScale, 0.05);
            float fwd = hp.x - 0.32;
            float maxFwd = max(uHeadlampDir.z, 2.2);
            if (fwd > 0.0 && fwd < maxFwd) {
                float coneHalfW = 0.10 + fwd * 0.25;
                float along = exp(-fwd * 0.95) * smoothstep(0.0, 0.28, fwd) * (1.0 - smoothstep(maxFwd * 0.55, maxFwd, fwd));
                float across = exp(-sq(hp.y / max(coneHalfW, 0.05)));
                headlampRoad = vec3(1.0, 0.88, 0.62) * along * across * uHeadlampData.z * uHeadlampData.w * (0.45 + 0.42 * wetness);
            }
        }

        float NoL = max(dot(surfN, uSunDir), 0.0);
        float sunVis = smoothstep(-0.22, 0.12, uSunElevation) * (1.0 - uRainIntensity * 0.82);
        vec3 directL = uSunColor * NoL * sunVis * mix(0.75, 0.52, dawnW);
        vec3 skyFill = mix(uSkyHorizon * mix(0.35, 0.56, dawnW), uSkyMid * 0.55, 0.5 + 0.5 * surfN.y)
                     + uLightningFlash * vec3(0.65, 0.82, 1.15) * 0.45;
        vec3 roadLit = roadAlbedo * (directL + skyFill + lampPool * 0.85 + headlampRoad) + puddleSpec + lampPool * 0.35 + lip * lipCol * 0.55;

        vec2 bp = rot2(-uHeroPitch) * (p - uHeroOrigin) / max(uHeroScale, 0.05);
        float rearTire = exp(-dot2(vec2((bp.x + 0.36) * 1.9, bp.y * 13.0)));
        float frontTire = exp(-dot2(vec2((bp.x - 0.36) * 1.9, bp.y * 13.0)));
        float spanShadow = exp(-dot2(vec2(bp.x * 1.35, bp.y * 14.0)));
        float shadowAmt = clamp(max(spanShadow * 0.58, max(rearTire, frontTire) * 0.82), 0.0, 0.85) * max(0.18, 0.45 - uFogAlpha * 0.28);
        roadLit *= (1.0 - shadowAmt);

        float viaductW = uWeights[4];
        if (viaductW > 0.12 && dy > 0.045) {
            float vScroll = p.x + uWorldX * FILM_PX_TO_VIEW;
            float spanV = 0.48;
            float vid = floor(vScroll / spanV + 0.5);
            vec2 vp = vec2(vScroll - vid * spanV, 0.54 - dy);
            float archOpening = sdArchFast(vp, 0.138, 0.35);

            float courseY = dy * 24.0;
            float cRow = floor(courseY);
            float mortarH = exp(-abs(fract(courseY) - 0.5) * 26.0);
            float mortarV = exp(-abs(fract(vScroll * 11.5 + 0.5 * mod(cRow, 2.0)) - 0.5) * 24.0);
            float stoneTint = hash12(vec2(floor(vScroll * 11.5 + 0.5 * mod(cRow, 2.0)), cRow));
            float spandrelMask = smoothstep(0.065, 0.095, dy) * viaductW;
            vec3 ashlarCol = mix(uNearHill * 0.42, uNearHill * 0.72, stoneTint) * (1.0 - 0.38 * saturate(mortarH + mortarV));
            float snowCornice = exp(-sq((dy - 0.072) / 0.014)) * (0.75 + 0.25 * valueNoise(vec2(vScroll * 18.0, 1.0)));
            ashlarCol = mix(ashlarCol, vec3(0.46, 0.58, 0.74), saturate(snowCornice * 0.85));

            float voussoirBand = (1.0 - smoothstep(0.0, 0.036, max(archOpening, -0.002))) * smoothstep(0.01, 0.10, vp.y);
            float angJ = exp(-abs(fract(atan(max(vp.y, 0.001), vp.x) * 4.4) - 0.5) * 22.0);
            ashlarCol = mix(ashlarCol, mix(uNearHill * 0.78, vec3(0.36, 0.48, 0.64), 0.35) * (1.0 - 0.42 * angJ), voussoirBand * 0.85);
            roadLit = mix(roadLit, ashlarCol, spandrelMask * 0.82);

            float voidMask = fillAA(archOpening, px * 1.4) * viaductW * 0.90;
            float gorgeMist = smoothstep(-0.18, 0.24, vp.y) * (0.55 + 0.35 * valueNoise(vec2(vScroll * 3.4, dy * 6.5)));
            float barrelEdge = smoothstep(0.0, 0.045, -archOpening);
            vec3 underArch = mix(uNearHill * 0.18, skyHorizonCol * 0.52, gorgeMist) * mix(0.58, 1.0, barrelEdge);
            roadLit = mix(roadLit, underArch, voidMask);
        }

        if (uDebugMode == 0) {
            col = mix(col, roadLit, roadMask);
        } else if (uDebugMode == 1) {
            col = mix(col, debugNormal(surfN), roadMask);
        } else if (uDebugMode == 2) {
            col = mix(col, vec3(clamp(0.06 + (1.0 - roadW) * 0.14, 0.02, 0.24)), roadMask);
        } else if (uDebugMode == 3) {
            col = mix(col, vec3(luminance(roadAlbedo * directL + headlampRoad), luminance(roadAlbedo * skyFill), luminance(puddleSpec + lampPool)), roadMask);
        }
    }

    if (uDebugMode == 0) {
        float horizonBand = exp(-sq((p.y - HORIZON_Y) / 0.16)) * uFogAlpha * 0.22;
        col = mix(col, skyHorizonCol, horizonBand);
    } else if (uDebugMode == 4 && p.y <= HORIZON_Y) {
        col = debugDistance(p.y - roadY);
    }

    fragColor = vec4(max(col, vec3(0.0)), 1.0);
}

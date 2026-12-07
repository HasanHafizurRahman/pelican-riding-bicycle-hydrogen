#version 300 es
precision highp float;
precision highp int;

// ============================================================================
// Pelican & Spokes — Shared WebGL2 / GLSL ES 3.00 Uniform Contract & Helpers
// Concatenated first before lib.glsl (+ sdf_march.glsl) + pass fragment shader.
// ============================================================================

#define ZERO (min(uFrame, 0))

// Shadertoy compatibility aliases for bundled MIT library functions
#define iTime uTime
#define iFrame uFrame
#define iResolution vec3(uResolution, 1.0)

// ----------------------------------------------------------------------------
// Frame & Scene Uniforms
// ----------------------------------------------------------------------------
uniform vec2  uResolution;   // Canvas framebuffer width, height in pixels
uniform float uTime;         // Elapsed simulation time in seconds
uniform int   uFrame;        // Monotonic frame counter
uniform int   uQuality;      // 1 = Low, 2 = Medium, 3 = High
uniform int   uDebugMode;    // 0 = Final, 1 = Normals, 2 = Depth, 3 = Lighting, 4 = SDF/Steps
uniform float uWorldX;       // Horizontal distance traveled along road (world px)
uniform float uLoopPhase;    // Normalized 6-chapter film loop phase in [0, 1)
uniform float uTerrainAmp;   // Current terrain vertical amplitude (px)
uniform float uTerrainFreq;  // Current terrain spatial frequency (rad / px)
uniform vec2  uCamShake;     // Camera micro-shake offset in normalized view units

// ----------------------------------------------------------------------------
// Chapter & Environment Uniforms (All colors in Linear Rec.709 / sRGB [0..1])
// ----------------------------------------------------------------------------
uniform float uWeights[6];       // Smooth chapter blend weights [Dawn, Summer, Autumn, Monsoon, Winter, Dreamtime]
uniform vec3  uSkyTop;           // Zenith sky radiance
uniform vec3  uSkyMid;           // Mid-sky radiance
uniform vec3  uSkyHorizon;       // Horizon sky radiance
uniform vec3  uSunColor;         // Sun / key celestial tint
uniform vec3  uSunDir;           // Normalized sun direction (+X forward, +Y up, -Z into horizon)
uniform float uSunElevation;     // Normalized sun elevation [-0.5 .. 0.78]
uniform float uMoonAlpha;        // Crescent moon visibility [0..1]
uniform float uStarAlpha;        // Starfield visibility [0..1]
uniform float uAuroraAlpha;      // Auroral curtain intensity [0..1]
uniform vec3  uCloudTint;        // Shaded cloud base linear RGB
uniform vec3  uCloudLit;         // Sunlit cloud rim/top linear RGB
uniform float uCloudDensity;     // Cloud coverage [0..1]
uniform vec3  uFarMountain;      // Far ridge linear albedo
uniform vec3  uMidMountain;      // Mid ridge linear albedo
uniform vec3  uNearHill;         // Near hill linear albedo
uniform vec3  uRoadTop;          // Road surface linear albedo
uniform vec3  uRoadEdge;         // Road shoulder / curb linear albedo
uniform float uWaterAlpha;       // Water / salt-flat / wet-road reflectivity [0..1]
uniform vec3  uWaterTint;        // Water body / brine linear tint
uniform vec3  uAccentLight;      // Warm streetlamp / golden accent linear RGB
uniform float uFogAlpha;         // Atmospheric mist / valley haze [0..1]
uniform float uWindStrength;     // Wind speed / gust scalar [0..2+]
uniform float uRainIntensity;    // Monsoon rain intensity [0..1]
uniform float uSnowIntensity;    // Winter snow intensity [0..1]
uniform float uPetalIntensity;   // Spring blossom petal density [0..1]
uniform float uLeafIntensity;    // Autumn leaf & gale ribbon density [0..1]
uniform float uMoteIntensity;    // Luminous dreamtime mote density [0..1]
uniform float uAmbientWarmth;    // Warm/cool ambient key balance [0..1]
uniform float uLightningFlash;   // Active lightning flash brightness [0..1]
uniform float uLightningX;       // Normalized screen X of active lightning bolt [0..1]
uniform float uLightningSeed;    // Per-strike deterministic PCG seed [0..1)

// ----------------------------------------------------------------------------
// Hero Rig Uniforms (HeroPose from src/core/pelicanRig.js)
// Bicycle-local +Y-up right-handed space: 1.0 unit = 100 rig px,
// origin [0, 0, 0] at road contact midpoint between wheels (wheel radius 0.24,
// wheelbase 0.72 at x = -0.36 and +0.36, +Z toward viewer).
// ----------------------------------------------------------------------------
uniform vec2  uHeroOrigin;       // Hero road-contact anchor in pixelToView() p-space
uniform float uHeroScale;        // Rig units -> p-space scale factor
uniform float uHeroPitch;        // Road pitch angle in radians (-atan(roadSlope)) around +Z
uniform float uHeroLean;         // Rider forward lean factor
uniform float uHeroBob;          // Vertical body bob in rig units
uniform float uHeroEffort;       // Pedaling effort [0..1]
uniform float uPaceNorm;         // Normalized speed [0..1]
uniform float uIsCoasting;       // 1.0 when coasting, 0.0 when pedaling
uniform float uWheelAngle;       // Wheel rotation angle (radians)
uniform float uCrankAngle;       // Pedal crank rotation angle (radians)
uniform vec2  uPelvisPos;        // Pelican hip anchor (x, y) in bicycle-local space
uniform vec3  uTorsoData;        // (torsoCenter.x, torsoCenter.y, torsoTiltAngle)
uniform vec4  uNeckBez01;        // (neckBase.x, neckBase.y, ctrl1.x, ctrl1.y)
uniform vec4  uNeckBez23;        // (ctrl2.x, ctrl2.y, headAnchor.x, headAnchor.y)
uniform vec4  uHeadData;         // (headCenter.x, headCenter.y, headTiltAngle, crestFlutter)
uniform vec4  uBeakData;         // (beakRoot.x, beakRoot.y, beakAngle, jawOpen)
uniform vec4  uPouchEye;         // (pouchDepth, eyeBlinkAmount, eyeSquint, tailWag)
uniform vec4  uEyePos;           // (eyePos.x, eyePos.y, eyePos.z, eyeRadius)
uniform vec4  uNearLeg;          // (nearKnee.x, nearKnee.y, nearFoot.x, nearFoot.y)
uniform vec4  uFarLeg;           // (farKnee.x, farKnee.y, farFoot.x, farFoot.y)
uniform vec4  uNearWing;         // (nearElbow.x, nearElbow.y, nearTip.x, nearTip.y)
uniform vec4  uFarWing;          // (farElbow.x, farElbow.y, farTip.x, farTip.y)
uniform vec3  uScarfNodes[11];   // 11 billowing scarf chain nodes (x, y, z) in rig space
uniform vec4  uHeadlampData;     // (lampPos.x, lampPos.y, headlampAlpha, headlampFlicker)
uniform vec4  uHeadlampDir;      // (dir.x, dir.y, beamRange, beamConeAngle)
uniform vec4  uBellData;         // (bellPos.x, bellPos.y, bellPulse, bellRadius)
uniform vec4  uBreathData;       // (vaporPos.x, vaporPos.y, vaporRadius, vaporAlpha)

// ----------------------------------------------------------------------------
// Shared Coordinate & Terrain Helpers
// ----------------------------------------------------------------------------

// Convert framebuffer pixel coordinates to centered aspect-preserving view space:
// p.y spans [-1, +1] (+Y up), p.x spans [-aspect, +aspect].
vec2 pixelToView(vec2 fragCoord) {
    return (2.0 * fragCoord - uResolution) / max(uResolution.y, 1.0);
}

// Convert centered aspect-preserving view space p back to framebuffer pixel coords.
vec2 viewToPixel(vec2 p) {
    return 0.5 * (p * max(uResolution.y, 1.0) + uResolution);
}

// Exact GLSL mirror of sampleTerrain(x, amp, freq) in src/core/physics.js.
// Returns vec2(yOffset_px, slope):
// - +yOffset_px dips downward in film pixel space (subtract when converting to +Y-up).
// - +slope = d(yOffset)/dx is downhill, -slope is uphill.
vec2 sampleTerrainGLSL(float worldX_px, float amp, float freq) {
    float f1 = freq;
    float f2 = freq * 1.93;
    float f3 = freq * 0.47;

    float p1 = worldX_px * f1;
    float p2 = worldX_px * f2 + 1.1;
    float p3 = worldX_px * f3 - 0.7;

    float yOffset = sin(p1) * amp * 0.62
                  + sin(p2) * amp * 0.24
                  + cos(p3) * amp * 0.28;

    float slope = cos(p1) * f1 * amp * 0.62
                + cos(p2) * f2 * amp * 0.24
                - sin(p3) * f3 * amp * 0.28;

    return vec2(yOffset, slope);
}

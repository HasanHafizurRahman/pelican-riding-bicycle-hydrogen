/**
 * @fileoverview Six-chapter seasonal timeline, color-space conversion, and smooth
 * environmental interpolation for "Pelican & Spokes".
 *
 * All chapter palette colors are authored in sRGB [0..255] matching the original
 * short film, pre-decoded into normalized linear RGB [0..1] via IEC 61966-2-1 so
 * cross-chapter blending occurs in physically linear light and WebGL2 shaders
 * can upload color triples directly without double-gamma artifacts.
 */

const COLOR_KEYS = Object.freeze([
  "skyTop",
  "skyMid",
  "skyHorizon",
  "sunColor",
  "cloudTint",
  "cloudLit",
  "farMountain",
  "midMountain",
  "nearHill",
  "roadTop",
  "roadEdge",
  "waterTint",
  "accentLight",
]);

const SCALAR_KEYS = Object.freeze([
  "sunElevation",
  "moonAlpha",
  "starAlpha",
  "auroraAlpha",
  "cloudDensity",
  "waterAlpha",
  "headlampAlpha",
  "fogAlpha",
  "windStrength",
  "rainIntensity",
  "snowIntensity",
  "petalIntensity",
  "leafIntensity",
  "moteIntensity",
  "lightningChance",
  "basePace",
  "terrainAmplitude",
  "terrainFrequency",
  "ambientWarmth",
]);

/**
 * Convert a single sRGB channel [0..255] into linear light [0..1].
 * @param {number} c255
 * @returns {number}
 */
function srgbChannelToLinear(c255) {
  const c = Math.max(0, Math.min(1, c255 / 255));
  return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
}

/**
 * Convert a single linear channel [0..1] into sRGB [0..255].
 * @param {number} lin
 * @returns {number}
 */
function linearChannelToSrgb255(lin) {
  const c = Math.max(0, Math.min(1, lin));
  const s = c <= 0.0031308 ? c * 12.92 : 1.055 * Math.pow(c, 1 / 2.4) - 0.055;
  return Math.round(s * 255);
}

/**
 * Convert an sRGB color ({r,g,b} in [0..255] or [r,g,b]) to normalized linear RGB [r,g,b].
 * @param {{r:number,g:number,b:number}|number[]} color
 * @returns {[number, number, number]}
 */
export function srgbToLinear(color) {
  if (Array.isArray(color)) {
    return [
      srgbChannelToLinear(color[0]),
      srgbChannelToLinear(color[1]),
      srgbChannelToLinear(color[2]),
    ];
  }
  return [
    srgbChannelToLinear(color.r),
    srgbChannelToLinear(color.g),
    srgbChannelToLinear(color.b),
  ];
}

/**
 * Convert a normalized linear RGB [r,g,b] color into sRGB {r,g,b} in [0..255].
 * @param {number[]} linRgb
 * @returns {{r: number, g: number, b: number}}
 */
export function linearToSrgb255(linRgb) {
  return {
    r: linearChannelToSrgb255(linRgb[0]),
    g: linearChannelToSrgb255(linRgb[1]),
    b: linearChannelToSrgb255(linRgb[2]),
  };
}

/**
 * Format an sRGB [0..255] color as a CSS `rgb(...)` or `rgba(...)` string.
 * @param {{r:number,g:number,b:number}} color
 * @param {number} [alpha=1]
 * @returns {string}
 */
export function toCssRgba(color, alpha = 1) {
  const r = Math.round(Math.max(0, Math.min(255, color.r)));
  const g = Math.round(Math.max(0, Math.min(255, color.g)));
  const b = Math.round(Math.max(0, Math.min(255, color.b)));
  if (alpha >= 0.999) {
    return `rgb(${r},${g},${b})`;
  }
  const a = Math.max(0, Math.min(1, alpha));
  return `rgba(${r},${g},${b},${a.toFixed(3)})`;
}

/**
 * Wrap any scalar phase into [0, 1).
 * @param {number} phase
 * @returns {number}
 */
export function wrapPhase(phase) {
  if (!Number.isFinite(phase)) return 0;
  const p = phase % 1;
  return p < 0 ? p + 1 : p;
}

/**
 * Hermite smoothstep on [0, 1].
 * @param {number} x
 * @returns {number}
 */
export function smoothstep(x) {
  const t = Math.max(0, Math.min(1, x));
  return t * t * (3 - 2 * t);
}

/**
 * Linear interpolation between scalars `a` and `b`.
 * @param {number} a
 * @param {number} b
 * @param {number} t
 * @returns {number}
 */
function lerp(a, b, t) {
  return a + (b - a) * t;
}

/**
 * Linear interpolation between two normalized linear-RGB triples.
 * @param {readonly [number, number, number]} a
 * @param {readonly [number, number, number]} b
 * @param {number} t
 * @returns {[number, number, number]}
 */
function lerpRgb3(a, b, t) {
  return [
    a[0] + (b[0] - a[0]) * t,
    a[1] + (b[1] - a[1]) * t,
    a[2] + (b[2] - a[2]) * t,
  ];
}

/**
 * Compute a normalized 3D sun direction vector from normalized sun elevation.
 * Coordinate convention: +X right (travel direction), +Y up, -Z into the horizon.
 * @param {number} sunElevation
 * @returns {[number, number, number]}
 */
function computeSunDirection(sunElevation) {
  const clampedElev = Math.max(-0.85, Math.min(1.0, sunElevation));
  const elevAngle = clampedElev * 1.12;
  const xPos = lerp(0.42, 0.24, Math.max(0, clampedElev));
  const cosEl = Math.cos(elevAngle);
  const sinEl = Math.sin(elevAngle);
  const x = xPos * cosEl;
  const y = sinEl;
  const z = -Math.sqrt(Math.max(0.01, cosEl * cosEl - x * x));
  const len = Math.hypot(x, y, z) || 1;
  return [x / len, y / len, z / len];
}

/**
 * Raw definitions for all 6 chapters of "Pelican & Spokes".
 */
const RAW_CHAPTERS = [
  {
    id: "dawn-flats",
    index: 0,
    title: "Dawn Salt Flats",
    season: "Spring",
    timeOfDay: "Dawn",
    weatherLabel: "Morning Mist",
    skyTop: { r: 44, g: 64, b: 102 },
    skyMid: { r: 162, g: 138, b: 164 },
    skyHorizon: { r: 247, g: 186, b: 146 },
    sunColor: { r: 255, g: 222, b: 168 },
    sunElevation: 0.18,
    moonAlpha: 0.08,
    starAlpha: 0.12,
    auroraAlpha: 0,
    cloudTint: { r: 196, g: 156, b: 166 },
    cloudLit: { r: 255, g: 225, b: 195 },
    cloudDensity: 0.45,
    farMountain: { r: 120, g: 112, b: 136 },
    midMountain: { r: 92, g: 92, b: 116 },
    nearHill: { r: 66, g: 72, b: 92 },
    roadTop: { r: 184, g: 170, b: 164 },
    roadEdge: { r: 136, g: 118, b: 116 },
    waterAlpha: 0.85,
    waterTint: { r: 214, g: 174, b: 162 },
    accentLight: { r: 255, g: 198, b: 152 },
    headlampAlpha: 0.08,
    fogAlpha: 0.34,
    windStrength: 0.35,
    rainIntensity: 0,
    snowIntensity: 0,
    petalIntensity: 0.65,
    leafIntensity: 0,
    moteIntensity: 0.15,
    lightningChance: 0,
    basePace: 0.78,
    terrainAmplitude: 10,
    terrainFrequency: 0.0018,
    ambientWarmth: 0.72,
    rootMidi: 62,
    scaleNotes: [0, 2, 4, 7, 9, 11, 14],
  },
  {
    id: "summer-meadows",
    index: 1,
    title: "Sunlit Terraces",
    season: "Summer",
    timeOfDay: "High Noon",
    weatherLabel: "Clear Breeze",
    skyTop: { r: 42, g: 116, b: 194 },
    skyMid: { r: 104, g: 174, b: 228 },
    skyHorizon: { r: 222, g: 236, b: 220 },
    sunColor: { r: 255, g: 248, b: 212 },
    sunElevation: 0.78,
    moonAlpha: 0,
    starAlpha: 0,
    auroraAlpha: 0,
    cloudTint: { r: 194, g: 214, b: 228 },
    cloudLit: { r: 255, g: 254, b: 248 },
    cloudDensity: 0.65,
    farMountain: { r: 96, g: 142, b: 154 },
    midMountain: { r: 74, g: 126, b: 96 },
    nearHill: { r: 58, g: 108, b: 64 },
    roadTop: { r: 198, g: 176, b: 138 },
    roadEdge: { r: 148, g: 126, b: 86 },
    waterAlpha: 0,
    waterTint: { r: 120, g: 180, b: 210 },
    accentLight: { r: 255, g: 232, b: 158 },
    headlampAlpha: 0,
    fogAlpha: 0.12,
    windStrength: 0.65,
    rainIntensity: 0,
    snowIntensity: 0,
    petalIntensity: 0.25,
    leafIntensity: 0,
    moteIntensity: 0.3,
    lightningChance: 0,
    basePace: 1.05,
    terrainAmplitude: 68,
    terrainFrequency: 0.0028,
    ambientWarmth: 0.92,
    rootMidi: 64,
    scaleNotes: [0, 2, 4, 6, 7, 9, 11],
  },
  {
    id: "autumn-gale",
    index: 2,
    title: "Amber Wind Ridge",
    season: "Autumn",
    timeOfDay: "Sunset",
    weatherLabel: "Gusting Gale",
    skyTop: { r: 58, g: 34, b: 74 },
    skyMid: { r: 176, g: 76, b: 64 },
    skyHorizon: { r: 246, g: 158, b: 76 },
    sunColor: { r: 255, g: 184, b: 96 },
    sunElevation: 0.22,
    moonAlpha: 0.05,
    starAlpha: 0.08,
    auroraAlpha: 0,
    cloudTint: { r: 128, g: 60, b: 68 },
    cloudLit: { r: 252, g: 176, b: 104 },
    cloudDensity: 0.7,
    farMountain: { r: 98, g: 54, b: 68 },
    midMountain: { r: 84, g: 44, b: 46 },
    nearHill: { r: 62, g: 32, b: 30 },
    roadTop: { r: 142, g: 98, b: 78 },
    roadEdge: { r: 96, g: 60, b: 48 },
    waterAlpha: 0,
    waterTint: { r: 188, g: 106, b: 72 },
    accentLight: { r: 255, g: 162, b: 74 },
    headlampAlpha: 0.35,
    fogAlpha: 0.24,
    windStrength: 1.45,
    rainIntensity: 0,
    snowIntensity: 0,
    petalIntensity: 0,
    leafIntensity: 1,
    moteIntensity: 0.1,
    lightningChance: 0,
    basePace: 1.15,
    terrainAmplitude: 46,
    terrainFrequency: 0.0024,
    ambientWarmth: 0.85,
    rootMidi: 57,
    scaleNotes: [0, 2, 3, 5, 7, 9, 10],
  },
  {
    id: "monsoon-causeway",
    index: 3,
    title: "Monsoon Sea-Wall",
    season: "Monsoon",
    timeOfDay: "Storm Dusk",
    weatherLabel: "Heavy Squall",
    skyTop: { r: 16, g: 24, b: 40 },
    skyMid: { r: 30, g: 48, b: 68 },
    skyHorizon: { r: 58, g: 94, b: 108 },
    sunColor: { r: 152, g: 204, b: 214 },
    sunElevation: -0.25,
    moonAlpha: 0.12,
    starAlpha: 0,
    auroraAlpha: 0,
    cloudTint: { r: 22, g: 32, b: 46 },
    cloudLit: { r: 68, g: 94, b: 112 },
    cloudDensity: 0.95,
    farMountain: { r: 24, g: 38, b: 52 },
    midMountain: { r: 18, g: 30, b: 42 },
    nearHill: { r: 14, g: 22, b: 32 },
    roadTop: { r: 46, g: 58, b: 68 },
    roadEdge: { r: 28, g: 38, b: 48 },
    waterAlpha: 0.65,
    waterTint: { r: 46, g: 76, b: 92 },
    accentLight: { r: 255, g: 196, b: 98 },
    headlampAlpha: 0.92,
    fogAlpha: 0.44,
    windStrength: 1.75,
    rainIntensity: 1,
    snowIntensity: 0,
    petalIntensity: 0,
    leafIntensity: 0.12,
    moteIntensity: 0,
    lightningChance: 1,
    basePace: 1.48,
    terrainAmplitude: 24,
    terrainFrequency: 0.0022,
    ambientWarmth: 0.15,
    rootMidi: 55,
    scaleNotes: [0, 2, 3, 5, 7, 8, 10],
  },
  {
    id: "winter-bridge",
    index: 4,
    title: "Starlit Snowbridge",
    season: "Winter",
    timeOfDay: "Midnight",
    weatherLabel: "Quiet Snowfall",
    skyTop: { r: 8, g: 14, b: 34 },
    skyMid: { r: 18, g: 32, b: 62 },
    skyHorizon: { r: 46, g: 72, b: 108 },
    sunColor: { r: 226, g: 242, b: 255 },
    sunElevation: -0.5,
    moonAlpha: 0.95,
    starAlpha: 1,
    auroraAlpha: 0.92,
    cloudTint: { r: 26, g: 42, b: 74 },
    cloudLit: { r: 86, g: 122, b: 158 },
    cloudDensity: 0.35,
    farMountain: { r: 34, g: 52, b: 84 },
    midMountain: { r: 26, g: 42, b: 70 },
    nearHill: { r: 22, g: 34, b: 56 },
    roadTop: { r: 194, g: 212, b: 230 },
    roadEdge: { r: 122, g: 144, b: 174 },
    waterAlpha: 0.25,
    waterTint: { r: 58, g: 88, b: 126 },
    accentLight: { r: 130, g: 242, b: 204 },
    headlampAlpha: 1,
    fogAlpha: 0.28,
    windStrength: 0.28,
    rainIntensity: 0,
    snowIntensity: 1,
    petalIntensity: 0,
    leafIntensity: 0,
    moteIntensity: 0.2,
    lightningChance: 0,
    basePace: 0.62,
    terrainAmplitude: 32,
    terrainFrequency: 0.002,
    ambientWarmth: 0.1,
    rootMidi: 60,
    scaleNotes: [0, 2, 4, 6, 7, 11, 14],
  },
  {
    id: "cloudsea-dream",
    index: 5,
    title: "Cloudsea Levitation",
    season: "Dreamtime",
    timeOfDay: "Pre-Dawn",
    weatherLabel: "Luminous Drift",
    skyTop: { r: 32, g: 24, b: 68 },
    skyMid: { r: 108, g: 76, b: 138 },
    skyHorizon: { r: 232, g: 164, b: 168 },
    sunColor: { r: 255, g: 216, b: 178 },
    sunElevation: 0.04,
    moonAlpha: 0.42,
    starAlpha: 0.58,
    auroraAlpha: 0.32,
    cloudTint: { r: 144, g: 106, b: 154 },
    cloudLit: { r: 250, g: 204, b: 186 },
    cloudDensity: 0.85,
    farMountain: { r: 94, g: 74, b: 124 },
    midMountain: { r: 74, g: 58, b: 104 },
    nearHill: { r: 58, g: 48, b: 86 },
    roadTop: { r: 214, g: 186, b: 196 },
    roadEdge: { r: 146, g: 112, b: 140 },
    waterAlpha: 0.45,
    waterTint: { r: 176, g: 136, b: 168 },
    accentLight: { r: 255, g: 212, b: 164 },
    headlampAlpha: 0.48,
    fogAlpha: 0.42,
    windStrength: 0.55,
    rainIntensity: 0,
    snowIntensity: 0.08,
    petalIntensity: 0.25,
    leafIntensity: 0,
    moteIntensity: 1,
    lightningChance: 0,
    basePace: 0.94,
    terrainAmplitude: 38,
    terrainFrequency: 0.0019,
    ambientWarmth: 0.55,
    rootMidi: 65,
    scaleNotes: [0, 2, 4, 7, 9, 11, 14],
  },
];

/**
 * Frozen chapter descriptors with both original sRGB [0..255] palettes
 * and precomputed linear-RGB [0..1] palettes (`chapter.linear`).
 */
export const CHAPTERS = Object.freeze(
  RAW_CHAPTERS.map((raw) => {
    const linear = {};
    for (const key of COLOR_KEYS) {
      linear[key] = Object.freeze(srgbToLinear(raw[key]));
    }
    return Object.freeze({
      ...raw,
      scaleNotes: Object.freeze([...raw.scaleNotes]),
      linear: Object.freeze(linear),
    });
  })
);

export const CHAPTER_COUNT = CHAPTERS.length;

const HOLD_FRACTION = 0.52;

/**
 * Sample the 6-chapter continuous loop at normalized `loopPhase` in [0, 1).
 *
 * Each chapter occupies 1/6 of the loop: held steadily for 52% of its slot,
 * then smoothly cross-faded via Hermite smoothstep into the next chapter.
 *
 * Color properties on the returned object (e.g. `skyTop`, `sunColor`,
 * `accentLight`) are normalized linear-RGB `[r, g, b]` arrays in `[0, 1]`
 * suitable for WebGL2 `uniform3fv` uploads. Corresponding sRGB `[0..255]`
 * `{ r, g, b }` objects for HUD/CSS consumers live under `env.srgb`.
 *
 * @param {number} loopPhase
 * @returns {object} Interpolated environment snapshot
 */
export function sampleTimeline(loopPhase) {
  const wrapped = wrapPhase(loopPhase);
  const count = CHAPTERS.length;
  const scaled = wrapped * count;
  const curIdx = Math.floor(scaled) % count;
  const nextIdx = (curIdx + 1) % count;
  const localPhase = scaled - Math.floor(scaled);

  const ramp =
    localPhase <= HOLD_FRACTION
      ? 0
      : (localPhase - HOLD_FRACTION) / (1 - HOLD_FRACTION);
  const blend = smoothstep(ramp);

  const cur = CHAPTERS[curIdx];
  const next = CHAPTERS[nextIdx];

  const weights = new Array(count).fill(0);
  weights[curIdx] = 1 - blend;
  weights[nextIdx] = blend;

  const activeIndex = blend > 0.55 ? nextIdx : curIdx;
  const activeChapter = CHAPTERS[activeIndex];

  const result = {
    loopPhase: wrapped,
    chapterIndex: activeIndex,
    chapter: activeChapter,
    nextChapter: next,
    chapterBlend: blend,
    weights,
    srgb: {},
  };

  for (const key of COLOR_KEYS) {
    const lin = lerpRgb3(cur.linear[key], next.linear[key], blend);
    result[key] = lin;
    result.srgb[key] = linearToSrgb255(lin);
  }

  for (const key of SCALAR_KEYS) {
    result[key] = lerp(cur[key], next[key], blend);
  }

  result.sunDirection = computeSunDirection(result.sunElevation);

  return result;
}

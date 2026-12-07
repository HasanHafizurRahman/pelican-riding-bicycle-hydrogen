/**
 * @fileoverview Deterministic PCG-style PRNG hashes, procedural road terrain,
 * cycling pace solver, storm/lightning controller, and weather particle budget
 * for "Pelican & Spokes".
 */

const _hashBuf = new ArrayBuffer(8);
const _hashView = new DataView(_hashBuf);
const INV_UINT32 = 1 / 4294967296;

/**
 * 32-bit PCG-RXS-M-XS permutation on an unsigned integer word.
 * Pure integer arithmetic — never uses trigonometric hash hacks.
 * @param {number} v
 * @returns {number} Unsigned 32-bit integer in [0, 2^32 - 1]
 */
function pcg32(v) {
  const state = (Math.imul(v >>> 0, 747796405) + 2891336453) >>> 0;
  const shift = (state >>> 28) + 4;
  const xored = ((state >>> shift) ^ state) >>> 0;
  const word = Math.imul(xored, 277803737) >>> 0;
  return ((word >>> 22) ^ word) >>> 0;
}

/**
 * Fold an arbitrary finite JS number into a deterministic 32-bit hash word
 * using its exact IEEE-754 double-precision bit pattern.
 * @param {number} x
 * @returns {number} Unsigned 32-bit integer
 */
function floatToHash32(x) {
  const safe = Number.isFinite(x) ? (x === 0 ? 0 : x) : 0;
  _hashView.setFloat64(0, safe, true);
  const lo = _hashView.getUint32(0, true);
  const hi = _hashView.getUint32(4, true);
  return pcg32((hi ^ pcg32(lo ^ 0x9e3779b9)) >>> 0);
}

/**
 * Deterministic 1D->1D PCG hash returning a uniform float in [0, 1).
 * @param {number} x
 * @returns {number}
 */
export function hash11(x) {
  return floatToHash32(x) * INV_UINT32;
}

/**
 * Deterministic 2D->1D PCG hash returning a uniform float in [0, 1).
 * @param {number} x
 * @param {number} y
 * @returns {number}
 */
export function hash12(x, y) {
  const hx = floatToHash32(x);
  const hy = floatToHash32(y);
  const combined = pcg32((hx ^ Math.imul(hy, 0x85ebca6b)) >>> 0);
  return combined * INV_UINT32;
}

/**
 * Deterministic 2D->2D PCG hash returning `[u, v]` in `[0, 1)^2`.
 * @param {number} x
 * @param {number} y
 * @returns {[number, number]}
 */
export function hash22(x, y) {
  const hx = floatToHash32(x);
  const hy = floatToHash32(y);
  const u = pcg32((hx ^ Math.imul(hy, 0x85ebca6b)) >>> 0);
  const v = pcg32((hy ^ Math.imul(u, 0xc2b2ae35)) >>> 0);
  return [u * INV_UINT32, v * INV_UINT32];
}

/**
 * Sample the 3-octave procedural road contour at world horizontal coordinate `x`.
 *
 * Sign convention (preserving the original film profile):
 * - `+yOffset` dips downward in screen/film space (`groundY = baselineY + yOffset`,
 *   or `worldHeightUp = -yOffset` in +Y-up 3D world space).
 * - `slope = d(yOffset)/dx`: positive slope is **downhill**, negative slope is **uphill**.
 *
 * @param {number} x Horizontal distance along the road (world px)
 * @param {number} amp Terrain amplitude from chapter env
 * @param {number} freq Base spatial frequency from chapter env
 * @returns {{ yOffset: number, slope: number }}
 */
export function sampleTerrain(x, amp, freq) {
  const f1 = freq;
  const f2 = freq * 1.93;
  const f3 = freq * 0.47;

  const yOffset =
    Math.sin(x * f1) * amp * 0.62 +
    Math.sin(x * f2 + 1.1) * amp * 0.24 +
    Math.cos(x * f3 - 0.7) * amp * 0.28;

  const slope =
    Math.cos(x * f1) * f1 * amp * 0.62 +
    Math.cos(x * f2 + 1.1) * f2 * amp * 0.24 -
    Math.sin(x * f3 - 0.7) * f3 * amp * 0.28;

  return { yOffset, slope };
}

/**
 * Compute dynamic riding speed, pedaling effort, coasting detection, and HUD pace label.
 *
 * @param {object} env Sampled timeline environment (`basePace`, `moteIntensity`, `rainIntensity`)
 * @param {number} slope Road slope (`+` downhill, `-` uphill)
 * @param {number} timeSec Elapsed simulation time in seconds
 * @param {"auto"|"slow"|"fast"} [paceMode="auto"]
 * @returns {{
 *   pace: number,
 *   speedPxPerSec: number,
 *   speedKmh: number,
 *   paceNormalized: number,
 *   isCoasting: boolean,
 *   effort: number,
 *   paceLabel: string
 * }}
 */
export function computePaceState(env, slope, timeSec, paceMode = "auto") {
  const rhythmWave = Math.sin(timeSec * 0.55) * 0.12 + Math.cos(timeSec * 0.23) * 0.08;
  const slopeBias = Math.max(-0.42, Math.min(0.68, slope * 2.4));

  let pace = env.basePace + slopeBias + rhythmWave;
  if (paceMode === "slow") {
    pace = 0.52 + slopeBias * 0.25;
  } else if (paceMode === "fast") {
    pace = 1.62 + slopeBias * 0.35;
  }
  pace = Math.max(0.42, Math.min(1.95, pace));

  const speedPxPerSec = 175 * pace;
  const paceNormalized = Math.max(0, Math.min(1, (pace - 0.42) / (1.95 - 0.42)));
  const isCoasting =
    (slope > 0.095 && pace > 0.95) ||
    (env.moteIntensity > 0.65 && Math.sin(timeSec * 0.7) > 0.55 && paceMode !== "fast");

  const climbEffort = Math.max(0, -slope * 4.2);
  const sprintEffort = Math.max(0, (pace - 1.2) * 0.9);
  const effort = isCoasting
    ? 0.08
    : Math.max(0.12, Math.min(1, 0.2 + climbEffort + sprintEffort));

  let paceLabel = "Steady Cruise";
  if (isCoasting && slope > 0.095) {
    paceLabel = "Downhill Glide";
  } else if (isCoasting) {
    paceLabel = "Dreamy Coast";
  } else if (slope < -0.075 && pace < 1.05) {
    paceLabel = "Uphill Climb";
  } else if (pace >= 1.38) {
    paceLabel = env.rainIntensity > 0.4 ? "Storm Sprint" : "Tailwind Sprint";
  } else if (pace <= 0.72) {
    paceLabel = "Slow Stroll";
  } else if (pace >= 1.1) {
    paceLabel = "Brisk Cadence";
  }

  return {
    pace,
    speedPxPerSec,
    speedKmh: Math.round((speedPxPerSec / 175) * 22),
    paceNormalized,
    isCoasting,
    effort,
    paceLabel,
  };
}

/**
 * Deterministic controller for storm lightning flashes, thunder trigger events,
 * wind gusts, and subtle camera micro-shake during squalls.
 */
export class StormController {
  constructor() {
    this.lightningFlash = 0;
    this.lightningCooldown = 2.4;
    this.lightningX = 0.68;
    this.lightningSeed = 0.42;
    this.gust = 0;
    this.cameraShakeX = 0;
    this.cameraShakeY = 0;
    this._strikeCount = 0;
  }

  reset() {
    this.lightningFlash = 0;
    this.lightningCooldown = 2.4;
    this.lightningX = 0.68;
    this.lightningSeed = 0.42;
    this.gust = 0;
    this.cameraShakeX = 0;
    this.cameraShakeY = 0;
    this._strikeCount = 0;
  }

  /**
   * Advance storm state by `dt` seconds.
   * @param {number} dt Delta time in seconds
   * @param {object} env Sampled timeline environment
   * @param {number} timeSec Elapsed simulation time in seconds
   * @returns {{
   *   triggered: boolean,
   *   intensity: number,
   *   lightningX: number,
   *   lightningSeed: number,
   *   gust: number,
   *   cameraShakeX: number,
   *   cameraShakeY: number
   * }}
   */
  update(dt, env, timeSec) {
    const step = Math.min(0.05, Math.max(0, Number.isFinite(dt) ? dt : 0));
    let triggered = false;

    if (step > 0 && env.lightningChance > 0.35) {
      this.lightningCooldown -= step;
      if (this.lightningCooldown <= 0) {
        this._strikeCount += 1;
        const seedBase = this._strikeCount + timeSec * 0.125;
        this.lightningFlash = 0.75 + hash11(seedBase * 19.7 + 1.1) * 0.25;
        this.lightningX = 0.25 + hash11(seedBase * 7.3 + 2.3) * 0.6;
        this.lightningCooldown = 3.2 + hash11(seedBase * 11.1 + 3.7) * 4.5;
        this.lightningSeed = hash11(seedBase * 31.3 + 5.9);
        triggered = true;
      }
    }

    if (step > 0) {
      this.lightningFlash = Math.max(0, this.lightningFlash - step * 2.8);
    }

    // Layered smooth wind gust envelope driven by chapter windStrength
    const gustWave =
      0.55 +
      0.3 * Math.sin(timeSec * 0.83 + 0.4) +
      0.15 * Math.cos(timeSec * 2.17 - 1.2);
    const targetGust = Math.max(0, env.windStrength) * Math.max(0.2, gustWave);
    const gustAlpha = step > 0 ? Math.min(1, step * 3.5) : 0;
    this.gust += (targetGust - this.gust) * gustAlpha;

    // Subtle camera micro-shake during strong squalls and thunder strikes
    const shakeAmp =
      this.lightningFlash * 0.008 +
      Math.max(0, this.gust - 1.1) * 0.0022;
    this.cameraShakeX =
      shakeAmp * (Math.sin(timeSec * 37.0) * 0.6 + Math.cos(timeSec * 53.0) * 0.4);
    this.cameraShakeY =
      shakeAmp * (Math.cos(timeSec * 41.0) * 0.65 + Math.sin(timeSec * 61.0) * 0.35);

    return {
      triggered,
      intensity: this.lightningFlash,
      lightningX: this.lightningX,
      lightningSeed: this.lightningSeed,
      gust: this.gust,
      cameraShakeX: this.cameraShakeX,
      cameraShakeY: this.cameraShakeY,
    };
  }
}

/**
 * Deterministic particle pool and quality-tiered budget manager for atmospheric
 * weather (rain, snow, autumn leaves, spring petals, dream motes) and tire
 * road spray/dust splashes.
 */
export class ParticleBudget {
  /**
   * @param {object} [options]
   * @param {number} [options.maxParticles=120]
   * @param {number} [options.maxSplashes=48]
   * @param {1|2|3|"low"|"medium"|"high"} [options.quality=3]
   */
  constructor(options = {}) {
    this.maxParticles = Math.max(24, options.maxParticles ?? 120);
    this.maxSplashes = Math.max(12, options.maxSplashes ?? 48);
    this.qualityScale = 1.0;
    this.particles = [];
    this.splashes = [];
    this._packedWeather = new Float32Array(this.maxParticles * 4);
    this._spawnSeq = 0;

    for (let i = 0; i < this.maxParticles; i++) {
      this.particles.push({
        x: hash11(i * 13.7 + 1.0),
        y: hash11(i * 29.3 + 7.0),
        size: 0.6 + hash11(i * 7.1 + 3.0) * 1.4,
        speed: 0.65 + hash11(i * 19.9 + 5.0) * 0.75,
        phase: hash11(i * 41.3 + 2.0) * Math.PI * 2,
        depth: 0.35 + hash11(i * 53.1 + 9.0) * 0.95,
      });
    }

    this.setQuality(options.quality ?? 3);
  }

  /**
   * Scale active weather and splash particle limits by render quality tier.
   * @param {1|2|3|"low"|"medium"|"high"} tier
   */
  setQuality(tier) {
    if (tier === 1 || tier === "low") {
      this.qualityScale = 0.5;
    } else if (tier === 2 || tier === "medium") {
      this.qualityScale = 0.75;
    } else {
      this.qualityScale = 1.0;
    }
  }

  reset() {
    this.splashes.length = 0;
    this._spawnSeq = 0;
  }

  /**
   * Compute active weather particle counts per species for the current frame.
   * @param {object} env
   * @returns {{ rain: number, snow: number, leaf: number, petal: number, mote: number, total: number }}
   */
  getActiveCounts(env) {
    const cap = Math.floor(this.maxParticles * this.qualityScale);
    const rain = env.rainIntensity > 0.05 ? Math.floor(cap * Math.min(1, env.rainIntensity * 1.1)) : 0;
    const snow = env.snowIntensity > 0.05 ? Math.floor(cap * Math.min(1, env.snowIntensity * 1.1)) : 0;
    const leaf = env.leafIntensity > 0.05 ? Math.floor(cap * 0.55 * env.leafIntensity) : 0;
    const petal = env.petalIntensity > 0.05 ? Math.floor(cap * 0.42 * env.petalIntensity) : 0;
    const mote = env.moteIntensity > 0.08 ? Math.floor(cap * 0.48 * env.moteIntensity) : 0;
    const total = Math.min(cap, Math.max(rain, snow, leaf, petal, mote));
    return { rain, snow, leaf, petal, mote, total };
  }

  /**
   * Advance weather particle advection and tire spray/dust splashes.
   * @param {number} dt Delta time in seconds
   * @param {object} env Sampled timeline environment
   * @param {object} paceState Result from `computePaceState`
   * @param {number} emitterX Rear wheel contact X
   * @param {number} emitterY Rear wheel contact Y
   * @param {number} timeSec Elapsed time in seconds
   */
  update(dt, env, paceState, emitterX, emitterY, timeSec) {
    const step = Math.min(0.05, Math.max(0.001, dt));
    const advect =
      (0.14 + paceState.paceNormalized * 0.26 + env.windStrength * 0.18) * step;
    const activeMax = Math.floor(this.maxParticles * this.qualityScale);

    for (let i = 0; i < activeMax; i++) {
      const p = this.particles[i];
      if (env.rainIntensity > 0.25) {
        p.x -= (advect * 1.45 + 0.18 * step) * p.depth;
        p.y += (1.15 + p.speed * 0.55) * p.depth * step;
      } else if (env.snowIntensity > 0.25) {
        p.x -= (advect * 0.45 + Math.sin(timeSec * 1.6 + p.phase) * 0.04 * step) * p.depth;
        p.y += (0.11 + p.speed * 0.08) * p.depth * step;
      } else if (env.leafIntensity > 0.2) {
        p.x -= (advect * 1.35 + 0.16 * step) * p.depth;
        p.y += (0.12 + Math.sin(timeSec * 3.8 + p.phase) * 0.18) * step;
      } else if (env.moteIntensity > 0.45) {
        p.x -= advect * 0.45 * p.depth;
        p.y -= (0.04 + p.speed * 0.04) * step;
      } else {
        p.x -= (advect * 0.72 + Math.cos(timeSec * 2 + p.phase) * 0.03 * step) * p.depth;
        p.y += (0.07 + Math.sin(timeSec * 2.4 + p.phase) * 0.04) * step;
      }

      if (p.x < -0.05) p.x += 1.1;
      if (p.x > 1.05) p.x -= 1.1;
      if (p.y > 1.05) p.y -= 1.1;
      if (p.y < -0.05) p.y += 1.1;
    }

    const sprayCap = Math.floor(this.maxSplashes * this.qualityScale);
    const dustCap = Math.floor(30 * this.qualityScale);

    if (
      (env.rainIntensity > 0.25 || env.waterAlpha > 0.4) &&
      this.splashes.length < sprayCap &&
      Math.sin(timeSec * 67) > -0.2
    ) {
      this._spawnSeq += 1;
      const r1 = hash11(this._spawnSeq * 3.17 + 0.5);
      const r2 = hash11(this._spawnSeq * 7.91 + 1.3);
      const r3 = hash11(this._spawnSeq * 11.43 + 2.7);
      this.splashes.push({
        x: emitterX,
        y: emitterY - 2,
        vx: -40 - paceState.speedPxPerSec * 0.35 - r1 * 45,
        vy: -25 - r2 * 58,
        life: 0,
        maxLife: 0.35 + r3 * 0.25,
        kind: "spray",
      });
    } else if (
      paceState.paceNormalized > 0.65 &&
      env.rainIntensity < 0.2 &&
      this.splashes.length < dustCap
    ) {
      this._spawnSeq += 1;
      const r1 = hash11(this._spawnSeq * 5.13 + 0.9);
      const r2 = hash11(this._spawnSeq * 9.77 + 2.1);
      const r3 = hash11(this._spawnSeq * 13.61 + 4.3);
      this.splashes.push({
        x: emitterX,
        y: emitterY - 1,
        vx: -30 - r1 * 30,
        vy: -8 - r2 * 22,
        life: 0,
        maxLife: 0.42 + r3 * 0.22,
        kind: "dust",
      });
    }

    for (let i = this.splashes.length - 1; i >= 0; i--) {
      const s = this.splashes[i];
      s.life += step;
      s.x += s.vx * step;
      s.y += s.vy * step;
      if (s.kind === "spray") {
        s.vy += 210 * step;
      }
      if (s.life >= s.maxLife) {
        this.splashes.splice(i, 1);
      }
    }
  }

  /**
   * Pack active weather particles into `[x, y, size * depth, phase]` tuples inside
   * a reusable `Float32Array` for WebGL2 uniform/buffer uploads.
   * @param {number} [count]
   * @returns {Float32Array}
   */
  packWeatherData(count = this.maxParticles) {
    const n = Math.min(this.maxParticles, Math.max(0, count));
    for (let i = 0; i < n; i++) {
      const p = this.particles[i];
      const base = i * 4;
      this._packedWeather[base] = p.x;
      this._packedWeather[base + 1] = p.y;
      this._packedWeather[base + 2] = p.size * p.depth;
      this._packedWeather[base + 3] = p.phase;
    }
    return this._packedWeather;
  }
}

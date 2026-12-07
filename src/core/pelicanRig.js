/**
 * @fileoverview Analytical 2-bone leg IK solver and articulated Pelican + Vintage
 * Bicycle rig kinematics for "Pelican & Spokes".
 *
 * COORDINATE SPACE (`HeroPose`):
 * - Right-handed Bicycle-Local space anchored at road contact midpoint `[0, 0, 0]`:
 *   - `+X`: forward direction of travel (rear wheel at `x = -0.36`, front wheel at `x = +0.36`)
 *   - `+Y`: upward above the road surface (tire contact at `y = 0`, hubs at `y = 0.24`, crown ~ `y = 1.05`)
 *   - `+Z`: lateral toward the viewer (`+Z` near side facing camera, `-Z` far side)
 * - Scale: `1.0 unit = 100 rig pixels` (`PIXELS_PER_UNIT = 100`, `RIG_SCALE = 0.01`).
 * - Slope pitch: All joints/anchors are emitted in unpitched bicycle-local coordinates,
 *   alongside `pitchAngle = -Math.atan(roadSlope)` (rotation around `+Z`; negative pitches
 *   the front wheel down on positive `roadSlope` downhill grades).
 */

export const PIXELS_PER_UNIT = 100;
export const RIG_SCALE = 1 / PIXELS_PER_UNIT;
export const SCARF_NODE_COUNT = 11;
export const SCARF_SEGMENT_LENGTH = 0.058;

/**
 * Analytical 2-bone inverse kinematics solver for the pelican's pedaling legs.
 *
 * Works consistently in both normalized rig units (e.g. `0.29`, `0.31`) and
 * pixel-scale units (`29`, `31`) by scaling the full-extension margin proportionally.
 *
 * In `+Y`-up coordinates (`+X` forward), `bendDir = 1` bends the knee forward toward
 * the handlebars; `bendDir = -1` bends it backward.
 *
 * @param {number} hipX
 * @param {number} hipY
 * @param {number} targetX
 * @param {number} targetY
 * @param {number} thighLen
 * @param {number} shinLen
 * @param {number} [bendDir=1]
 * @returns {{
 *   kneeX: number,
 *   kneeY: number,
 *   footX: number,
 *   footY: number,
 *   reachable: boolean,
 *   thighAngle: number,
 *   shinAngle: number
 * }}
 */
export function solveLegIK(
  hipX,
  hipY,
  targetX,
  targetY,
  thighLen,
  shinLen,
  bendDir = 1
) {
  const dx = targetX - hipX;
  const dy = targetY - hipY;
  const dist = Math.hypot(dx, dy);

  const eps = Math.min(0.5, (thighLen + shinLen) * 0.008);
  const minReach = Math.abs(thighLen - shinLen) + eps;
  const maxReach = Math.max(minReach + 1e-6, thighLen + shinLen - eps);
  const reachable = dist >= minReach && dist <= maxReach;
  const clampedDist = Math.max(minReach, Math.min(maxReach, dist || 1e-4));

  const baseAngle = Math.atan2(dy, dx);
  const cosAngle =
    (thighLen * thighLen + clampedDist * clampedDist - shinLen * shinLen) /
    (2 * thighLen * clampedDist);
  const clampedCos = Math.max(-1, Math.min(1, cosAngle));
  const interiorAngle = Math.acos(clampedCos);

  const thighAngle = baseAngle + bendDir * interiorAngle;
  const kneeX = hipX + Math.cos(thighAngle) * thighLen;
  const kneeY = hipY + Math.sin(thighAngle) * thighLen;

  const reachScale = dist > 1e-4 ? clampedDist / dist : 1;
  const footX = hipX + dx * reachScale;
  const footY = hipY + dy * reachScale;
  const shinAngle = Math.atan2(footY - kneeY, footX - kneeX);

  return {
    kneeX,
    kneeY,
    footX,
    footY,
    reachable,
    thighAngle,
    shinAngle,
  };
}

function clamp(v, min, max) {
  return Math.max(min, Math.min(max, v));
}

/**
 * Articulated Pelican & Vintage Bicycle kinematic rig with pouch spring-damper
 * dynamics, 11-node billowing scarf solver, analytical leg IK, and clean
 * plain-JS `HeroPose` snapshots for WebGL2 rendering.
 */
export class PelicanRig {
  constructor() {
    this.scarfNodes = [];
    this._packedScarf = new Float32Array(SCARF_NODE_COUNT * 3);
    this.pouchVelocity = 0;
    this.pouchOffset = 0;
    this.lastBob = 0;

    this.wheelAngle = 0;
    this.crankAngle = 0;
    this.bellPulse = 0;
    this._pose = null;

    this.reset();
  }

  /**
   * Reset dynamic secondary-motion state (scarf chain, pouch spring, angles).
   */
  reset() {
    this.scarfNodes.length = 0;
    for (let i = 0; i < SCARF_NODE_COUNT; i++) {
      this.scarfNodes.push({
        x: (-12 - i * 6) * RIG_SCALE,
        y: 90 * RIG_SCALE,
        z: 0,
      });
    }
    this.pouchVelocity = 0;
    this.pouchOffset = 0;
    this.lastBob = 0;
    this.wheelAngle = 0;
    this.crankAngle = 0;
    this.bellPulse = 0;
    this._syncPackedScarf();
  }

  /**
   * Trigger a bicycle bell ring pulse (decays smoothly in `update`).
   */
  triggerBell() {
    this.bellPulse = 1;
  }

  /**
   * Copy scarf node coordinates into the reusable `Float32Array(33)`.
   * @private
   */
  _syncPackedScarf() {
    for (let i = 0; i < SCARF_NODE_COUNT; i++) {
      const n = this.scarfNodes[i];
      const idx = i * 3;
      this._packedScarf[idx] = n.x;
      this._packedScarf[idx + 1] = n.y;
      this._packedScarf[idx + 2] = n.z;
    }
  }

  /**
   * Advance secondary physics (pouch spring-damper, 11-node billowing scarf,
   * optional wheel/crank/bell integration) and compute the full `HeroPose`.
   *
   * Callers may pass pre-integrated `wheelAngle`, `crankAngle`, and `bellPulse`,
   * or omit them to let `PelicanRig` integrate them directly from `speedPxPerSec`.
   *
   * @param {number} dt Delta time in seconds (pass 0 when paused)
   * @param {object} state
   * @returns {object} `HeroPose` plain-JS object
   */
  update(dt, state = {}) {
    const rawDt = Number.isFinite(dt) ? dt : 0;
    const step = rawDt > 0 ? Math.min(0.05, Math.max(0.001, rawDt)) : 0;

    const speedPxPerSec = state.speedPxPerSec ?? 140;
    const paceNormalized = state.paceNormalized ?? 0.4;
    const roadSlope = state.roadSlope ?? 0;
    const isCoasting = Boolean(state.isCoasting);
    const effort = state.effort ?? 0.25;
    const timeSec = state.timeSec ?? 0;
    const headlampAlpha = state.headlampAlpha ?? 0;
    const windStrength = state.windStrength ?? 0.35;
    const rainIntensity = state.rainIntensity ?? 0;
    const snowIntensity = state.snowIntensity ?? 0;
    const lightningFlash = state.lightningFlash ?? 0;
    const heroScale = state.heroScale ?? 1;

    // Synchronize or integrate wheel, crank, and bell states
    if (Number.isFinite(state.wheelAngle)) {
      this.wheelAngle = state.wheelAngle;
    } else if (step > 0) {
      const wheelPx = 24 * Math.max(0.5, heroScale);
      this.wheelAngle += (speedPxPerSec * step) / wheelPx;
    }

    if (Number.isFinite(state.crankAngle)) {
      this.crankAngle = state.crankAngle;
    } else if (step > 0) {
      const wheelPx = 24 * Math.max(0.5, heroScale);
      if (isCoasting) {
        const restAngle = Math.round(this.crankAngle / Math.PI) * Math.PI;
        this.crankAngle += (restAngle - this.crankAngle) * Math.min(1, step * 4.2);
      } else {
        this.crankAngle += ((speedPxPerSec * step) / wheelPx) * 0.72;
      }
    }

    if (Number.isFinite(state.bellPulse)) {
      this.bellPulse = state.bellPulse;
    } else if (step > 0 && this.bellPulse > 0) {
      this.bellPulse = Math.max(0, this.bellPulse - step * 1.45);
    }

    const lean = 0.08 + effort * 0.25 + paceNormalized * 0.14;
    const bobPx = isCoasting
      ? Math.sin(timeSec * 3.1) * 0.8
      : Math.sin(this.crankAngle * 2) * (1.2 + effort * 1.0);
    const bob = bobPx * RIG_SCALE;

    // 1. Pouch spring-damper & 11-node scarf chain integration (when stepping)
    const scarfSpringBobPx = isCoasting
      ? Math.sin(timeSec * 2.4) * 1.1
      : Math.sin(this.crankAngle * 2) * (1.8 + effort * 1.4);

    if (step > 0) {
      const bobVel = (scarfSpringBobPx - this.lastBob) / step;
      this.lastBob = scarfSpringBobPx;

      const pouchAccel =
        -48 * this.pouchOffset - 6.5 * this.pouchVelocity - bobVel * 0.08;
      this.pouchVelocity += pouchAccel * step;
      this.pouchOffset = clamp(
        this.pouchOffset + this.pouchVelocity * step,
        -5,
        6
      );

      this.scarfNodes[0].x = (-4 + lean * 12) * RIG_SCALE;
      this.scarfNodes[0].y = (88 - scarfSpringBobPx * 0.9) * RIG_SCALE;
      this.scarfNodes[0].z = 0;

      const windStep =
        (speedPxPerSec * 0.42 + Math.max(0, windStrength) * 58) *
        step *
        RIG_SCALE;
      const waveFreq = 7.5 + paceNormalized * 8 + windStrength * 3;
      const waveAmp = 1.2 + paceNormalized * 2.1 + windStrength * 1.1;
      const lift =
        -0.35 - paceNormalized * 0.8 + Math.max(-0.4, roadSlope * 2.5);

      for (let i = 1; i < SCARF_NODE_COUNT; i++) {
        const prev = this.scarfNodes[i - 1];
        const node = this.scarfNodes[i];

        const wave = Math.sin(timeSec * waveFreq - i * 0.72) * waveAmp;
        node.x -= windStep * (0.85 + i * 0.06);
        node.y -= (wave * 9.5 + lift * 16) * step * RIG_SCALE;

        const dx = node.x - prev.x;
        const dy = node.y - prev.y;
        const len = Math.hypot(dx, dy) || 1e-4;
        node.x = prev.x + (dx / len) * SCARF_SEGMENT_LENGTH;
        node.y = prev.y + (dy / len) * SCARF_SEGMENT_LENGTH;
        node.z =
          Math.sin(timeSec * waveFreq * 0.65 - i * 0.85) *
          0.024 *
          (i / (SCARF_NODE_COUNT - 1)) *
          (0.45 + Math.min(1.5, Math.max(0, windStrength)) * 0.4);
      }
      this._syncPackedScarf();
    } else {
      // Keep collar pinned if parameters changed while paused
      this.scarfNodes[0].x = (-4 + lean * 12) * RIG_SCALE;
      this.scarfNodes[0].y = (88 - scarfSpringBobPx * 0.9) * RIG_SCALE;
      this._syncPackedScarf();
    }

    // 2. Bicycle frame & crank coordinates (+Y up, 1 unit = 100 rig px)
    const pitchAngle = -Math.atan(roadSlope);
    const bbX = -0.04;
    const bbY = 0.22 - bob * 0.25;
    const crankR = 0.125;

    const nearPedalX = bbX + Math.cos(this.crankAngle) * crankR;
    const nearPedalY = bbY - Math.sin(this.crankAngle) * crankR;
    const farPedalX = bbX + Math.cos(this.crankAngle + Math.PI) * crankR;
    const farPedalY = bbY - Math.sin(this.crankAngle + Math.PI) * crankR;

    const handlebarGripX = 0.11;
    const handlebarGripY = 0.72 - bob * 0.3;
    const headlampFlicker = 0.96 + Math.sin(timeSec * 19.3) * 0.04;

    // 3. Pelican body, neck, head, beak, eye, breath vapor, legs, wings
    const hipX = -0.22 + lean * 0.03;
    const hipY = 0.63 - bob;

    const nearHipX = hipX - 0.01;
    const nearHipY = hipY - 0.02;
    const farHipX = hipX + 0.02;
    const farHipY = hipY - 0.01;

    const nearLegIK = solveLegIK(
      nearHipX,
      nearHipY,
      nearPedalX,
      nearPedalY + 0.022,
      0.29,
      0.31,
      1
    );
    const farLegIK = solveLegIK(
      farHipX,
      farHipY,
      farPedalX,
      farPedalY + 0.022,
      0.29,
      0.31,
      1
    );

    const torsoCenterX = hipX + 0.04 + lean * 0.07;
    const torsoCenterY = hipY + 0.13;
    const torsoTilt = 0.34 - lean * 0.65;

    const tailWag = Math.sin(timeSec * (5 + paceNormalized * 6)) * 0.022;

    const neckBaseX = torsoCenterX + 0.11;
    const neckBaseY = torsoCenterY + 0.08;
    const headNod =
      Math.sin(this.crankAngle * 2 - 0.6) *
      (isCoasting ? 0.006 : 0.017 + effort * 0.015);
    const headAnchorX = neckBaseX + 0.07 + lean * 0.18;
    const headAnchorY = neckBaseY + 0.26 - headNod - lean * 0.09;

    const crestFlutter = Math.sin(timeSec * (8 + paceNormalized * 7)) * 0.022;

    const beakRootX = headAnchorX + 0.08;
    const beakRootY = headAnchorY + 0.02;
    const beakAngle = -(0.06 + lean * 0.22 - (isCoasting ? 0.14 : 0));
    const beakLen = 0.375;
    const jawOpen = effort > 0.65 ? 0.08 : isCoasting ? 0.05 : 0.015;
    const pouchDepth =
      (11.5 + this.pouchOffset + (isCoasting ? 1.4 : 0)) * RIG_SCALE;

    const isBlinking = timeSec % 4.6 > 4.44;
    const eyeSquint = rainIntensity > 0.45 ? 0.58 : 1.0;

    // Cold-weather breath vapor puff emitted from the beak in Winter
    const breathCycle = (timeSec * 0.72) % 1;
    const breathActive = snowIntensity > 0.35 && breathCycle < 0.7;
    const breathProgress = breathActive ? breathCycle / 0.7 : 0;
    const breathAlpha = breathActive
      ? (1 - breathProgress) * 0.32 * snowIntensity
      : 0;

    // Wings: far wing rests steadily on handlebar; near wing flaps when coasting
    const nearWingFlap = isCoasting
      ? (11 + Math.sin(timeSec * 4.2) * 3.5) * RIG_SCALE
      : Math.sin(this.crankAngle * 2) * (effort * 1.4) * RIG_SCALE;

    const nearShoulder = [hipX + 0.06, hipY + 0.12, 0.13];
    const nearWingTip = [
      isCoasting ? handlebarGripX - 0.06 : handlebarGripX,
      handlebarGripY + nearWingFlap,
      0.12,
    ];
    const farShoulder = [hipX + 0.1, hipY + 0.14, -0.13];
    const farWingTip = [handlebarGripX + 0.02, handlebarGripY + 0.01, -0.12];

    const headDirNorm = Math.hypot(0.985, -0.17) || 1;

    this._pose = {
      coordinateSpace: "bicycle-local-yup-right-handed",
      pixelsPerUnit: PIXELS_PER_UNIT,
      timeSec,
      roadSlope,
      pitchAngle,
      lean,
      bob,
      effort,
      paceNormalized,
      speedPxPerSec,
      isCoasting,
      wheelAngle: this.wheelAngle,
      crankAngle: this.crankAngle,
      bellPulse: this.bellPulse,
      headlampAlpha,
      headlampFlicker,
      lightningFlash,

      bicycle: {
        rearWheel: {
          center: [-0.36, 0.24, 0],
          contact: [-0.36, 0, 0],
          radius: 0.24,
          tireRadius: 0.019,
          rimRadius: 0.218,
          hubRadius: 0.036,
          angle: this.wheelAngle,
          spokeCount: 12,
          fenderRadius: 0.272,
          fenderStartAngle: Math.PI * 0.08,
          fenderEndAngle: Math.PI * 0.94,
        },
        frontWheel: {
          center: [0.36, 0.24, 0],
          contact: [0.36, 0, 0],
          radius: 0.24,
          tireRadius: 0.019,
          rimRadius: 0.218,
          hubRadius: 0.036,
          angle: this.wheelAngle,
          spokeCount: 12,
          fenderRadius: 0.272,
          fenderStartAngle: Math.PI * 0.08,
          fenderEndAngle: Math.PI * 0.94,
        },
        frame: {
          bottomBracket: [bbX, bbY, 0],
          seatCluster: [-0.2, 0.56 - bob * 0.35, 0],
          headTubeBottom: [0.26, 0.54 - bob * 0.3, 0],
          headTubeTop: [0.22, 0.68 - bob * 0.3, 0],
          seatPostTop: [-0.225, 0.62 - bob * 0.35, 0],
          saddle: {
            center: [-0.235, 0.625 - bob * 0.35, 0],
            rear: [-0.34, 0.63 - bob * 0.35, 0],
            nose: [-0.13, 0.625 - bob * 0.35, 0],
          },
          stemTop: [0.195, 0.75 - bob * 0.3, 0],
          handlebarGrip: [handlebarGripX, handlebarGripY, 0],
          handlebarGripNear: [handlebarGripX, handlebarGripY, 0.12],
          handlebarGripFar: [handlebarGripX, handlebarGripY, -0.12],
          chainringRadius: 0.072,
        },
        crank: {
          center: [bbX, bbY, 0],
          radius: crankR,
          angle: this.crankAngle,
          nearPedal: [nearPedalX, nearPedalY, 0.08],
          farPedal: [farPedalX, farPedalY, -0.08],
        },
        rack: {
          strutBase: [-0.36, 0.24, 0],
          rearCorner: [-0.48, 0.52 - bob * 0.3, 0],
          stayTop: [-0.42, 0.52 - bob * 0.3, 0],
          frontCorner: [-0.2, 0.52 - bob * 0.3, 0],
        },
        basket: {
          center: [0.355, 0.575 - bob * 0.3, 0],
          topLeft: [0.28, 0.65 - bob * 0.3, 0],
          topRight: [0.44, 0.65 - bob * 0.3, 0],
          bottomLeft: [0.3, 0.5 - bob * 0.3, 0],
          bottomRight: [0.415, 0.5 - bob * 0.3, 0],
          halfExtents: [0.075, 0.075, 0.075],
          parcel: [0.42, 0.68 - bob * 0.3, 0],
        },
        headlamp: {
          pos: [0.3, 0.57 - bob * 0.3, 0],
          lensPos: [0.333, 0.57 - bob * 0.3, 0],
          dir: [0.985 / headDirNorm, -0.17 / headDirNorm, 0],
          alpha: headlampAlpha,
          flicker: headlampFlicker,
          beamRange: 2.65,
          beamConeAngle: 0.21,
        },
        bell: {
          pos: [0.18, 0.755 - bob * 0.3, 0.02],
          radius: 0.027,
          pulse: this.bellPulse,
        },
      },

      pelican: {
        hip: [hipX, hipY, 0],
        torso: {
          center: [torsoCenterX, torsoCenterY, 0],
          radii: [0.225, 0.165, 0.145],
          tiltAngle: torsoTilt,
        },
        tail: {
          base: [hipX - 0.1, hipY + 0.08, 0],
          tip: [hipX - 0.34, hipY + 0.06 - tailWag, 0],
          wag: tailWag,
        },
        neck: {
          base: [neckBaseX, neckBaseY, 0],
          ctrl1: [neckBaseX + 0.12, neckBaseY + 0.09, 0],
          ctrl2: [headAnchorX - 0.14, headAnchorY - 0.12, 0],
          end: [headAnchorX, headAnchorY, 0],
          radius: 0.0675,
          headNod,
        },
        head: {
          center: [headAnchorX + 0.01, headAnchorY + 0.01, 0],
          radii: [0.112, 0.096, 0.092],
          tiltAngle: 0.08 - lean * 0.2,
          crestFlutter,
          crestRoot: [headAnchorX - 0.06, headAnchorY + 0.07, 0],
          crestTip: [headAnchorX - 0.2, headAnchorY + 0.07 - crestFlutter, 0],
        },
        beak: {
          root: [beakRootX, beakRootY, 0],
          angle: beakAngle,
          length: beakLen,
          tip: [
            beakRootX + Math.cos(beakAngle) * beakLen,
            beakRootY + Math.sin(beakAngle) * beakLen,
            0,
          ],
          jawOpen,
          pouchOffset: this.pouchOffset * RIG_SCALE,
          pouchVelocity: this.pouchVelocity * RIG_SCALE,
          pouchDepth,
        },
        eye: {
          pos: [headAnchorX + 0.045, headAnchorY + 0.032, 0.075],
          farPos: [headAnchorX + 0.045, headAnchorY + 0.032, -0.075],
          radius: 0.023,
          isBlinking,
          blinkAmount: isBlinking ? 1 : 0,
          squint: eyeSquint,
        },
        breathVapor: {
          active: breathActive,
          progress: breathProgress,
          pos: [
            beakRootX + 0.28 - breathProgress * 0.26,
            beakRootY + 0.02 + breathProgress * 0.14,
            0,
          ],
          radius: 0.03 + breathProgress * 0.08,
          alpha: breathAlpha,
        },
        nearLeg: {
          hip: [nearHipX, nearHipY, 0.06],
          knee: [nearLegIK.kneeX, nearLegIK.kneeY, 0.065],
          foot: [nearLegIK.footX, nearLegIK.footY, 0.075],
          thighAngle: nearLegIK.thighAngle,
          shinAngle: nearLegIK.shinAngle,
          reachable: nearLegIK.reachable,
        },
        farLeg: {
          hip: [farHipX, farHipY, -0.06],
          knee: [farLegIK.kneeX, farLegIK.kneeY, -0.065],
          foot: [farLegIK.footX, farLegIK.footY, -0.075],
          thighAngle: farLegIK.thighAngle,
          shinAngle: farLegIK.shinAngle,
          reachable: farLegIK.reachable,
        },
        nearWing: {
          shoulder: nearShoulder,
          elbow: [
            (nearShoulder[0] + nearWingTip[0]) * 0.5 - 0.03,
            Math.max(nearShoulder[1], nearWingTip[1]) +
              0.09 +
              nearWingFlap * 0.35,
            0.15,
          ],
          tip: nearWingTip,
          flapOffset: nearWingFlap,
        },
        farWing: {
          shoulder: farShoulder,
          elbow: [
            (farShoulder[0] + farWingTip[0]) * 0.5 - 0.03,
            Math.max(farShoulder[1], farWingTip[1]) + 0.09,
            -0.14,
          ],
          tip: farWingTip,
          flapOffset: 0,
        },
        scarf: {
          nodeCount: SCARF_NODE_COUNT,
          segmentLength: SCARF_SEGMENT_LENGTH,
          collarPos: [this.scarfNodes[0].x, this.scarfNodes[0].y, 0],
          nodes: this.scarfNodes.map((n) => ({ x: n.x, y: n.y, z: n.z })),
          packed: this._packedScarf,
        },
      },
    };

    return this._pose;
  }

  /**
   * Return the most recently computed `HeroPose` (computing an initial pose if
   * `update` has not yet been called).
   * @returns {object}
   */
  getPose() {
    if (!this._pose) {
      return this.update(0, {});
    }
    return this._pose;
  }
}

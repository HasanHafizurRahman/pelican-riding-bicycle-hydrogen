/**
 * @fileoverview Procedural Web Audio soundscape engine for "Pelican & Spokes".
 *
 * Synthesizes filtered pink/brown noise beds (wind, rain, road tire hiss), a
 * dual-oscillator harmonic drone pad, modal generative melody through a warm
 * low-passed feedback delay, bicycle freewheel ratchet clicks, a dual-strike
 * brass bell, and distant low-pass thunder rumbles.
 *
 * Designed to degrade gracefully with zero uncaught errors or queued audio
 * bursts when `AudioContext` is absent, suspended, or blocked by autoplay policy.
 */

const MELODY_PATTERN = Object.freeze([0, 2, 4, 3, 5, 4, 2, 6, 1, 3, 5, 2]);
const BELL_STRIKE_OFFSETS = Object.freeze([0, 0.14]);
const BELL_PARTIALS = Object.freeze([
  { freq: 1960, amp: 0.11, decay: 0.85 },
  { freq: 4280, amp: 0.055, decay: 0.42 },
  { freq: 6590, amp: 0.025, decay: 0.22 },
]);

/**
 * Convert a MIDI note number (69 = A4) to frequency in Hz.
 * @param {number} midi
 * @returns {number}
 */
export function midiToFreq(midi) {
  return 440 * Math.pow(2, (midi - 69) / 12);
}

/**
 * Safely schedule `AudioParam.setTargetAtTime` if value and timing are finite.
 * @param {AudioParam|null|undefined} param
 * @param {number} value
 * @param {number} startTime
 * @param {number} timeConstant
 */
function safeSetTarget(param, value, startTime, timeConstant) {
  if (!param || !Number.isFinite(value) || !Number.isFinite(startTime)) return;
  try {
    param.setTargetAtTime(value, startTime, timeConstant);
  } catch {
    // Ignore errors from closed or invalidated AudioContexts
  }
}

/**
 * Procedural Web Audio synthesizer synced to chapter timeline & riding physics.
 */
export class SoundscapeEngine {
  constructor() {
    this.ctx = null;
    this.masterGain = null;
    this.delaySend = null;
    this.windGain = null;
    this.windFilter = null;
    this.rainGain = null;
    this.rainFilter = null;
    this.tireGain = null;
    this.tireFilter = null;
    this.padOsc1 = null;
    this.padOsc2 = null;
    this.padGain = null;
    this.padFilter = null;
    this.noiseBuffer = null;
    this._persistentSources = [];

    this.enabled = false;
    this.initialized = false;
    this.noteTimer = 0;
    this.stepCounter = 0;
    this.clickAccumulator = 0;
  }

  /**
   * @returns {boolean}
   */
  isEnabled() {
    return this.enabled;
  }

  /**
   * @returns {boolean}
   */
  isRunning() {
    return Boolean(this.enabled && this.ctx && this.ctx.state === "running");
  }

  /**
   * Lazily create the AudioContext + Web Audio graph and resume playback.
   * Safe to call multiple times or in environments where audio is blocked.
   * @returns {boolean} `true` if Web Audio was initialized/enabled, `false` otherwise
   */
  enable() {
    if (typeof window === "undefined") return false;
    const AudioCtx = window.AudioContext || window.webkitAudioContext;
    if (!AudioCtx) return false;

    if (!this.initialized) {
      try {
        this.ctx = new AudioCtx();
        this.setupGraph(this.ctx);
        this.initialized = true;
      } catch {
        this.ctx = null;
        this.initialized = false;
        this.enabled = false;
        return false;
      }
    }

    if (this.ctx && this.ctx.state === "suspended") {
      try {
        Promise.resolve(this.ctx.resume()).catch(() => {});
      } catch {
        // Ignore resume errors when blocked by autoplay policy
      }
    }

    this.enabled = true;
    if (this.masterGain && this.ctx && this.ctx.state !== "closed") {
      try {
        const now = this.ctx.currentTime;
        this.masterGain.gain.cancelScheduledValues(now);
        this.masterGain.gain.setTargetAtTime(0.72, now, 0.12);
      } catch {
        // Ignore parameter scheduling errors on restricted contexts
      }
    }
    return true;
  }

  /**
   * Smoothly mute output without tearing down the audio graph.
   */
  disable() {
    this.enabled = false;
    if (this.masterGain && this.ctx && this.ctx.state !== "closed") {
      try {
        const now = this.ctx.currentTime;
        this.masterGain.gain.cancelScheduledValues(now);
        this.masterGain.gain.setTargetAtTime(1e-4, now, 0.08);
      } catch {
        // Ignore closed context
      }
    }
  }

  /**
   * Toggle soundscape mute state.
   * @returns {boolean} New enabled state
   */
  toggle() {
    if (this.enabled) {
      this.disable();
      return false;
    }
    return this.enable();
  }

  /**
   * Release all audio sources and close the AudioContext.
   */
  dispose() {
    this.enabled = false;
    for (const src of this._persistentSources) {
      try {
        src.stop();
      } catch {
        // Source may already be stopped
      }
      try {
        src.disconnect();
      } catch {
        // Ignore
      }
    }
    this._persistentSources.length = 0;

    if (this.ctx) {
      const ctx = this.ctx;
      this.ctx = null;
      this.initialized = false;
      try {
        Promise.resolve(ctx.close()).catch(() => {});
      } catch {
        // Ignore close errors
      }
    }

    this.masterGain = null;
    this.delaySend = null;
    this.windGain = null;
    this.windFilter = null;
    this.rainGain = null;
    this.rainFilter = null;
    this.tireGain = null;
    this.tireFilter = null;
    this.padOsc1 = null;
    this.padOsc2 = null;
    this.padGain = null;
    this.padFilter = null;
    this.noiseBuffer = null;
  }

  /**
   * Build the full Web Audio synthesis & delay graph on `ctx`.
   * @param {AudioContext} ctx
   */
  setupGraph(ctx) {
    const master = ctx.createGain();
    master.gain.value = 1e-4;
    master.connect(ctx.destination);
    this.masterGain = master;

    // Warm low-passed echo delay bus
    const delay = ctx.createDelay(1);
    delay.delayTime.value = 0.34;
    const delayFilter = ctx.createBiquadFilter();
    delayFilter.type = "lowpass";
    delayFilter.frequency.value = 1850;
    const delayFeedback = ctx.createGain();
    delayFeedback.gain.value = 0.36;
    const delaySend = ctx.createGain();
    delaySend.gain.value = 0.34;

    delaySend.connect(delay);
    delay.connect(delayFilter);
    delayFilter.connect(delayFeedback);
    delayFeedback.connect(delay);
    delayFilter.connect(master);
    this.delaySend = delaySend;

    // 3-second deterministic pink/brown filtered noise bed buffer
    const sampleCount = Math.max(1, Math.floor(ctx.sampleRate * 3));
    const noiseBuffer = ctx.createBuffer(1, sampleCount, ctx.sampleRate);
    const data = noiseBuffer.getChannelData(0);
    let b0 = 0;
    let b1 = 0;
    let b2 = 0;
    let rng = 0x6d2b79f5;
    for (let i = 0; i < sampleCount; i++) {
      rng ^= rng << 13;
      rng ^= rng >>> 17;
      rng ^= rng << 5;
      const white = ((rng >>> 0) / 4294967296) * 2 - 1;
      b0 = 0.997 * b0 + white * 0.029;
      b1 = 0.985 * b1 + white * 0.032;
      b2 = 0.95 * b2 + white * 0.048;
      const sample = (b0 + b1 + b2 + white * 0.06) * 2.2;
      data[i] = Math.max(-1, Math.min(1, sample));
    }
    this.noiseBuffer = noiseBuffer;

    // Wind bed
    const windSrc = ctx.createBufferSource();
    windSrc.buffer = noiseBuffer;
    windSrc.loop = true;
    const windFilter = ctx.createBiquadFilter();
    windFilter.type = "bandpass";
    windFilter.frequency.value = 340;
    windFilter.Q.value = 1.6;
    const windGain = ctx.createGain();
    windGain.gain.value = 0.06;
    windSrc.connect(windFilter);
    windFilter.connect(windGain);
    windGain.connect(master);
    windSrc.start();
    this.windFilter = windFilter;
    this.windGain = windGain;
    this._persistentSources.push(windSrc);

    // Rain bed
    const rainSrc = ctx.createBufferSource();
    rainSrc.buffer = noiseBuffer;
    rainSrc.loop = true;
    const rainFilter = ctx.createBiquadFilter();
    rainFilter.type = "highpass";
    rainFilter.frequency.value = 1600;
    const rainGain = ctx.createGain();
    rainGain.gain.value = 1e-4;
    rainSrc.connect(rainFilter);
    rainFilter.connect(rainGain);
    rainGain.connect(master);
    rainSrc.start();
    this.rainFilter = rainFilter;
    this.rainGain = rainGain;
    this._persistentSources.push(rainSrc);

    // Tire contact bed
    const tireSrc = ctx.createBufferSource();
    tireSrc.buffer = noiseBuffer;
    tireSrc.loop = true;
    const tireFilter = ctx.createBiquadFilter();
    tireFilter.type = "bandpass";
    tireFilter.frequency.value = 220;
    tireFilter.Q.value = 2.4;
    const tireGain = ctx.createGain();
    tireGain.gain.value = 0.02;
    tireSrc.connect(tireFilter);
    tireFilter.connect(tireGain);
    tireGain.connect(master);
    tireSrc.start();
    this.tireFilter = tireFilter;
    this.tireGain = tireGain;
    this._persistentSources.push(tireSrc);

    // Dual-oscillator fifth drone pad
    const padOsc1 = ctx.createOscillator();
    const padOsc2 = ctx.createOscillator();
    padOsc1.type = "triangle";
    padOsc2.type = "sine";
    padOsc1.frequency.value = midiToFreq(50);
    padOsc2.frequency.value = midiToFreq(57);
    const padFilter = ctx.createBiquadFilter();
    padFilter.type = "lowpass";
    padFilter.frequency.value = 460;
    const padGain = ctx.createGain();
    padGain.gain.value = 0.045;
    padOsc1.connect(padFilter);
    padOsc2.connect(padFilter);
    padFilter.connect(padGain);
    padGain.connect(master);
    padOsc1.start();
    padOsc2.start();
    this.padOsc1 = padOsc1;
    this.padOsc2 = padOsc2;
    this.padFilter = padFilter;
    this.padGain = padGain;
    this._persistentSources.push(padOsc1, padOsc2);
  }

  /**
   * Update continuous wind/rain/tire/pad synthesis and trigger discrete clicks
   * and modal melody notes. Safe no-op when disabled or suspended.
   *
   * @param {number} dt Delta time in seconds
   * @param {object} env Timeline sample from `sampleTimeline`
   * @param {number} paceNormalized Normalized riding speed [0..1]
   * @param {boolean} isCoasting Whether the pelican is currently coasting
   * @param {boolean} isPlaying Whether playback is active (ducks audio when paused)
   */
  update(dt, env, paceNormalized, isCoasting, isPlaying) {
    if (!this.enabled || !this.ctx || !this.masterGain) return;
    if (this.ctx.state !== "running") return;

    const now = this.ctx.currentTime;
    if (!isPlaying) {
      safeSetTarget(this.masterGain.gain, 0.08, now, 0.12);
      return;
    }

    const step = Math.min(0.1, Math.max(0, Number.isFinite(dt) ? dt : 0));
    const pace = Math.max(0, Math.min(1, Number.isFinite(paceNormalized) ? paceNormalized : 0));
    const windStrength = Number.isFinite(env?.windStrength) ? env.windStrength : 0.35;
    const waterAlpha = Number.isFinite(env?.waterAlpha) ? env.waterAlpha : 0;
    const rainIntensity = Number.isFinite(env?.rainIntensity) ? env.rainIntensity : 0;
    const snowIntensity = Number.isFinite(env?.snowIntensity) ? env.snowIntensity : 0;
    const ambientWarmth = Number.isFinite(env?.ambientWarmth) ? env.ambientWarmth : 0.5;
    const moteIntensity = Number.isFinite(env?.moteIntensity) ? env.moteIntensity : 0;
    const rootMidi = Number.isFinite(env?.chapter?.rootMidi) ? env.chapter.rootMidi : 62;

    safeSetTarget(this.masterGain.gain, 0.72, now, 0.14);

    if (this.windFilter && this.windGain) {
      const freq = 260 + windStrength * 340 + pace * 240;
      const gain = Math.min(
        0.22,
        0.035 + Math.max(0, windStrength) * 0.065 + waterAlpha * 0.04
      );
      safeSetTarget(this.windFilter.frequency, freq, now, 0.15);
      safeSetTarget(this.windGain.gain, gain, now, 0.15);
    }

    if (this.rainGain && this.rainFilter) {
      safeSetTarget(this.rainGain.gain, rainIntensity * 0.19, now, 0.18);
      safeSetTarget(
        this.rainFilter.frequency,
        1400 + rainIntensity * 600,
        now,
        0.18
      );
    }

    if (this.tireGain && this.tireFilter) {
      const weatherTire = rainIntensity * 0.055 + snowIntensity * 0.025;
      const freq = 180 + pace * 340 + rainIntensity * 950 + snowIntensity * 420;
      const gain = 0.015 + pace * 0.04 + weatherTire;
      safeSetTarget(this.tireFilter.frequency, freq, now, 0.1);
      safeSetTarget(this.tireGain.gain, gain, now, 0.1);
    }

    if (this.padOsc1 && this.padOsc2 && this.padFilter && this.padGain) {
      const padRoot = rootMidi - 12;
      safeSetTarget(this.padOsc1.frequency, midiToFreq(padRoot), now, 0.45);
      safeSetTarget(this.padOsc2.frequency, midiToFreq(padRoot + 7), now, 0.45);
      safeSetTarget(
        this.padFilter.frequency,
        360 + ambientWarmth * 340 + moteIntensity * 280,
        now,
        0.3
      );
      safeSetTarget(this.padGain.gain, 0.04 + moteIntensity * 0.035, now, 0.3);
    }

    if (step <= 0) return;

    const clickRate = isCoasting ? 11 + pace * 10 : 2.5 + pace * 3.5;
    this.clickAccumulator += step * clickRate;
    if (this.clickAccumulator >= 1) {
      this.clickAccumulator %= 1;
      this.playFreewheelClick(isCoasting);
    }

    const noteInterval = Math.max(0.19, 0.56 - pace * 0.28 + snowIntensity * 0.14);
    this.noteTimer += step;
    if (this.noteTimer >= noteInterval) {
      this.noteTimer %= noteInterval;
      this.playGenerativeNote(env, pace, isCoasting);
    }
  }

  /**
   * Trigger a crisp bicycle freewheel ratchet click.
   * @param {boolean} isCoasting
   */
  playFreewheelClick(isCoasting) {
    if (!this.isRunning() || !this.masterGain) return;
    try {
      const now = this.ctx.currentTime;
      const osc = this.ctx.createOscillator();
      const gain = this.ctx.createGain();
      osc.type = "triangle";
      osc.frequency.setValueAtTime(isCoasting ? 2650 : 1480, now);
      osc.frequency.exponentialRampToValueAtTime(520, now + 0.016);
      gain.gain.setValueAtTime(isCoasting ? 0.016 : 0.008, now);
      gain.gain.exponentialRampToValueAtTime(1e-4, now + 0.018);

      osc.connect(gain);
      gain.connect(this.masterGain);
      osc.onended = () => {
        try {
          osc.disconnect();
          gain.disconnect();
        } catch {
          // Ignore
        }
      };
      osc.start(now);
      osc.stop(now + 0.02);
    } catch {
      // Guard against suspended/closing audio context races
    }
  }

  /**
   * Play the next modal generative melody tone routed through dry + delay buses.
   * @param {object} env
   * @param {number} paceNormalized
   * @param {boolean} isCoasting
   */
  playGenerativeNote(env, paceNormalized, isCoasting) {
    if (!this.isRunning() || !this.masterGain || !this.delaySend) return;
    const chapter = env?.chapter;
    if (!chapter || !Array.isArray(chapter.scaleNotes) || chapter.scaleNotes.length === 0) {
      return;
    }

    const stepIdx = this.stepCounter;
    this.stepCounter += 1;

    const noteChoice = MELODY_PATTERN[stepIdx % MELODY_PATTERN.length] % chapter.scaleNotes.length;
    const octShift = stepIdx % 8 === 0 ? 12 : stepIdx % 5 === 0 ? -12 : 0;
    const midi = chapter.rootMidi + chapter.scaleNotes[noteChoice] + (isCoasting ? 12 : octShift);

    if (paceNormalized < 0.3 && this.stepCounter % 3 === 1) return;

    try {
      const now = this.ctx.currentTime;
      const freq = midiToFreq(midi);
      const oscMain = this.ctx.createOscillator();
      const oscHarm = this.ctx.createOscillator();
      const envGain = this.ctx.createGain();
      const filter = this.ctx.createBiquadFilter();
      const harmGain = this.ctx.createGain();

      if (chapter.index === 4) {
        oscMain.type = "sine";
        oscHarm.type = "triangle";
        oscHarm.frequency.value = freq * 2;
        filter.frequency.value = 3200;
      } else if (chapter.index === 3) {
        oscMain.type = "sawtooth";
        oscHarm.type = "sine";
        oscHarm.frequency.value = freq * 0.5;
        filter.frequency.value = 900 + paceNormalized * 700;
      } else if (chapter.index === 2) {
        oscMain.type = "triangle";
        oscHarm.type = "sine";
        oscHarm.frequency.value = freq * 2;
        filter.frequency.value = 1600;
      } else {
        oscMain.type = "sine";
        oscHarm.type = "triangle";
        oscHarm.frequency.value = freq * 1.002;
        filter.frequency.value = 2100;
      }

      oscMain.frequency.setValueAtTime(freq, now);
      filter.type = "lowpass";

      const duration = chapter.index === 4 || chapter.index === 5 ? 1.45 : 0.72;
      const peakAmp = 0.055 + paceNormalized * 0.025;
      envGain.gain.setValueAtTime(1e-4, now);
      envGain.gain.linearRampToValueAtTime(peakAmp, now + 0.014);
      envGain.gain.exponentialRampToValueAtTime(1e-4, now + duration);

      harmGain.gain.value = 0.25;

      oscMain.connect(filter);
      oscHarm.connect(harmGain);
      harmGain.connect(filter);
      filter.connect(envGain);
      envGain.connect(this.masterGain);
      envGain.connect(this.delaySend);

      oscMain.onended = () => {
        try {
          oscMain.disconnect();
          oscHarm.disconnect();
          harmGain.disconnect();
          filter.disconnect();
          envGain.disconnect();
        } catch {
          // Ignore
        }
      };

      oscMain.start(now);
      oscHarm.start(now);
      oscMain.stop(now + duration + 0.05);
      oscHarm.stop(now + duration + 0.05);
    } catch {
      // Ignore scheduling errors when suspended/closing
    }
  }

  /**
   * Synthesize a distant low-passed thunder rumble triggered by lightning.
   * @param {number} [intensity=0.85]
   */
  triggerThunder(intensity = 0.85) {
    if (!this.isRunning() || !this.masterGain || !this.noiseBuffer) return;
    const safeIntensity = Math.max(0, Math.min(1.5, Number.isFinite(intensity) ? intensity : 0.85));
    if (safeIntensity <= 0.01) return;

    try {
      const start = this.ctx.currentTime + 0.14;
      const src = this.ctx.createBufferSource();
      src.buffer = this.noiseBuffer;

      const filter = this.ctx.createBiquadFilter();
      filter.type = "lowpass";
      filter.frequency.setValueAtTime(190, start);
      filter.frequency.exponentialRampToValueAtTime(52, start + 2.4);

      const gain = this.ctx.createGain();
      gain.gain.setValueAtTime(1e-4, start);
      gain.gain.linearRampToValueAtTime(0.32 * safeIntensity, start + 0.16);
      gain.gain.exponentialRampToValueAtTime(1e-4, start + 2.6);

      src.connect(filter);
      filter.connect(gain);
      gain.connect(this.masterGain);
      src.onended = () => {
        try {
          src.disconnect();
          filter.disconnect();
          gain.disconnect();
        } catch {
          // Ignore
        }
      };
      src.start(start);
      src.stop(start + 2.7);
    } catch {
      // Ignore audio scheduling failure
    }
  }

  /**
   * Synthesize the bicycle's signature dual-strike brass bell ("ring-ring").
   */
  ringBell() {
    if (!this.enabled || !this.ctx || !this.masterGain || !this.delaySend) return;
    if (this.ctx.state === "suspended") {
      try {
        Promise.resolve(this.ctx.resume()).catch(() => {});
      } catch {
        // Ignore
      }
    }
    if (this.ctx.state !== "running") return;

    try {
      const now = this.ctx.currentTime;
      for (const offset of BELL_STRIKE_OFFSETS) {
        const strikeAt = now + offset;
        for (const partial of BELL_PARTIALS) {
          const osc = this.ctx.createOscillator();
          const gain = this.ctx.createGain();
          osc.type = "sine";
          osc.frequency.setValueAtTime(partial.freq, strikeAt);

          gain.gain.setValueAtTime(1e-4, strikeAt);
          gain.gain.linearRampToValueAtTime(partial.amp, strikeAt + 0.004);
          gain.gain.exponentialRampToValueAtTime(1e-4, strikeAt + partial.decay);

          osc.connect(gain);
          gain.connect(this.masterGain);
          gain.connect(this.delaySend);
          osc.onended = () => {
            try {
              osc.disconnect();
              gain.disconnect();
            } catch {
              // Ignore
            }
          };
          osc.start(strikeAt);
          osc.stop(strikeAt + partial.decay + 0.04);
        }
      }
    } catch {
      // Ignore audio scheduling failure
    }
  }
}

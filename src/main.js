/**
 * @fileoverview Application entrypoint for "Pelican & Spokes" (WebGL2 + Web Audio).
 *
 * Reads query parameters (`?autostart=1`, `?chapter=0..5`, `?pace=auto|slow|fast`,
 * `?quality=1|2|3`, `?debug=0..4`), instantiates Cinema UI, SoundscapeEngine,
 * PelicanRig, StormController, and WebGLFilmRenderer, runs the animation loop,
 * and exposes `window.__PELICAN_DEBUG__` for automated verification.
 */

import { CHAPTERS, CHAPTER_COUNT, sampleTimeline, wrapPhase } from './core/chapters.js';
import { sampleTerrain, computePaceState, StormController } from './core/physics.js';
import { PelicanRig } from './core/pelicanRig.js';
import { SoundscapeEngine } from './audio/soundscape.js';
import { createCinemaUI } from './ui/hud.js';
import {
  WebGLFilmRenderer,
  computeHeroViewMetrics,
  normalizeQualityTier,
  normalizeDebugMode,
} from './render/webglRenderer.js';

const BASE_LOOP_DURATION_SEC = 96;
const SNAPSHOT_INTERVAL_SEC = 0.16; // ~6.25 Hz HUD updates

/**
 * Parse URL query parameters with safe defaults.
 */
function parseBootParams() {
  if (typeof window === 'undefined') {
    return {
      autostart: false,
      chapterIndex: null,
      paceMode: 'auto',
      quality: 1,
      debugMode: 0,
    };
  }

  const params = new URLSearchParams(window.location.search);
  const autostart = params.get('autostart') === '1';

  let chapterIndex = null;
  const rawChapter = params.get('chapter');
  if (rawChapter !== null && rawChapter !== '') {
    const asNum = Number(rawChapter);
    if (Number.isFinite(asNum)) {
      chapterIndex = ((Math.floor(asNum) % CHAPTER_COUNT) + CHAPTER_COUNT) % CHAPTER_COUNT;
    } else {
      const slug = rawChapter.trim().toLowerCase();
      const found = CHAPTERS.findIndex((c) => c.id === slug);
      if (found >= 0) chapterIndex = found;
    }
  }

  const rawPace = (params.get('pace') || 'auto').trim().toLowerCase();
  const paceMode =
    rawPace === 'slow' || rawPace === 'fast' || rawPace === 'auto' ? rawPace : 'auto';

  const quality = normalizeQualityTier(params.get('quality') ?? 1);
  const debugMode = normalizeDebugMode(params.get('debug') ?? 0);

  return { autostart, chapterIndex, paceMode, quality, debugMode };
}

class PelicanFilmController {
  /**
   * @param {HTMLElement} rootEl
   * @param {ReturnType<typeof parseBootParams>} boot
   */
  constructor(rootEl, boot) {
    this.rootEl = rootEl;
    this.boot = boot;

    this.hasStarted = boot.autostart;
    this.isPlaying = boot.autostart;
    this.paceMode = boot.paceMode;
    this.quality = boot.quality;
    this.debugMode = boot.debugMode;
    this.hudHidden = false;

    this.loopPhase =
      boot.chapterIndex !== null ? boot.chapterIndex / CHAPTER_COUNT + 0.025 : 0.02;
    this.worldX = 0;
    this.timeSec = 0;
    this.wheelAngle = 0;
    this.crankAngle = 0;
    this.bellPulse = 0;

    this.fpsEma = 0;
    this.snapshotTimer = 0;
    this.fpsSlowSec = 0;
    this.fpsFastSec = 0;
    this.needsRedraw = true;
    this.rafId = null;
    this.lastTimestamp = 0;
    this.disposed = false;
    this.initError = null;

    this.cssWidth = 1280;
    this.cssHeight = 720;
    this.dpr = 1;

    this.audio = new SoundscapeEngine();
    this.rig = new PelicanRig();
    this.storm = new StormController();
    this.renderer = null;

    this.lastEnv = sampleTimeline(this.loopPhase);
    this.lastTerrain = sampleTerrain(
      this.worldX,
      this.lastEnv.terrainAmplitude,
      this.lastEnv.terrainFrequency
    );
    this.lastPaceState = computePaceState(
      this.lastEnv,
      this.lastTerrain.slope,
      this.timeSec,
      this.paceMode
    );
    this.lastStormState = this.storm.update(0, this.lastEnv, this.timeSec);
    this.lastHeroPose = this.rig.getPose();

    this.ui = createCinemaUI(rootEl, {
      chapters: CHAPTERS,
      onStart: (withSound) => this.startFilm(withSound),
      onTogglePlay: () => this.togglePlay(),
      onToggleAudio: () => this.toggleAudio(),
      onRingBell: () => this.ringBell(),
      onPaceChange: (mode) => this.setPaceMode(mode),
      onChapterSelect: (idx) => this.jumpToChapter(idx),
      onScrub: (phase) => this.scrubToPhase(phase),
      onQualityChange: (q) => this.setQuality(q),
      onDebugModeChange: (d) => this.setDebugMode(d),
      onHudToggle: (hidden) => {
        this.hudHidden = Boolean(hidden);
        this.emitSnapshot();
      },
    });

    this._handleResize = this._handleResize.bind(this);
    this._tick = this._tick.bind(this);
  }

  async mount() {
    this._handleResize();
    window.addEventListener('resize', this._handleResize);
    this.emitSnapshot();

    try {
      this.renderer = new WebGLFilmRenderer(this.ui.canvas, {
        quality: this.quality,
        debugMode: this.debugMode,
        onContextLost: () => {
          this.ui.showFallbackBanner('WebGL2 context lost. Waiting for GPU restore…');
        },
        onContextRestored: () => {
          this.ui.showFallbackBanner('');
          this.needsRedraw = true;
          this.renderFrame();
        },
      });
    } catch (err) {
      this.initError = err?.message || String(err);
      console.error('[PelicanFilmController] WebGL2 initialization failed:', err);
      this.ui.showFallbackBanner(
        'WebGL2 is required to display Pelican & Spokes, but your browser/GPU did not provide a WebGL2 context.'
      );
      this.emitSnapshot();
      return;
    }

    if (this.hasStarted) {
      await this._ensureRendererReady();
    }
  }

  async _ensureRendererReady() {
    if (this.disposed || this.initError) return false;
    if (this.renderer?.ready) return true;
    if (this._initPromise) return this._initPromise;

    this._initPromise = (async () => {
      try {
        await this.renderer.init({
          cssWidth: this.cssWidth,
          cssHeight: this.cssHeight,
          dpr: this.dpr,
          onProgress: (done, total) => {
            this.shaderProgress = done < total ? `Preparing shaders… ${done}/${total}` : '';
            this.emitSnapshot();
          },
        });
      } catch (err) {
        this.initError = err?.message || String(err);
        console.error('[PelicanFilmController] Shader loading/compilation failed:', err);
        this.ui.showFallbackBanner(
          `Shader pipeline error: ${this.initError}`
        );
        this.emitSnapshot();
        return false;
      }

      if (this.disposed) return false;

      this.needsRedraw = true;
      this.renderFrame();
      this.emitSnapshot();

      if (this.rafId === null) {
        this.lastTimestamp = performance.now();
        this.rafId = requestAnimationFrame(this._tick);
      }
      return true;
    })();

    return this._initPromise;
  }

  dispose() {
    if (this.disposed) return;
    this.disposed = true;
    if (this.rafId !== null) {
      cancelAnimationFrame(this.rafId);
      this.rafId = null;
    }
    window.removeEventListener('resize', this._handleResize);
    this.renderer?.dispose();
    this.audio.dispose();
    this.ui.dispose();
  }

  startFilm(withSound) {
    this.hasStarted = true;
    this.isPlaying = true;
    if (withSound) {
      this.audio.enable();
    }
    this.needsRedraw = true;
    this.emitSnapshot();
    this._ensureRendererReady();
  }

  togglePlay() {
    if (!this.hasStarted) {
      this.hasStarted = true;
      this.isPlaying = true;
      this._ensureRendererReady();
    } else {
      this.isPlaying = !this.isPlaying;
    }
    this.needsRedraw = true;
    this.emitSnapshot();
  }

  toggleAudio() {
    this.audio.toggle();
    this.emitSnapshot();
  }

  setPaceMode(mode) {
    if (mode !== 'auto' && mode !== 'slow' && mode !== 'fast') return;
    this.paceMode = mode;
    this.needsRedraw = true;
    this.emitSnapshot();
  }

  jumpToChapter(index) {
    const n = Number(index);
    if (!Number.isFinite(n)) return;
    const clamped = ((Math.floor(n) % CHAPTER_COUNT) + CHAPTER_COUNT) % CHAPTER_COUNT;
    this.loopPhase = clamped / CHAPTER_COUNT + 0.015;
    this.needsRedraw = true;
    if (!this.isPlaying) {
      this.updateSimulation(0);
      this.renderFrame();
    }
    this.emitSnapshot();
  }

  scrubToPhase(phase) {
    this.loopPhase = wrapPhase(phase);
    this.needsRedraw = true;
    if (!this.isPlaying) {
      this.updateSimulation(0);
      this.renderFrame();
    }
    this.emitSnapshot();
  }

  setQuality(quality) {
    const next = normalizeQualityTier(quality);
    this.quality = this.renderer ? this.renderer.setQuality(next) : next;
    this.fpsEma = 0;
    this.fpsSlowSec = 0;
    this.fpsFastSec = 0;
    this.needsRedraw = true;
    if (!this.isPlaying) {
      this.renderFrame();
    }
    this.emitSnapshot();
  }

  setDebugMode(debugMode) {
    const next = normalizeDebugMode(debugMode);
    this.debugMode = this.renderer ? this.renderer.setDebugMode(next) : next;
    this.needsRedraw = true;
    if (!this.isPlaying) {
      this.renderFrame();
    }
    this.emitSnapshot();
  }

  ringBell() {
    this.bellPulse = 1.0;
    this.rig.triggerBell();
    this.audio.ringBell();
    this.needsRedraw = true;
    if (!this.isPlaying) {
      this.updateSimulation(0);
      this.renderFrame();
    }
  }

  _handleResize() {
    const rect = this.ui.canvas.getBoundingClientRect();
    this.cssWidth = Math.max(320, Math.round(rect.width || window.innerWidth || 1280));
    this.cssHeight = Math.max(240, Math.round(rect.height || window.innerHeight || 720));
    this.dpr = Math.max(1.0, Math.min(2.0, window.devicePixelRatio || 1));
    this.needsRedraw = true;
  }

  /**
   * Advance simulation state by `dt` seconds (pass `0` when paused to re-sample).
   * @param {number} dt
   */
  updateSimulation(dt) {
    const env = sampleTimeline(this.loopPhase);
    const terrain = sampleTerrain(this.worldX, env.terrainAmplitude, env.terrainFrequency);
    const paceState = computePaceState(env, terrain.slope, this.timeSec, this.paceMode);
    const heroMetrics = computeHeroViewMetrics(this.cssWidth, this.cssHeight, terrain.yOffset);
    const heroScaleForRoll = 3.6 * heroMetrics.heroScale;

    if (dt > 0) {
      this.timeSec += dt;
      const loopRate = (1.0 / BASE_LOOP_DURATION_SEC) * (0.78 + paceState.paceNormalized * 0.44);
      this.loopPhase = wrapPhase(this.loopPhase + dt * loopRate);

      const dist = paceState.speedPxPerSec * dt;
      this.worldX += dist;

      const wheelPx = 24.0 * Math.max(0.5, heroScaleForRoll);
      this.wheelAngle += dist / wheelPx;
      if (paceState.isCoasting) {
        const restAngle = Math.round(this.crankAngle / Math.PI) * Math.PI;
        this.crankAngle += (restAngle - this.crankAngle) * Math.min(1.0, dt * 4.2);
      } else {
        this.crankAngle += (dist / wheelPx) * 0.72;
      }
    }

    if (dt > 0 && this.bellPulse > 0) {
      this.bellPulse = Math.max(0, this.bellPulse - dt * 1.45);
      this.needsRedraw = true;
    }

    const stormState = this.storm.update(dt, env, this.timeSec);
    if (dt > 0 && stormState.triggered) {
      this.audio.triggerThunder(stormState.intensity);
    }

    const heroPose = this.rig.update(dt, {
      wheelAngle: this.wheelAngle,
      crankAngle: this.crankAngle,
      bellPulse: this.bellPulse,
      speedPxPerSec: paceState.speedPxPerSec,
      paceNormalized: paceState.paceNormalized,
      roadSlope: terrain.slope,
      isCoasting: paceState.isCoasting,
      effort: paceState.effort,
      timeSec: this.timeSec,
      headlampAlpha: env.headlampAlpha,
      windStrength: env.windStrength,
      rainIntensity: env.rainIntensity,
      snowIntensity: env.snowIntensity,
      lightningFlash: stormState.intensity,
      heroScale: heroScaleForRoll,
    });

    this.lastEnv = env;
    this.lastTerrain = terrain;
    this.lastPaceState = paceState;
    this.lastStormState = stormState;
    this.lastHeroPose = heroPose;
  }

  renderFrame() {
    if (!this.renderer || !this.renderer.ready) return;
    this.renderer.render(
      this.lastEnv,
      this.lastTerrain,
      this.lastPaceState,
      this.lastStormState,
      this.lastHeroPose,
      {
        cssWidth: this.cssWidth,
        cssHeight: this.cssHeight,
        dpr: this.dpr,
        worldX: this.worldX,
      }
    );
    this.needsRedraw = false;
  }

  _tick(timestamp) {
    if (this.disposed) return;

    if (typeof document !== 'undefined' && document.hidden) {
      this.lastTimestamp = timestamp;
      this.rafId = requestAnimationFrame(this._tick);
      return;
    }

    const rawDt = (timestamp - this.lastTimestamp) / 1000;
    this.lastTimestamp = timestamp;
    const safeRawDt = Number.isFinite(rawDt) && rawDt > 0 ? rawDt : 1 / 60;
    const dt = Math.min(0.05, Math.max(0.001, safeRawDt));

    const frameCount = this.renderer?.frameCount ?? 0;
    if (this.isPlaying && frameCount > 3 && rawDt >= 0.004 && rawDt < 0.5) {
      const instFps = Math.min(240, 1.0 / rawDt);
      this.fpsEma = this.fpsEma === 0 ? instFps : this.fpsEma + (instFps - this.fpsEma) * 0.12;

      if (this.renderer?.ready && frameCount > 24) {
        if (this.fpsEma < 48) {
          this.fpsSlowSec += safeRawDt;
          this.fpsFastSec = 0;
          const thresholdSec = this.fpsEma < 36 ? 0.75 : 1.1;
          const stepDown = this.fpsEma < 36 ? 0.14 : 0.09;
          if (this.fpsSlowSec >= thresholdSec) {
            this.fpsSlowSec = 0;
            this.renderer.setAdaptiveScale(this.renderer.adaptiveScale - stepDown);
          }
        } else if (this.fpsEma >= 57 && this.renderer.adaptiveScale < 0.999) {
          this.fpsFastSec += safeRawDt;
          this.fpsSlowSec = 0;
          if (this.fpsFastSec >= 4.0) {
            this.fpsFastSec = 0;
            this.renderer.setAdaptiveScale(this.renderer.adaptiveScale + 0.06);
          }
        } else {
          this.fpsSlowSec = 0;
          this.fpsFastSec = 0;
        }
      }
    }

    if (this.isPlaying) {
      this.updateSimulation(dt);
      this.renderFrame();
    } else if (this.needsRedraw) {
      this.updateSimulation(0);
      this.renderFrame();
    }

    this.audio.update(
      dt,
      this.lastEnv,
      this.lastPaceState.paceNormalized,
      this.lastPaceState.isCoasting,
      this.isPlaying
    );

    this.snapshotTimer += dt;
    if (this.snapshotTimer >= SNAPSHOT_INTERVAL_SEC) {
      this.snapshotTimer = 0;
      this.emitSnapshot();
    }

    this.rafId = requestAnimationFrame(this._tick);
  }

  emitSnapshot() {
    const env = this.lastEnv || sampleTimeline(this.loopPhase);
    const pace = this.lastPaceState;
    const renderTier = this.renderer?.renderTier || '';

    this.ui.update({
      hasStarted: this.hasStarted,
      isPlaying: this.isPlaying,
      audioEnabled: this.audio.isEnabled(),
      paceMode: this.paceMode,
      loopPhase: this.loopPhase,
      chapterIndex: env.chapterIndex,
      chapterId: env.chapter.id,
      chapterTitle: env.chapter.title,
      season: env.chapter.season,
      timeOfDay: env.chapter.timeOfDay,
      weatherLabel: env.chapter.weatherLabel,
      paceLabel: this.shaderProgress || pace?.paceLabel || 'Steady Cruise',
      speedKmh: pace?.speedKmh ?? 18,
      quality: this.quality,
      debugMode: this.debugMode,
      fps: this.fpsEma,
      renderTier,
      hudHidden: this.hudHidden,
    });
  }

  /**
   * Build read-only debug telemetry interface for `window.__PELICAN_DEBUG__`.
   */
  createDebugInterface() {
    const self = this;
    const api = {
      get ready() {
        return Boolean(self.renderer?.ready);
      },
      get error() {
        return self.initError;
      },
      get hasStarted() {
        return self.hasStarted;
      },
      get isPlaying() {
        return self.isPlaying;
      },
      get audioEnabled() {
        return self.audio.isEnabled();
      },
      get paceMode() {
        return self.paceMode;
      },
      get quality() {
        return self.quality;
      },
      get debugMode() {
        return self.debugMode;
      },
      get hudHidden() {
        return self.hudHidden;
      },
      get loopPhase() {
        return self.loopPhase;
      },
      get chapterIndex() {
        return self.lastEnv?.chapterIndex ?? 0;
      },
      get chapterId() {
        return self.lastEnv?.chapter?.id ?? 'dawn-flats';
      },
      get worldX() {
        return self.worldX;
      },
      get timeSec() {
        return self.timeSec;
      },
      get fps() {
        return Math.round(self.fpsEma * 10) / 10;
      },
      get frameCount() {
        return self.renderer?.frameCount ?? 0;
      },
      get renderTier() {
        return self.renderer?.renderTier ?? null;
      },
      get heroPose() {
        return self.lastHeroPose;
      },
      get env() {
        return self.lastEnv;
      },
      getDiagnostics() {
        return self.renderer
          ? self.renderer.getDiagnostics()
          : { ready: false, error: self.initError };
      },
      jumpToChapter(index) {
        self.jumpToChapter(index);
      },
      setDebugMode(mode) {
        self.setDebugMode(mode);
      },
      setQuality(quality) {
        self.setQuality(quality);
      },
      setPaceMode(mode) {
        self.setPaceMode(mode);
      },
      scrubToPhase(phase) {
        self.scrubToPhase(phase);
      },
      ringBell() {
        self.ringBell();
      },
      togglePlay() {
        self.togglePlay();
      },
      startFilm(withSound = false) {
        self.startFilm(Boolean(withSound));
      },
      renderNow() {
        self.updateSimulation(0);
        self.renderFrame();
      },
    };
    return Object.freeze(api);
  }
}

function boot() {
  const rootEl = document.getElementById('pelican-root');
  if (!rootEl) return;

  const bootParams = parseBootParams();
  const controller = new PelicanFilmController(rootEl, bootParams);

  if (typeof window !== 'undefined') {
    window.__PELICAN_DEBUG__ = controller.createDebugInterface();
    window.addEventListener('pagehide', () => controller.dispose(), { once: true });
  }

  controller.mount();
}

if (typeof document !== 'undefined') {
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', boot, { once: true });
  } else {
    boot();
  }
}

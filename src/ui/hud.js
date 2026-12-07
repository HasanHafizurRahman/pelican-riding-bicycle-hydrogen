/**
 * Cinema HUD & Intro Overlay Controller for Pelican & Spokes.
 * Preserves the original dataset contract (`data-state`, `data-chapter`,
 * `data-pace`, `data-audio`), keyboard shortcuts, and mobile responsiveness,
 * while adding WebGL2 Quality tier, Debug View, Cinema HUD toggle, and
 * fallback diagnostics.
 */

export const DEFAULT_CHAPTERS = Object.freeze([
  { id: 'dawn-flats', index: 0, title: 'Dawn Salt Flats' },
  { id: 'summer-meadows', index: 1, title: 'Sunlit Terraces' },
  { id: 'autumn-gale', index: 2, title: 'Amber Wind Ridge' },
  { id: 'monsoon-causeway', index: 3, title: 'Monsoon Sea-Wall' },
  { id: 'winter-bridge', index: 4, title: 'Starlit Snowbridge' },
  { id: 'cloudsea-dream', index: 5, title: 'Cloudsea Levitation' },
]);

export const QUALITY_TIERS = Object.freeze([
  { value: 1, key: 'low', label: 'Low' },
  { value: 2, key: 'medium', label: 'Medium' },
  { value: 3, key: 'high', label: 'High' },
]);

export const DEBUG_VIEWS = Object.freeze([
  { value: 0, key: 'final', label: 'Final' },
  { value: 1, key: 'normals', label: 'Normals' },
  { value: 2, key: 'depth', label: 'Depth' },
  { value: 3, key: 'lighting', label: 'Lighting' },
  { value: 4, key: 'steps', label: 'SDF/Steps' },
]);

const PACE_OPTIONS = Object.freeze([
  { value: 'auto', label: 'Auto Pace' },
  { value: 'slow', label: 'Slow' },
  { value: 'fast', label: 'Fast' },
]);

const QUALITY_KEY_TO_TIER = Object.freeze({
  low: 1,
  medium: 2,
  med: 2,
  high: 3,
});

const DEBUG_KEY_TO_MODE = Object.freeze({
  final: 0,
  normals: 1,
  depth: 2,
  lighting: 3,
  steps: 4,
  sdf: 4,
});

/**
 * Normalizes a quality tier input (1..3 or 'low'|'medium'|'high') to 1|2|3.
 * @param {number|string|undefined|null} value
 * @returns {1|2|3|null}
 */
function normalizeQuality(value) {
  if (typeof value === 'number' && Number.isFinite(value)) {
    const rounded = Math.round(value);
    if (rounded >= 1 && rounded <= 3) return /** @type {1|2|3} */ (rounded);
    return null;
  }
  if (typeof value === 'string') {
    const trimmed = value.trim().toLowerCase();
    if (trimmed in QUALITY_KEY_TO_TIER) return QUALITY_KEY_TO_TIER[trimmed];
    const num = Number(trimmed);
    if (Number.isFinite(num) && num >= 1 && num <= 3) {
      return /** @type {1|2|3} */ (Math.round(num));
    }
  }
  return null;
}

/**
 * Normalizes a debug mode input (0..4 or key name) to 0..4.
 * @param {number|string|undefined|null} value
 * @returns {0|1|2|3|4|null}
 */
function normalizeDebugMode(value) {
  if (typeof value === 'number' && Number.isFinite(value)) {
    const rounded = Math.round(value);
    if (rounded >= 0 && rounded <= 4) return /** @type {0|1|2|3|4} */ (rounded);
    return null;
  }
  if (typeof value === 'string') {
    const trimmed = value.trim().toLowerCase();
    if (trimmed in DEBUG_KEY_TO_MODE) return DEBUG_KEY_TO_MODE[trimmed];
    const num = Number(trimmed);
    if (Number.isFinite(num) && num >= 0 && num <= 4) {
      return /** @type {0|1|2|3|4} */ (Math.round(num));
    }
  }
  return null;
}

/**
 * Returns true if keyboard shortcuts should be skipped because focus is inside
 * an editable input, select, or textarea.
 * @param {EventTarget|null} target
 * @returns {boolean}
 */
function isEditableTarget(target) {
  if (!target || typeof target !== 'object') return false;
  const el = /** @type {HTMLElement} */ (target);
  const tag = el.tagName;
  if (!tag) return false;
  if (tag === 'TEXTAREA' || tag === 'SELECT' || el.isContentEditable) return true;
  if (tag === 'INPUT') {
    const inputType = String(/** @type {HTMLInputElement} */ (el).type || '').toLowerCase();
    return inputType !== 'range' && inputType !== 'button' && inputType !== 'checkbox';
  }
  return false;
}

/**
 * Sets textContent only when changed to avoid unnecessary DOM mutations.
 * @param {Element|null} el
 * @param {string} nextText
 */
function setTextIfChanged(el, nextText) {
  if (el && el.textContent !== nextText) {
    el.textContent = nextText;
  }
}

/**
 * Builds a button element with class, label, and dataset attributes.
 * @param {{ className: string, text: string, dataset?: Record<string, string>, ariaLabel?: string }} opts
 * @returns {HTMLButtonElement}
 */
function makeButton({ className, text, dataset, ariaLabel }) {
  const btn = document.createElement('button');
  btn.type = 'button';
  btn.className = className;
  btn.textContent = text;
  if (ariaLabel) btn.setAttribute('aria-label', ariaLabel);
  if (dataset) {
    for (const [k, v] of Object.entries(dataset)) {
      btn.dataset[k] = v;
    }
  }
  return btn;
}

/**
 * Creates the full Cinema UI inside `rootEl`.
 *
 * @param {HTMLElement} rootEl - Container element (`#pelican-root`).
 * @param {Object} [callbacks]
 * @param {(withSound: boolean) => void} [callbacks.onStart]
 * @param {() => void} [callbacks.onTogglePlay]
 * @param {() => void} [callbacks.onToggleAudio]
 * @param {() => void} [callbacks.onRingBell]
 * @param {(paceMode: 'auto'|'slow'|'fast') => void} [callbacks.onPaceChange]
 * @param {(chapterIndex: number) => void} [callbacks.onChapterSelect]
 * @param {(loopPhase: number) => void} [callbacks.onScrub]
 * @param {(quality: 1|2|3) => void} [callbacks.onQualityChange]
 * @param {(debugMode: 0|1|2|3|4) => void} [callbacks.onDebugModeChange]
 * @param {(hudHidden: boolean) => void} [callbacks.onHudToggle]
 * @param {Array<{ id: string, title: string }>} [callbacks.chapters]
 * @returns {{
 *   canvas: HTMLCanvasElement,
 *   update: (snapshot: Object) => void,
 *   showFallbackBanner: (msg: string|null|undefined) => void,
 *   dispose: () => void,
 * }}
 */
export function createCinemaUI(rootEl, callbacks = {}) {
  if (!rootEl || typeof rootEl.appendChild !== 'function') {
    throw new Error('createCinemaUI requires a valid root HTMLElement');
  }

  const chapters =
    Array.isArray(callbacks.chapters) && callbacks.chapters.length > 0
      ? callbacks.chapters
      : DEFAULT_CHAPTERS;

  const autostart =
    typeof window !== 'undefined' &&
    new URLSearchParams(window.location.search).get('autostart') === '1';

  let disposed = false;
  let hasStarted = autostart;
  let hudHidden = false;
  let activeQuality = 2;
  let activeDebugMode = 0;
  let isScrubbing = false;
  let lastScrubAt = 0;
  let bellTimeoutId = null;

  // 1. Canvas
  const canvas = document.createElement('canvas');
  canvas.className = 'film-canvas';
  canvas.setAttribute('aria-label', 'Pelican riding bicycle procedural short film');
  rootEl.appendChild(canvas);

  // 2. Fallback / Diagnostic Banner
  const fallbackBanner = document.createElement('div');
  fallbackBanner.className = 'fallback-banner';
  fallbackBanner.setAttribute('role', 'status');
  fallbackBanner.setAttribute('aria-live', 'polite');

  const fallbackDot = document.createElement('span');
  fallbackDot.className = 'fallback-dot';
  fallbackDot.setAttribute('aria-hidden', 'true');

  const fallbackMsgEl = document.createElement('span');
  fallbackMsgEl.className = 'fallback-message';

  const fallbackDismissBtn = makeButton({
    className: 'fallback-dismiss',
    text: '\u00d7',
    ariaLabel: 'Dismiss notice',
  });

  fallbackBanner.append(fallbackDot, fallbackMsgEl, fallbackDismissBtn);
  rootEl.appendChild(fallbackBanner);

  // 3. Intro Title Card Overlay
  const introOverlay = document.createElement('div');
  introOverlay.className = 'intro-overlay';
  introOverlay.style.display = autostart ? 'none' : 'flex';
  introOverlay.setAttribute('aria-hidden', autostart ? 'true' : 'false');
  introOverlay.innerHTML = `
    <div class="intro-inner">
      <p class="intro-kicker">Procedural Short Film &middot; WebGL2 &amp; Web Audio</p>
      <h1 class="intro-title">Pelican &amp; Spokes</h1>
      <p class="intro-desc">An endless cycling voyage through dawn salt flats, sunlit hills, autumn gales, monsoon rain, starlit snow, and floating cloudseas.</p>
      <div class="intro-actions">
        <button type="button" id="btn-start-sound" class="btn-primary">Begin with Sound</button>
        <button type="button" id="btn-start-silent" class="btn-ghost">Watch Silently</button>
      </div>
      <p class="intro-shortcuts">Space Play/Pause &middot; M Sound &middot; B Bell &middot; 1&ndash;6 Chapters &middot; H Cinema HUD &middot; V Debug</p>
    </div>
  `;
  rootEl.appendChild(introOverlay);

  // 4. Cinema HUD
  const hud = document.createElement('div');
  hud.className = 'cinema-hud';
  hud.innerHTML = `
    <header class="hud-top">
      <div class="hud-chapter">
        <span id="hud-chapter-title" class="chapter-title">Dawn Salt Flats</span>
        <span id="hud-chapter-meta" class="chapter-meta">Spring &middot; Dawn &middot; Morning Mist</span>
      </div>
      <div class="hud-top-right">
        <div class="hud-pace-readout" id="hud-pace-meta">Steady Cruise &middot; 18 km/h</div>
        <div class="hud-perf-badge" id="hud-perf-badge" aria-live="off"></div>
        <button type="button" id="btn-hud-toggle" class="btn-hud-compact" aria-pressed="false" title="Toggle unobstructed Cinema mode (H)">Hide HUD &middot; H</button>
      </div>
    </header>
    <footer class="hud-bottom">
      <div class="scrubber-wrap">
        <input id="loop-scrubber" type="range" min="0" max="1000" value="20" aria-label="Film loop timeline" />
        <div class="chapter-stops" id="chapter-stops"></div>
      </div>
      <div class="controls-row">
        <div class="controls-group" role="group" aria-label="Playback controls">
          <button type="button" id="btn-play" class="ctrl-btn">Pause</button>
          <button type="button" id="btn-sound" class="ctrl-btn" aria-pressed="false">Sound Off</button>
          <button type="button" id="btn-bell" class="ctrl-btn">Ring Bell</button>
        </div>
        <div class="controls-group" id="pace-group" role="group" aria-label="Riding pace"></div>
      </div>
      <div class="controls-row controls-row-secondary">
        <div class="controls-cluster">
          <span class="cluster-label">Quality</span>
          <div class="segmented-group" id="quality-group" role="group" aria-label="Render quality"></div>
        </div>
        <div class="controls-cluster">
          <span class="cluster-label">View</span>
          <div class="segmented-group" id="debug-group" role="group" aria-label="Debug view"></div>
        </div>
      </div>
    </footer>
  `;
  rootEl.appendChild(hud);

  // 5. Corner Restore Pill (for unobstructed Cinema mode)
  const restorePill = makeButton({
    className: 'hud-restore-pill',
    text: 'Show HUD \u00b7 H',
    ariaLabel: 'Show Cinema HUD',
  });
  restorePill.id = 'btn-hud-restore';
  rootEl.appendChild(restorePill);

  // Query wired controls
  const startSoundBtn = /** @type {HTMLButtonElement} */ (introOverlay.querySelector('#btn-start-sound'));
  const startSilentBtn = /** @type {HTMLButtonElement} */ (introOverlay.querySelector('#btn-start-silent'));
  const chapterTitleEl = /** @type {HTMLElement} */ (hud.querySelector('#hud-chapter-title'));
  const chapterMetaEl = /** @type {HTMLElement} */ (hud.querySelector('#hud-chapter-meta'));
  const paceMetaEl = /** @type {HTMLElement} */ (hud.querySelector('#hud-pace-meta'));
  const perfBadgeEl = /** @type {HTMLElement} */ (hud.querySelector('#hud-perf-badge'));
  const scrubber = /** @type {HTMLInputElement} */ (hud.querySelector('#loop-scrubber'));
  const chapterStopsEl = /** @type {HTMLElement} */ (hud.querySelector('#chapter-stops'));
  const playBtn = /** @type {HTMLButtonElement} */ (hud.querySelector('#btn-play'));
  const soundBtn = /** @type {HTMLButtonElement} */ (hud.querySelector('#btn-sound'));
  const bellBtn = /** @type {HTMLButtonElement} */ (hud.querySelector('#btn-bell'));
  const hudToggleBtn = /** @type {HTMLButtonElement} */ (hud.querySelector('#btn-hud-toggle'));
  const paceGroupEl = /** @type {HTMLElement} */ (hud.querySelector('#pace-group'));
  const qualityGroupEl = /** @type {HTMLElement} */ (hud.querySelector('#quality-group'));
  const debugGroupEl = /** @type {HTMLElement} */ (hud.querySelector('#debug-group'));

  // Populate Chapter Stops
  const chapterStopButtons = chapters.map((ch, idx) => {
    const btn = makeButton({
      className: 'chapter-stop-btn',
      text: ch.title,
      dataset: { chapterIndex: String(idx), chapterId: ch.id },
    });
    btn.addEventListener('click', () => {
      callbacks.onChapterSelect?.(idx);
    });
    chapterStopsEl.appendChild(btn);
    return btn;
  });

  // Populate Pace Buttons
  const paceButtons = PACE_OPTIONS.map((opt) => {
    const btn = makeButton({
      className: `ctrl-btn${opt.value === 'auto' ? ' active' : ''}`,
      text: opt.label,
      dataset: { pace: opt.value },
    });
    btn.setAttribute('aria-pressed', opt.value === 'auto' ? 'true' : 'false');
    btn.addEventListener('click', () => {
      callbacks.onPaceChange?.(opt.value);
    });
    paceGroupEl.appendChild(btn);
    return btn;
  });

  // Populate Quality Buttons (1=Low, 2=Medium, 3=High)
  const qualityButtons = QUALITY_TIERS.map((tier) => {
    const isDefault = tier.value === activeQuality;
    const btn = makeButton({
      className: `ctrl-btn ctrl-btn-compact${isDefault ? ' active' : ''}`,
      text: tier.label,
      dataset: { quality: String(tier.value), qualityKey: tier.key },
    });
    btn.setAttribute('aria-pressed', isDefault ? 'true' : 'false');
    btn.addEventListener('click', () => {
      syncQualityButtons(tier.value);
      callbacks.onQualityChange?.(tier.value);
    });
    qualityGroupEl.appendChild(btn);
    return btn;
  });

  // Populate Debug View Buttons (0=Final, 1=Normals, 2=Depth, 3=Lighting, 4=SDF/Steps)
  const debugButtons = DEBUG_VIEWS.map((view) => {
    const isDefault = view.value === activeDebugMode;
    const btn = makeButton({
      className: `ctrl-btn ctrl-btn-compact${isDefault ? ' active' : ''}`,
      text: view.label,
      dataset: { debug: String(view.value), debugKey: view.key },
    });
    btn.setAttribute('aria-pressed', isDefault ? 'true' : 'false');
    btn.addEventListener('click', () => {
      syncDebugButtons(view.value);
      callbacks.onDebugModeChange?.(view.value);
    });
    debugGroupEl.appendChild(btn);
    return btn;
  });

  function syncQualityButtons(tier) {
    activeQuality = tier;
    rootEl.dataset.quality = String(tier);
    for (const btn of qualityButtons) {
      const match = Number(btn.dataset.quality) === tier;
      btn.classList.toggle('active', match);
      btn.setAttribute('aria-pressed', match ? 'true' : 'false');
    }
  }

  function syncDebugButtons(mode) {
    activeDebugMode = mode;
    rootEl.dataset.debug = String(mode);
    for (const btn of debugButtons) {
      const match = Number(btn.dataset.debug) === mode;
      btn.classList.toggle('active', match);
      btn.setAttribute('aria-pressed', match ? 'true' : 'false');
    }
  }

  function setHudHidden(hidden) {
    hudHidden = Boolean(hidden);
    rootEl.dataset.hud = hudHidden ? 'hidden' : 'visible';
    hudToggleBtn.setAttribute('aria-pressed', hudHidden ? 'true' : 'false');
  }

  function toggleHudHidden() {
    setHudHidden(!hudHidden);
    callbacks.onHudToggle?.(hudHidden);
  }

  function triggerBellFeedback() {
    bellBtn.classList.remove('is-ringing');
    // Force reflow so rapid bell rings re-trigger cleanly.
    void bellBtn.offsetWidth;
    bellBtn.classList.add('is-ringing');
    if (bellTimeoutId !== null) clearTimeout(bellTimeoutId);
    bellTimeoutId = setTimeout(() => {
      bellBtn.classList.remove('is-ringing');
      bellTimeoutId = null;
    }, 320);
  }

  function showFallbackBanner(msg) {
    if (disposed) return;
    if (!msg) {
      fallbackBanner.classList.remove('is-visible');
      setTextIfChanged(fallbackMsgEl, '');
      return;
    }
    setTextIfChanged(fallbackMsgEl, String(msg));
    fallbackBanner.classList.add('is-visible');
  }

  // Initial dataset state
  rootEl.dataset.state = autostart ? 'playing' : 'intro';
  rootEl.dataset.chapter = chapters[0]?.id || 'dawn-flats';
  rootEl.dataset.pace = 'auto';
  rootEl.dataset.audio = 'off';
  rootEl.dataset.quality = String(activeQuality);
  rootEl.dataset.debug = String(activeDebugMode);
  rootEl.dataset.hud = 'visible';

  // Wire button & scrubber handlers
  startSoundBtn.addEventListener('click', () => callbacks.onStart?.(true));
  startSilentBtn.addEventListener('click', () => callbacks.onStart?.(false));
  playBtn.addEventListener('click', () => callbacks.onTogglePlay?.());
  soundBtn.addEventListener('click', () => callbacks.onToggleAudio?.());
  bellBtn.addEventListener('click', () => {
    triggerBellFeedback();
    callbacks.onRingBell?.();
  });
  hudToggleBtn.addEventListener('click', toggleHudHidden);
  restorePill.addEventListener('click', () => {
    setHudHidden(false);
    callbacks.onHudToggle?.(false);
  });
  fallbackDismissBtn.addEventListener('click', () => showFallbackBanner(''));

  const handleScrubStart = () => {
    isScrubbing = true;
  };
  const handleScrubEnd = () => {
    isScrubbing = false;
  };
  const handleScrubInput = () => {
    lastScrubAt = Date.now();
    callbacks.onScrub?.(Number(scrubber.value) / 1000);
  };

  scrubber.addEventListener('pointerdown', handleScrubStart);
  scrubber.addEventListener('input', handleScrubInput);
  scrubber.addEventListener('change', handleScrubEnd);
  window.addEventListener('pointerup', handleScrubEnd);
  window.addEventListener('pointercancel', handleScrubEnd);

  // Keyboard shortcuts
  const handleKeyDown = (e) => {
    if (disposed || e.defaultPrevented) return;
    if (e.ctrlKey || e.metaKey || e.altKey) return;
    if (isEditableTarget(e.target)) return;

    if (e.code === 'Space') {
      e.preventDefault();
      callbacks.onTogglePlay?.();
      return;
    }

    const key = e.key;
    if (key === 'm' || key === 'M') {
      callbacks.onToggleAudio?.();
    } else if (key === 'b' || key === 'B') {
      triggerBellFeedback();
      callbacks.onRingBell?.();
    } else if (key >= '1' && key <= '6') {
      const idx = Number(key) - 1;
      if (idx < chapters.length) {
        callbacks.onChapterSelect?.(idx);
      }
    } else if (key === 'h' || key === 'H') {
      if (hasStarted) toggleHudHidden();
    } else if (key === 'Escape' && hudHidden && hasStarted) {
      setHudHidden(false);
      callbacks.onHudToggle?.(false);
    } else if (key === 'v' || key === 'V' || key === 'd' || key === 'D') {
      const step = e.shiftKey ? DEBUG_VIEWS.length - 1 : 1;
      const nextMode = /** @type {0|1|2|3|4} */ ((activeDebugMode + step) % DEBUG_VIEWS.length);
      syncDebugButtons(nextMode);
      callbacks.onDebugModeChange?.(nextMode);
    }
  };
  window.addEventListener('keydown', handleKeyDown);

  /**
   * Synchronizes the DOM with the latest engine snapshot.
   * @param {Object} snapshot
   */
  function update(snapshot) {
    if (disposed || !snapshot) return;

    hasStarted = Boolean(snapshot.hasStarted);
    const isPlaying = Boolean(snapshot.isPlaying);
    const audioEnabled = Boolean(snapshot.audioEnabled);
    const paceMode = snapshot.paceMode || 'auto';

    rootEl.dataset.state = hasStarted ? (isPlaying ? 'playing' : 'paused') : 'intro';
    if (snapshot.chapterId) rootEl.dataset.chapter = String(snapshot.chapterId);
    rootEl.dataset.pace = String(paceMode);
    rootEl.dataset.audio = audioEnabled ? 'on' : 'off';

    if (typeof snapshot.hudHidden === 'boolean' && snapshot.hudHidden !== hudHidden) {
      setHudHidden(snapshot.hudHidden);
    }

    introOverlay.style.display = hasStarted ? 'none' : 'flex';
    introOverlay.setAttribute('aria-hidden', hasStarted ? 'true' : 'false');

    const nextQuality = normalizeQuality(snapshot.quality ?? snapshot.qualityTier);
    if (nextQuality !== null && nextQuality !== activeQuality) {
      syncQualityButtons(nextQuality);
    }

    const nextDebug = normalizeDebugMode(snapshot.debugMode);
    if (nextDebug !== null && nextDebug !== activeDebugMode) {
      syncDebugButtons(nextDebug);
    }

    if (snapshot.chapterTitle) {
      setTextIfChanged(chapterTitleEl, String(snapshot.chapterTitle));
    }
    if (snapshot.season || snapshot.timeOfDay || snapshot.weatherLabel) {
      const metaParts = [snapshot.season, snapshot.timeOfDay, snapshot.weatherLabel].filter(Boolean);
      setTextIfChanged(chapterMetaEl, metaParts.join(' \u00b7 '));
    }
    if (snapshot.paceLabel || Number.isFinite(snapshot.speedKmh)) {
      const speedText = Number.isFinite(snapshot.speedKmh) ? `${Math.round(snapshot.speedKmh)} km/h` : '';
      const paceParts = [snapshot.paceLabel, speedText].filter(Boolean);
      setTextIfChanged(paceMetaEl, paceParts.join(' \u00b7 '));
    }

    // Subtle FPS / render-tier badge
    const qualityMeta = QUALITY_TIERS.find((t) => t.value === activeQuality);
    const badgeParts = [];
    if (typeof snapshot.fps === 'number' && Number.isFinite(snapshot.fps) && snapshot.fps > 0) {
      badgeParts.push(`${Math.round(snapshot.fps)} FPS`);
    }
    if (snapshot.renderTier) {
      badgeParts.push(String(snapshot.renderTier));
    }
    if (qualityMeta && (badgeParts.length > 0 || snapshot.quality !== undefined)) {
      badgeParts.push(qualityMeta.label);
    }
    setTextIfChanged(perfBadgeEl, badgeParts.join(' \u00b7 '));

    if (
      !isScrubbing &&
      Date.now() - lastScrubAt > 150 &&
      typeof snapshot.loopPhase === 'number' &&
      Number.isFinite(snapshot.loopPhase)
    ) {
      const clamped = Math.max(0, Math.min(1, snapshot.loopPhase));
      const targetVal = String(Math.round(clamped * 1000));
      if (scrubber.value !== targetVal) scrubber.value = targetVal;
    }

    setTextIfChanged(playBtn, isPlaying ? 'Pause' : 'Play');
    playBtn.setAttribute('aria-label', isPlaying ? 'Pause film' : 'Play film');

    setTextIfChanged(soundBtn, audioEnabled ? 'Sound On' : 'Sound Off');
    soundBtn.setAttribute('aria-pressed', audioEnabled ? 'true' : 'false');
    soundBtn.classList.toggle('is-toggle-on', audioEnabled);

    if (typeof snapshot.chapterIndex === 'number') {
      chapterStopButtons.forEach((btn, idx) => {
        const isCurrent = idx === snapshot.chapterIndex;
        btn.classList.toggle('active', isCurrent);
        if (isCurrent) {
          btn.setAttribute('aria-current', 'true');
        } else {
          btn.removeAttribute('aria-current');
        }
      });
    }

    paceButtons.forEach((btn) => {
      const isCurrent = btn.dataset.pace === paceMode;
      btn.classList.toggle('active', isCurrent);
      btn.setAttribute('aria-pressed', isCurrent ? 'true' : 'false');
    });
  }

  /**
   * Unmounts event listeners and removes UI nodes created by createCinemaUI.
   */
  function dispose() {
    if (disposed) return;
    disposed = true;
    window.removeEventListener('keydown', handleKeyDown);
    window.removeEventListener('pointerup', handleScrubEnd);
    window.removeEventListener('pointercancel', handleScrubEnd);
    if (bellTimeoutId !== null) {
      clearTimeout(bellTimeoutId);
      bellTimeoutId = null;
    }
    canvas.remove();
    fallbackBanner.remove();
    introOverlay.remove();
    hud.remove();
    restorePill.remove();
  }

  return {
    canvas,
    update,
    showFallbackBanner,
    dispose,
  };
}

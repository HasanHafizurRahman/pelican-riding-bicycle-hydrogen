/**
 * @fileoverview Multi-pass WebGL2 film renderer for "Pelican & Spokes".
 *
 * Pipeline (FXC-safe modular linear HDR passes):
 *   1. Pass 1A-1E (`sky` -> `clouds` -> `terrain` -> `props` -> `road`) -> `worldFBO`
 *   2. Pass 2A-2C (`hero_bike` -> `hero_pelican` -> `vfx`) -> `auxFBO`
 *   3. Pass 3 (`bloom.frag.glsl`) -> 3..5-mip pyramid
 *   4. Pass 4 (`post.frag.glsl`)  -> Default framebuffer (AgX/AgX-Punchy + linearToSrgb + TPDF dither)
 */

const QUALITY_CONFIG = Object.freeze({
  1: Object.freeze({ tier: 1, key: 'low', label: 'Low', bloomMips: 2, maxW: 854, maxH: 480, maxDispW: 1280, maxDispH: 720, getScale: () => 0.62 }),
  2: Object.freeze({ tier: 2, key: 'medium', label: 'Medium', bloomMips: 2, maxW: 960, maxH: 540, maxDispW: 1280, maxDispH: 720, getScale: () => 0.72 }),
  3: Object.freeze({ tier: 3, key: 'high', label: 'High', bloomMips: 3, maxW: 1024, maxH: 576, maxDispW: 1280, maxDispH: 720, getScale: (dpr) => Math.min(0.90, dpr * 0.68) }),
});

const SHARED_UNIFORM_NAMES = Object.freeze([
  'uResolution',
  'uTime',
  'uFrame',
  'uQuality',
  'uDebugMode',
  'uWorldX',
  'uLoopPhase',
  'uTerrainAmp',
  'uTerrainFreq',
  'uCamShake',
  'uWeights',
  'uSkyTop',
  'uSkyMid',
  'uSkyHorizon',
  'uSunColor',
  'uSunDir',
  'uSunElevation',
  'uMoonAlpha',
  'uStarAlpha',
  'uAuroraAlpha',
  'uCloudTint',
  'uCloudLit',
  'uCloudDensity',
  'uFarMountain',
  'uMidMountain',
  'uNearHill',
  'uRoadTop',
  'uRoadEdge',
  'uWaterAlpha',
  'uWaterTint',
  'uAccentLight',
  'uFogAlpha',
  'uWindStrength',
  'uRainIntensity',
  'uSnowIntensity',
  'uPetalIntensity',
  'uLeafIntensity',
  'uMoteIntensity',
  'uAmbientWarmth',
  'uLightningFlash',
  'uLightningX',
  'uLightningSeed',
  'uHeroOrigin',
  'uHeroScale',
  'uHeroPitch',
  'uHeroLean',
  'uHeroBob',
  'uHeroEffort',
  'uPaceNorm',
  'uIsCoasting',
  'uWheelAngle',
  'uCrankAngle',
  'uPelvisPos',
  'uTorsoData',
  'uNeckBez01',
  'uNeckBez23',
  'uHeadData',
  'uBeakData',
  'uPouchEye',
  'uEyePos',
  'uNearLeg',
  'uFarLeg',
  'uNearWing',
  'uFarWing',
  'uScarfNodes',
  'uHeadlampData',
  'uHeadlampDir',
  'uBellData',
  'uBreathData',
]);

const EXTRA_UNIFORM_NAMES = Object.freeze([
  'uSceneTex',
  'uBikeTex',
  'uHeroTex',
  'uInputTex',
  'uBloomTex',
  'uTexelSize',
  'uDstTexelSize',
  'uBloomStage',
  'uBloomThreshold',
  'uBloomKnee',
  'uBloomRadius',
  'uBloomScatter',
  'uBloomIntensity',
  'uExposure',
]);

const VIEW_PX_SCALE = 2.0 / 720.0;
const PIXELS_PER_UNIT = 100.0;

/**
 * Clamp and normalize a quality tier (1..3 or 'low'|'medium'|'high').
 * @param {number|string} value
 * @returns {1|2|3}
 */
export function normalizeQualityTier(value) {
  if (typeof value === 'string') {
    const k = value.trim().toLowerCase();
    if (k === 'low' || k === '1') return 1;
    if (k === 'high' || k === '3') return 3;
    if (k === 'medium' || k === 'med' || k === '2') return 2;
  }
  const n = Number(value);
  if (Number.isFinite(n)) {
    const r = Math.round(n);
    if (r <= 1) return 1;
    if (r >= 3) return 3;
    return 2;
  }
  return 2;
}

/**
 * Clamp and normalize a debug view mode (0..4).
 * @param {number|string} value
 * @returns {0|1|2|3|4}
 */
export function normalizeDebugMode(value) {
  if (typeof value === 'string') {
    const k = value.trim().toLowerCase();
    if (k === 'final' || k === '0') return 0;
    if (k === 'normals' || k === '1') return 1;
    if (k === 'depth' || k === '2') return 2;
    if (k === 'lighting' || k === '3') return 3;
    if (k === 'steps' || k === 'sdf' || k === '4') return 4;
  }
  const n = Number(value);
  if (Number.isFinite(n)) {
    const r = Math.max(0, Math.min(4, Math.round(n)));
    return /** @type {0|1|2|3|4} */ (r);
  }
  return 0;
}

/**
 * Compute shared `uHeroOrigin` (pixelToView space) and `uHeroScale`
 * consistent across `world.frag.glsl`, `hero.frag.glsl`, and `pelicanRig.js`.
 *
 * @param {number} cssWidth
 * @param {number} cssHeight
 * @param {number} [terrainYOffset=0]
 * @returns {{ originX: number, originY: number, heroScale: number, aspect: number }}
 */
export function computeHeroViewMetrics(cssWidth, cssHeight, terrainYOffset = 0) {
  const w = Math.max(320, cssWidth || 1280);
  const h = Math.max(240, cssHeight || 720);
  const aspect = w / h;
  const heroFracX = w < 640 ? 0.36 : 0.38;
  const originX = (2.0 * heroFracX - 1.0) * aspect;
  const originY = -0.36 - (Number.isFinite(terrainYOffset) ? terrainYOffset : 0) * VIEW_PX_SCALE;

  const refRigScale = Math.max(0.86, Math.min(1.42, (h / 720.0) * 1.18));
  const rawViewScale = (2.0 * PIXELS_PER_UNIT * refRigScale) / h;
  const heroScale = Math.max(0.24, Math.min(Math.min(0.38, aspect * 0.55), rawViewScale));

  return { originX, originY, heroScale, aspect };
}

/**
 * Concatenate shader segments while preserving a 1-based line map for error reporting.
 * @param {Array<{ name: string, source: string }>} segments
 */
function concatenateShaderSegments(segments) {
  const ranges = [];
  const chunks = [];
  let cursorLine = 1;

  for (const seg of segments) {
    if (!seg.source) continue;
    const normalized = seg.source.replace(/\r\n/g, '\n');
    const lines = normalized.split('\n');
    ranges.push({
      name: seg.name,
      startLine: cursorLine,
      endLine: cursorLine + lines.length - 1,
      lines,
    });
    chunks.push(normalized);
    cursorLine += lines.length;
  }

  return {
    source: chunks.join('\n'),
    ranges,
  };
}

/**
 * Map a WebGL GLSL compiler info log onto the original concatenated shader segments.
 * @param {string} programName
 * @param {string} rawLog
 * @param {Array<{ name: string, startLine: number, endLine: number, lines: string[] }>} ranges
 * @returns {string[]}
 */
function mapCompilerLogLines(programName, rawLog, ranges) {
  if (!rawLog) return [];
  const lines = rawLog.split(/\r?\n/).filter((l) => l.trim().length > 0);
  const mapped = [];

  for (const entry of lines) {
    const match = entry.match(/(?:ERROR|WARNING):\s*\d+:(\d+)|^\s*\d+\((\d+)\)/i);
    if (!match) {
      mapped.push(`[${programName}] ${entry}`);
      continue;
    }
    const concatLine = Number(match[1] || match[2]);
    const seg = ranges.find((r) => concatLine >= r.startLine && concatLine <= r.endLine);
    if (!seg) {
      mapped.push(`[${programName}] concat:${concatLine}: ${entry}`);
      continue;
    }
    const localLine = concatLine - seg.startLine + 1;
    const snippet = (seg.lines[localLine - 1] || '').trim();
    mapped.push(
      `[${programName}] ${seg.name}:${localLine} (concat:${concatLine}) ${entry}${
        snippet ? ` | ${snippet}` : ''
      }`
    );
  }
  return mapped;
}

/**
 * Fetch a shader file as UTF-8 text.
 * @param {string} url
 * @param {boolean} [optional=false]
 * @returns {Promise<string>}
 */
async function fetchShaderSource(url, optional = false) {
  const resp = await fetch(url, { cache: 'no-store' });
  if (!resp.ok) {
    if (optional && resp.status === 404) return '';
    throw new Error(`Failed to fetch shader "${url}" (HTTP ${resp.status})`);
  }
  return resp.text();
}

export class WebGLFilmRenderer {
  /**
   * @param {HTMLCanvasElement} canvas
   * @param {object} [options]
   * @param {string} [options.shaderBaseUrl='./src/shaders']
   * @param {1|2|3|string} [options.quality=2]
   * @param {0|1|2|3|4|string} [options.debugMode=0]
   * @param {boolean} [options.preserveDrawingBuffer=false]
   * @param {(e: Event) => void} [options.onContextLost]
   * @param {() => void} [options.onContextRestored]
   */
  constructor(canvas, options = {}) {
    if (!canvas || typeof canvas.getContext !== 'function') {
      throw new Error('WebGLFilmRenderer requires a valid HTMLCanvasElement.');
    }

    this.canvas = canvas;
    this.options = options;
    this.shaderBaseUrl = String(options.shaderBaseUrl || './src/shaders').replace(/\/+$/, '');
    this.quality = normalizeQualityTier(options.quality ?? 2);
    this.debugMode = normalizeDebugMode(options.debugMode ?? 0);

    const contextAttrs = {
      alpha: false,
      antialias: false,
      depth: false,
      stencil: false,
      powerPreference: 'high-performance',
    };
    if (options.preserveDrawingBuffer) {
      contextAttrs.preserveDrawingBuffer = true;
    }

    const gl = canvas.getContext('webgl2', contextAttrs);
    if (!gl) {
      const err = new Error(
        'WebGL2 is unavailable in this browser or hardware configuration.'
      );
      err.code = 'WEBGL2_UNAVAILABLE';
      throw err;
    }

    this.gl = gl;
    this.disposed = false;
    this.ready = false;
    this.contextLost = Boolean(gl.isContextLost && gl.isContextLost());
    this.frameCount = 0;

    this.shaderSources = null;
    this.emptyVao = null;
    this.programs = {};
    this.worldFBO = null;
    this.auxFBO = null;
    this.heroFBO = null;
    this.skyFBO = null;
    this.skyAuxFBO = null;
    this.bloomMips = [];

    this.renderFormat = null;
    this.renderTier = 'HDR16F';
    this.extensions = {};

    this.dimensions = {
      cssWidth: 0,
      cssHeight: 0,
      dpr: 1,
      canvasWidth: 0,
      canvasHeight: 0,
      renderWidth: 0,
      renderHeight: 0,
      qualityScale: 0.9,
      bloomMipCount: 4,
    };

    this._weightsBuf = new Float32Array(6);
    this._defaultScarfBuf = new Float32Array(33);
    this.adaptiveScale = 1.0;
    this._prevHeroScissor = null;
    this._skyDirty = true;
    this._skyFrameToggle = 0;
    this._lastSkyLoopPhase = -1;

    this.diagnostics = {
      ready: false,
      contextLost: this.contextLost,
      renderTier: 'HDR16F',
      fboFormat: 'RGBA16F',
      bloomMipCount: QUALITY_CONFIG[this.quality].bloomMips,
      quality: this.quality,
      debugMode: this.debugMode,
      frameCount: 0,
      extensions: {},
      webglInfo: {},
      dimensions: { ...this.dimensions },
      programs: {},
      errors: [],
    };

    this._onContextLost = (e) => {
      e.preventDefault();
      this.contextLost = true;
      this.diagnostics.contextLost = true;
      this.diagnostics.errors.push('WebGL2 context lost.');
      this.options.onContextLost?.(e);
    };

    this._onContextRestored = () => {
      this.contextLost = false;
      this.diagnostics.contextLost = false;
      this._reinitializeAfterContextRestore()
        .then(() => {
          this.options.onContextRestored?.();
        })
        .catch((err) => {
          console.error('[WebGLFilmRenderer] Context restore failed:', err);
        });
    };

    canvas.addEventListener('webglcontextlost', this._onContextLost);
    canvas.addEventListener('webglcontextrestored', this._onContextRestored);

    this._detectCapabilities();
  }

  /**
   * Detect GPU/WebGL2 extensions and probe HDR float render-target support.
   * @private
   */
  _detectCapabilities() {
    const gl = this.gl;
    const extHalfColor = gl.getExtension('EXT_color_buffer_half_float');
    const extFloatColor = gl.getExtension('EXT_color_buffer_float');
    const extHalfLinear = gl.getExtension('OES_texture_half_float_linear');
    const extFloatLinear = gl.getExtension('OES_texture_float_linear');
    this.parallelCompileExt = gl.getExtension('KHR_parallel_shader_compile');

    this.extensions = {
      EXT_color_buffer_half_float: Boolean(extHalfColor),
      EXT_color_buffer_float: Boolean(extFloatColor),
      OES_texture_half_float_linear: Boolean(extHalfLinear),
      OES_texture_float_linear: Boolean(extFloatLinear),
      KHR_parallel_shader_compile: Boolean(this.parallelCompileExt),
    };

    const debugInfo = gl.getExtension('WEBGL_debug_renderer_info');
    this.diagnostics.extensions = { ...this.extensions };
    this.diagnostics.webglInfo = {
      vendor: debugInfo
        ? gl.getParameter(debugInfo.UNMASKED_VENDOR_WEBGL)
        : gl.getParameter(gl.VENDOR),
      renderer: debugInfo
        ? gl.getParameter(debugInfo.UNMASKED_RENDERER_WEBGL)
        : gl.getParameter(gl.RENDERER),
      version: gl.getParameter(gl.VERSION),
      shadingLanguageVersion: gl.getParameter(gl.SHADING_LANGUAGE_VERSION),
      maxTextureSize: gl.getParameter(gl.MAX_TEXTURE_SIZE),
    };

    // Probe RGBA16F first (core linear-filterable in WebGL2 when color-buffer extension present)
    const candidates = [];
    if (extHalfColor || extFloatColor) {
      candidates.push({
        name: 'RGBA16F',
        tier: 'HDR16F',
        internalFormat: gl.RGBA16F,
        format: gl.RGBA,
        type: gl.HALF_FLOAT,
        isFloat: true,
      });
    }
    if (extFloatColor && extFloatLinear) {
      candidates.push({
        name: 'RGBA32F',
        tier: 'HDR32F',
        internalFormat: gl.RGBA32F,
        format: gl.RGBA,
        type: gl.FLOAT,
        isFloat: true,
      });
    }
    candidates.push({
      name: 'RGBA8',
      tier: 'LDR8',
      internalFormat: gl.RGBA8,
      format: gl.RGBA,
      type: gl.UNSIGNED_BYTE,
      isFloat: false,
    });

    this.renderFormat = candidates[candidates.length - 1];
    for (const cand of candidates) {
      if (this._probeRenderTargetFormat(cand)) {
        this.renderFormat = cand;
        break;
      }
    }

    this.renderTier = this.renderFormat.tier;
    this.diagnostics.renderTier = this.renderTier;
    this.diagnostics.fboFormat = this.renderFormat.name;
    if (!this.renderFormat.isFloat) {
      this.diagnostics.errors.push(
        'HDR float render targets unavailable; falling back to RGBA8 render targets.'
      );
    }
  }

  /**
   * Verify that a texture internalFormat is complete as a framebuffer attachment.
   * @private
   */
  _probeRenderTargetFormat(fmt) {
    const gl = this.gl;
    const tex = gl.createTexture();
    const fb = gl.createFramebuffer();
    let ok = false;
    try {
      gl.bindTexture(gl.TEXTURE_2D, tex);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.texStorage2D(gl.TEXTURE_2D, 1, fmt.internalFormat, 4, 4);
      gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
      ok = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
    } catch {
      ok = false;
    } finally {
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.bindTexture(gl.TEXTURE_2D, null);
      if (fb) gl.deleteFramebuffer(fb);
      if (tex) gl.deleteTexture(tex);
    }
    return ok;
  }

  /**
   * Fetch all shader files, compile/link the 4 GPU programs, and allocate initial FBOs.
   * @param {{ cssWidth?: number, cssHeight?: number, dpr?: number }} [initialViewport]
   * @returns {Promise<void>}
   */
  async init(initialViewport = {}) {
    if (this.disposed) throw new Error('WebGLFilmRenderer has been disposed.');

    const base = this.shaderBaseUrl;
    const [
      commonSrc,
      libSrc,
      vertSrc,
      skySrc,
      cloudsSrc,
      terrainSrc,
      propsSrc,
      roadSrc,
      heroBikeSrc,
      heroPelicanSrc,
      vfxSrc,
      bloomSrc,
      postSrc,
    ] = await Promise.all([
      fetchShaderSource(`${base}/common.glsl`),
      fetchShaderSource(`${base}/lib.glsl`),
      fetchShaderSource(`${base}/fullscreen.vert.glsl`),
      fetchShaderSource(`${base}/sky.frag.glsl`),
      fetchShaderSource(`${base}/clouds.frag.glsl`),
      fetchShaderSource(`${base}/terrain.frag.glsl`),
      fetchShaderSource(`${base}/props.frag.glsl`),
      fetchShaderSource(`${base}/road.frag.glsl`),
      fetchShaderSource(`${base}/hero_bike.frag.glsl`),
      fetchShaderSource(`${base}/hero_pelican.frag.glsl`),
      fetchShaderSource(`${base}/vfx.frag.glsl`),
      fetchShaderSource(`${base}/bloom.frag.glsl`),
      fetchShaderSource(`${base}/post.frag.glsl`),
    ]);

    if (this.disposed) return;

    this.shaderSources = {
      commonSrc,
      libSrc,
      vertSrc,
      skySrc,
      cloudsSrc,
      terrainSrc,
      propsSrc,
      roadSrc,
      heroBikeSrc,
      heroPelicanSrc,
      vfxSrc,
      bloomSrc,
      postSrc,
    };

    await this._compileAllProgramsAsync(initialViewport.onProgress);
    if (this.disposed) return;

    this._ensureFBOs(
      initialViewport.cssWidth || this.canvas.clientWidth || window.innerWidth || 1280,
      initialViewport.cssHeight || this.canvas.clientHeight || window.innerHeight || 720,
      initialViewport.dpr || window.devicePixelRatio || 1
    );

    this.ready = true;
    this.diagnostics.ready = true;
  }

  /**
   * Recompile shader programs and reallocate FBOs after a WebGL context restore.
   * @private
   */
  async _reinitializeAfterContextRestore() {
    if (this.disposed) return;
    this.programs = {};
    this.worldFBO = null;
    this.auxFBO = null;
    this.heroFBO = null;
    this.skyFBO = null;
    this.skyAuxFBO = null;
    this.bloomMips = [];
    this.emptyVao = null;
    this.ready = false;
    this.diagnostics.ready = false;

    this._detectCapabilities();
    if (!this.shaderSources) {
      await this.init(this.dimensions);
      return;
    }
    await this._compileAllProgramsAsync();
    if (this.disposed) return;
    this._ensureFBOs(
      this.dimensions.cssWidth || 1280,
      this.dimensions.cssHeight || 720,
      this.dimensions.dpr || 1,
      true
    );
    this.ready = true;
    this.diagnostics.ready = true;
  }

  /**
   * Compile the shared vertex shader and all 10 modular fragment shader programs
   * non-blockingly using KHR_parallel_shader_compile when available.
   * @private
   */
  async _compileAllProgramsAsync(onProgress) {
    const gl = this.gl;
    const par = this.parallelCompileExt;
    this._destroyPrograms();

    if (!this.emptyVao) {
      this.emptyVao = gl.createVertexArray();
    }

    const {
      commonSrc,
      libSrc,
      vertSrc,
      skySrc,
      cloudsSrc,
      terrainSrc,
      propsSrc,
      roadSrc,
      heroBikeSrc,
      heroPelicanSrc,
      vfxSrc,
      bloomSrc,
      postSrc,
    } = this.shaderSources;

    const specs = [
      ['sky', 'sky.frag.glsl', skySrc],
      ['clouds', 'clouds.frag.glsl', cloudsSrc],
      ['terrain', 'terrain.frag.glsl', terrainSrc],
      ['props', 'props.frag.glsl', propsSrc],
      ['road', 'road.frag.glsl', roadSrc],
      ['hero_bike', 'hero_bike.frag.glsl', heroBikeSrc],
      ['hero_pelican', 'hero_pelican.frag.glsl', heroPelicanSrc],
      ['vfx', 'vfx.frag.glsl', vfxSrc],
      ['bloom', 'bloom.frag.glsl', bloomSrc],
      ['post', 'post.frag.glsl', postSrc],
    ];

    const vertCompiled = gl.createShader(gl.VERTEX_SHADER);
    gl.shaderSource(vertCompiled, vertSrc);
    gl.compileShader(vertCompiled);

    const pendingJobs = [];
    try {
      for (const [name, fileName, fragSrc] of specs) {
        const { source, ranges } = concatenateShaderSegments([
          { name: 'common.glsl', source: commonSrc },
          { name: 'lib.glsl', source: libSrc },
          { name: fileName, source: fragSrc },
        ]);
        const fragShader = gl.createShader(gl.FRAGMENT_SHADER);
        gl.shaderSource(fragShader, source);
        gl.compileShader(fragShader);
        const program = gl.createProgram();
        gl.attachShader(program, vertCompiled);
        gl.attachShader(program, fragShader);
        gl.linkProgram(program);
        pendingJobs.push({ name, fragShader, program, ranges, done: false });
        if (!par) {
          await new Promise((r) => setTimeout(r, 0));
        }
      }

      if (!gl.getShaderParameter(vertCompiled, gl.COMPILE_STATUS)) {
        const vLog = gl.getShaderInfoLog(vertCompiled) || 'Unknown vertex compile error';
        throw new Error(`Shader compile failed (fullscreen.vert): ${vLog}`);
      }

      let completed = 0;
      const total = pendingJobs.length;
      if (onProgress) onProgress(0, total);

      while (completed < total) {
        if (this.disposed || this.contextLost) return;
        let progressed = false;
        for (const job of pendingJobs) {
          if (job.done) continue;
          if (par && !gl.getProgramParameter(job.program, par.COMPLETION_STATUS_KHR)) {
            continue;
          }
          job.done = true;
          completed += 1;
          progressed = true;
          this._finalizeJob(job);
          if (onProgress) onProgress(completed, total);
        }
        if (completed < total) {
          await new Promise((r) => setTimeout(r, progressed ? 4 : 20));
        }
      }
    } finally {
      gl.deleteShader(vertCompiled);
      for (const job of pendingJobs) {
        if (job.fragShader) gl.deleteShader(job.fragShader);
      }
    }
  }

  /**
   * Validate link status and cache uniform locations for a finished program job.
   * @private
   */
  _finalizeJob({ name, fragShader, program, ranges }) {
    const gl = this.gl;
    const fragOk = Boolean(gl.getShaderParameter(fragShader, gl.COMPILE_STATUS));
    const fragLog = gl.getShaderInfoLog(fragShader) || '';
    const linkOk = Boolean(gl.getProgramParameter(program, gl.LINK_STATUS));
    const linkLog = gl.getProgramInfoLog(program) || '';

    if (!fragOk || !linkOk) {
      const mapped = mapCompilerLogLines(name, fragLog, ranges);
      const msg = mapped[0] || fragLog || linkLog || `[${name}] Program link failed`;
      console.error(`[WebGLFilmRenderer] ${msg}\n${mapped.join('\n')}`);
      this.diagnostics.programs[name] = {
        ok: false,
        compileLog: fragLog,
        mappedErrors: mapped.length ? mapped : [msg],
        linkLog,
      };
      this.diagnostics.errors.push(msg);
      gl.deleteProgram(program);
      throw new Error(msg);
    }

    this.diagnostics.programs[name] = {
      ok: true,
      compileLog: '',
      mappedErrors: [],
      linkLog,
      lineMap: ranges.map((r) => ({ file: r.name, startLine: r.startLine, endLine: r.endLine })),
    };

    const uniforms = {};
    for (const uName of SHARED_UNIFORM_NAMES) {
      uniforms[uName] =
        gl.getUniformLocation(program, uName) ?? gl.getUniformLocation(program, `${uName}[0]`);
    }
    for (const uName of EXTRA_UNIFORM_NAMES) {
      uniforms[uName] = gl.getUniformLocation(program, uName);
    }
    this.programs[name] = { program, uniforms };
  }

  /**
   * Create a single color render-target FBO.
   * @private
   */
  _createFBO(width, height) {
    const gl = this.gl;
    const fmt = this.renderFormat;
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    gl.texStorage2D(gl.TEXTURE_2D, 1, fmt.internalFormat, width, height);

    const fb = gl.createFramebuffer();
    gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);

    const status = gl.checkFramebufferStatus(gl.FRAMEBUFFER);
    gl.bindFramebuffer(gl.FRAMEBUFFER, null);
    gl.bindTexture(gl.TEXTURE_2D, null);

    if (status !== gl.FRAMEBUFFER_COMPLETE) {
      gl.deleteFramebuffer(fb);
      gl.deleteTexture(tex);
      throw new Error(`Framebuffer incomplete (${width}x${height}, status=0x${status.toString(16)})`);
    }

    return { fb, tex, width, height };
  }

  /**
   * Allocate or resize `worldFBO`, `heroFBO`, and the 3..5-mip bloom pyramid.
   * @private
   */
  _ensureFBOs(cssWidth, cssHeight, dpr, forceRebuild = false) {
    const gl = this.gl;
    const safeCssW = Math.max(320, Math.round(cssWidth || 1280));
    const safeCssH = Math.max(240, Math.round(cssHeight || 720));
    const safeDpr = Math.max(1.0, Math.min(2.0, Number(dpr) || 1.0));

    const qCfg = QUALITY_CONFIG[this.quality];
    const adapt = this.adaptiveScale;
    const qualityScale = qCfg.getScale(safeDpr) * adapt;
    const bloomMipCount = qCfg.bloomMips;

    let canvasHeight = Math.max(120, Math.round(safeCssH * (this.quality <= 1 ? 1.0 : safeDpr)));
    if (qCfg.maxDispH && canvasHeight > qCfg.maxDispH) canvasHeight = qCfg.maxDispH;
    let canvasWidth = Math.max(160, Math.round((canvasHeight * safeCssW) / safeCssH));
    if (qCfg.maxDispW && canvasWidth > qCfg.maxDispW) {
      canvasWidth = qCfg.maxDispW;
      canvasHeight = Math.max(120, Math.round((canvasWidth * safeCssH) / safeCssW));
    }

    let renderHeight = Math.max(120, Math.round(safeCssH * qCfg.getScale(safeDpr)));
    if (qCfg.maxH && renderHeight > qCfg.maxH) renderHeight = qCfg.maxH;
    let renderWidth = Math.max(160, Math.round((renderHeight * safeCssW) / safeCssH));
    if (qCfg.maxW && renderWidth > qCfg.maxW) {
      renderWidth = qCfg.maxW;
      renderHeight = Math.max(120, Math.round((renderWidth * safeCssH) / safeCssW));
    }
    if (adapt < 0.999) {
      renderWidth = Math.max(160, Math.round(renderWidth * adapt));
      renderHeight = Math.max(120, Math.round(renderHeight * adapt));
    }

    const unchanged =
      !forceRebuild &&
      this.worldFBO &&
      this.heroFBO &&
      this.skyFBO &&
      this.dimensions.canvasWidth === canvasWidth &&
      this.dimensions.canvasHeight === canvasHeight &&
      this.dimensions.renderWidth === renderWidth &&
      this.dimensions.renderHeight === renderHeight &&
      this.dimensions.bloomMipCount === bloomMipCount;

    if (unchanged) {
      this.dimensions.cssWidth = safeCssW;
      this.dimensions.cssHeight = safeCssH;
      this.dimensions.dpr = safeDpr;
      return;
    }

    if (this.canvas.width !== canvasWidth) this.canvas.width = canvasWidth;
    if (this.canvas.height !== canvasHeight) this.canvas.height = canvasHeight;

    this._destroyFBOs();

    const halfW = Math.min(480, Math.max(80, renderWidth >> 1));
    const halfH = Math.min(270, Math.max(60, renderHeight >> 1));
    this.skyFBO = this._createFBO(halfW, halfH);
    this.skyAuxFBO = this._createFBO(halfW, halfH);
    this.worldFBO = this._createFBO(renderWidth, renderHeight);
    this.auxFBO = this._createFBO(renderWidth, renderHeight);
    this.heroFBO = this._createFBO(renderWidth, renderHeight);

    gl.bindFramebuffer(gl.FRAMEBUFFER, this.heroFBO.fb);
    gl.disable(gl.SCISSOR_TEST);
    gl.clearColor(0, 0, 0, 0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    this._prevHeroScissor = null;
    this._skyDirty = true;

    let mipW = renderWidth;
    let mipH = renderHeight;
    this.bloomMips = [];
    for (let i = 0; i < bloomMipCount; i++) {
      mipW = Math.max(2, mipW >> 1);
      mipH = Math.max(2, mipH >> 1);
      this.bloomMips.push(this._createFBO(mipW, mipH));
    }

    gl.bindFramebuffer(gl.FRAMEBUFFER, null);

    this.dimensions = {
      cssWidth: safeCssW,
      cssHeight: safeCssH,
      dpr: safeDpr,
      canvasWidth,
      canvasHeight,
      renderWidth,
      renderHeight,
      qualityScale,
      bloomMipCount,
    };

    this.diagnostics.bloomMipCount = bloomMipCount;
    this.diagnostics.dimensions = { ...this.dimensions };
  }

  /**
   * Set render quality tier (1 = Low, 2 = Medium, 3 = High).
   * @param {1|2|3|string} quality
   * @returns {1|2|3}
   */
  setQuality(quality) {
    const next = normalizeQualityTier(quality);
    if (next !== this.quality) {
      this.quality = next;
      this.adaptiveScale = 1.0;
      this._skyDirty = true;
      this.diagnostics.quality = next;
      if (this.ready && !this.contextLost && !this.disposed) {
        this._ensureFBOs(
          this.dimensions.cssWidth || this.canvas.clientWidth || 1280,
          this.dimensions.cssHeight || this.canvas.clientHeight || 720,
          this.dimensions.dpr || window.devicePixelRatio || 1
        );
      }
    }
    return this.quality;
  }

  /**
   * Adjust dynamic internal resolution multiplier for Low/Medium smoothness.
   * @param {number} scale
   * @returns {number}
   */
  setAdaptiveScale(scale) {
    const clamped = Math.max(0.70, Math.min(1.0, Number(scale) || 1.0));
    if (Math.abs(clamped - this.adaptiveScale) >= 0.04) {
      this.adaptiveScale = clamped;
      this._skyDirty = true;
    }
    return this.adaptiveScale;
  }

  /**
   * Set diagnostic debug view mode (0 = Final, 1 = Normals, 2 = Depth, 3 = Lighting, 4 = SDF/Steps).
   * @param {0|1|2|3|4|string} debugMode
   * @returns {0|1|2|3|4}
   */
  setDebugMode(debugMode) {
    const next = normalizeDebugMode(debugMode);
    if (next !== this.debugMode) {
      this._skyDirty = true;
    }
    this.debugMode = next;
    this.diagnostics.debugMode = next;
    return this.debugMode;
  }

  /**
   * Upload all shared `common.glsl` uniforms to the currently bound shader program.
   * @private
   */
  _uploadSharedUniforms(u, resW, resH, env, paceState, stormState, heroPose, heroMetrics) {
    const gl = this.gl;

    if (u.uResolution) gl.uniform2f(u.uResolution, resW, resH);
    if (u.uTime) gl.uniform1f(u.uTime, heroPose?.timeSec ?? 0);
    if (u.uFrame) gl.uniform1i(u.uFrame, this.frameCount);
    if (u.uQuality) gl.uniform1i(u.uQuality, this.quality);
    if (u.uDebugMode) gl.uniform1i(u.uDebugMode, this.debugMode);
    if (u.uWorldX) gl.uniform1f(u.uWorldX, env._worldX ?? 0);
    if (u.uLoopPhase) gl.uniform1f(u.uLoopPhase, env.loopPhase ?? 0);
    if (u.uTerrainAmp) gl.uniform1f(u.uTerrainAmp, env.terrainAmplitude ?? 0);
    if (u.uTerrainFreq) gl.uniform1f(u.uTerrainFreq, env.terrainFrequency ?? 0.002);
    if (u.uCamShake) {
      gl.uniform2f(
        u.uCamShake,
        stormState?.cameraShakeX ?? 0,
        stormState?.cameraShakeY ?? 0
      );
    }

    if (u.uWeights) {
      const w = env.weights;
      for (let i = 0; i < 6; i++) {
        this._weightsBuf[i] = w && Number.isFinite(w[i]) ? w[i] : 0;
      }
      gl.uniform1fv(u.uWeights, this._weightsBuf);
    }

    if (u.uSkyTop) gl.uniform3fv(u.uSkyTop, env.skyTop);
    if (u.uSkyMid) gl.uniform3fv(u.uSkyMid, env.skyMid);
    if (u.uSkyHorizon) gl.uniform3fv(u.uSkyHorizon, env.skyHorizon);
    if (u.uSunColor) gl.uniform3fv(u.uSunColor, env.sunColor);
    if (u.uSunDir) gl.uniform3fv(u.uSunDir, env.sunDirection);
    if (u.uSunElevation) gl.uniform1f(u.uSunElevation, env.sunElevation ?? 0.2);
    if (u.uMoonAlpha) gl.uniform1f(u.uMoonAlpha, env.moonAlpha ?? 0);
    if (u.uStarAlpha) gl.uniform1f(u.uStarAlpha, env.starAlpha ?? 0);
    if (u.uAuroraAlpha) gl.uniform1f(u.uAuroraAlpha, env.auroraAlpha ?? 0);
    if (u.uCloudTint) gl.uniform3fv(u.uCloudTint, env.cloudTint);
    if (u.uCloudLit) gl.uniform3fv(u.uCloudLit, env.cloudLit);
    if (u.uCloudDensity) gl.uniform1f(u.uCloudDensity, env.cloudDensity ?? 0.5);
    if (u.uFarMountain) gl.uniform3fv(u.uFarMountain, env.farMountain);
    if (u.uMidMountain) gl.uniform3fv(u.uMidMountain, env.midMountain);
    if (u.uNearHill) gl.uniform3fv(u.uNearHill, env.nearHill);
    if (u.uRoadTop) gl.uniform3fv(u.uRoadTop, env.roadTop);
    if (u.uRoadEdge) gl.uniform3fv(u.uRoadEdge, env.roadEdge);
    if (u.uWaterAlpha) gl.uniform1f(u.uWaterAlpha, env.waterAlpha ?? 0);
    if (u.uWaterTint) gl.uniform3fv(u.uWaterTint, env.waterTint);
    if (u.uAccentLight) gl.uniform3fv(u.uAccentLight, env.accentLight);
    if (u.uFogAlpha) gl.uniform1f(u.uFogAlpha, env.fogAlpha ?? 0);

    const windVal =
      stormState && Number.isFinite(stormState.gust)
        ? 0.55 * (env.windStrength ?? 0) + 0.45 * stormState.gust
        : env.windStrength ?? 0;
    if (u.uWindStrength) gl.uniform1f(u.uWindStrength, windVal);
    if (u.uRainIntensity) gl.uniform1f(u.uRainIntensity, env.rainIntensity ?? 0);
    if (u.uSnowIntensity) gl.uniform1f(u.uSnowIntensity, env.snowIntensity ?? 0);
    if (u.uPetalIntensity) gl.uniform1f(u.uPetalIntensity, env.petalIntensity ?? 0);
    if (u.uLeafIntensity) gl.uniform1f(u.uLeafIntensity, env.leafIntensity ?? 0);
    if (u.uMoteIntensity) gl.uniform1f(u.uMoteIntensity, env.moteIntensity ?? 0);
    if (u.uAmbientWarmth) gl.uniform1f(u.uAmbientWarmth, env.ambientWarmth ?? 0.5);

    const flash = stormState?.intensity ?? heroPose?.lightningFlash ?? 0;
    if (u.uLightningFlash) gl.uniform1f(u.uLightningFlash, flash);
    if (u.uLightningX) gl.uniform1f(u.uLightningX, stormState?.lightningX ?? 0.68);
    if (u.uLightningSeed) gl.uniform1f(u.uLightningSeed, stormState?.lightningSeed ?? 0.42);

    // HeroPose uniforms
    if (u.uHeroOrigin) gl.uniform2f(u.uHeroOrigin, heroMetrics.originX, heroMetrics.originY);
    if (u.uHeroScale) gl.uniform1f(u.uHeroScale, heroMetrics.heroScale);
    if (u.uHeroPitch) gl.uniform1f(u.uHeroPitch, heroPose?.pitchAngle ?? 0);
    if (u.uHeroLean) gl.uniform1f(u.uHeroLean, heroPose?.lean ?? 0.14);
    if (u.uHeroBob) gl.uniform1f(u.uHeroBob, heroPose?.bob ?? 0);
    if (u.uHeroEffort) gl.uniform1f(u.uHeroEffort, heroPose?.effort ?? 0.25);
    if (u.uPaceNorm) {
      gl.uniform1f(u.uPaceNorm, paceState?.paceNormalized ?? heroPose?.paceNormalized ?? 0.4);
    }
    if (u.uIsCoasting) gl.uniform1f(u.uIsCoasting, heroPose?.isCoasting ? 1.0 : 0.0);
    if (u.uWheelAngle) gl.uniform1f(u.uWheelAngle, heroPose?.wheelAngle ?? 0);
    if (u.uCrankAngle) gl.uniform1f(u.uCrankAngle, heroPose?.crankAngle ?? 0);

    const pel = heroPose?.pelican;
    const bike = heroPose?.bicycle;
    if (pel) {
      if (u.uPelvisPos) gl.uniform2f(u.uPelvisPos, pel.hip[0], pel.hip[1]);
      if (u.uTorsoData) {
        gl.uniform3f(
          u.uTorsoData,
          pel.torso.center[0],
          pel.torso.center[1],
          pel.torso.tiltAngle
        );
      }
      if (u.uNeckBez01) {
        gl.uniform4f(
          u.uNeckBez01,
          pel.neck.base[0],
          pel.neck.base[1],
          pel.neck.ctrl1[0],
          pel.neck.ctrl1[1]
        );
      }
      if (u.uNeckBez23) {
        gl.uniform4f(
          u.uNeckBez23,
          pel.neck.ctrl2[0],
          pel.neck.ctrl2[1],
          pel.neck.end[0],
          pel.neck.end[1]
        );
      }
      if (u.uHeadData) {
        gl.uniform4f(
          u.uHeadData,
          pel.head.center[0],
          pel.head.center[1],
          pel.head.tiltAngle,
          pel.head.crestFlutter
        );
      }
      if (u.uBeakData) {
        gl.uniform4f(
          u.uBeakData,
          pel.beak.root[0],
          pel.beak.root[1],
          pel.beak.angle,
          pel.beak.jawOpen
        );
      }
      if (u.uPouchEye) {
        gl.uniform4f(
          u.uPouchEye,
          pel.beak.pouchDepth,
          pel.eye.blinkAmount,
          pel.eye.squint,
          pel.tail.wag
        );
      }
      if (u.uEyePos) {
        gl.uniform4f(
          u.uEyePos,
          pel.eye.pos[0],
          pel.eye.pos[1],
          pel.eye.pos[2],
          pel.eye.radius
        );
      }
      if (u.uNearLeg) {
        gl.uniform4f(
          u.uNearLeg,
          pel.nearLeg.knee[0],
          pel.nearLeg.knee[1],
          pel.nearLeg.foot[0],
          pel.nearLeg.foot[1]
        );
      }
      if (u.uFarLeg) {
        gl.uniform4f(
          u.uFarLeg,
          pel.farLeg.knee[0],
          pel.farLeg.knee[1],
          pel.farLeg.foot[0],
          pel.farLeg.foot[1]
        );
      }
      if (u.uNearWing) {
        gl.uniform4f(
          u.uNearWing,
          pel.nearWing.elbow[0],
          pel.nearWing.elbow[1],
          pel.nearWing.tip[0],
          pel.nearWing.tip[1]
        );
      }
      if (u.uFarWing) {
        gl.uniform4f(
          u.uFarWing,
          pel.farWing.elbow[0],
          pel.farWing.elbow[1],
          pel.farWing.tip[0],
          pel.farWing.tip[1]
        );
      }
      if (u.uScarfNodes) {
        gl.uniform3fv(u.uScarfNodes, pel.scarf?.packed || this._defaultScarfBuf);
      }
      if (u.uBreathData) {
        gl.uniform4f(
          u.uBreathData,
          pel.breathVapor.pos[0],
          pel.breathVapor.pos[1],
          pel.breathVapor.radius,
          pel.breathVapor.alpha
        );
      }
    }

    if (bike) {
      if (u.uHeadlampData) {
        gl.uniform4f(
          u.uHeadlampData,
          bike.headlamp.pos[0],
          bike.headlamp.pos[1],
          bike.headlamp.alpha,
          bike.headlamp.flicker
        );
      }
      if (u.uHeadlampDir) {
        gl.uniform4f(
          u.uHeadlampDir,
          bike.headlamp.dir[0],
          bike.headlamp.dir[1],
          bike.headlamp.beamRange,
          bike.headlamp.beamConeAngle
        );
      }
      if (u.uBellData) {
        gl.uniform4f(
          u.uBellData,
          bike.bell.pos[0],
          bike.bell.pos[1],
          bike.bell.pulse,
          bike.bell.radius
        );
      }
    }
  }

  /**
   * Render one complete 4-pass frame (`world` -> `hero` -> `bloom` -> `post`).
   *
   * @param {object} env Sampled timeline environment from `sampleTimeline`
   * @param {{ yOffset: number, slope: number }} terrain Terrain sample under hero
   * @param {object} paceState Pace solver state
   * @param {object} stormState Storm controller state
   * @param {object} heroPose PelicanRig `HeroPose`
   * @param {{ cssWidth: number, cssHeight: number, dpr?: number, worldX?: number }} viewportState
   */
  render(env, terrain, paceState, stormState, heroPose, viewportState = {}) {
    if (this.disposed || this.contextLost || !this.ready) return;

    const gl = this.gl;
    const cssWidth = viewportState.cssWidth || this.canvas.clientWidth || 1280;
    const cssHeight = viewportState.cssHeight || this.canvas.clientHeight || 720;
    const dpr = viewportState.dpr ?? (typeof window !== 'undefined' ? window.devicePixelRatio || 1 : 1);

    this._ensureFBOs(cssWidth, cssHeight, dpr);

    const { renderWidth, renderHeight, canvasWidth, canvasHeight } = this.dimensions;
    const heroMetrics = computeHeroViewMetrics(
      this.dimensions.cssWidth,
      this.dimensions.cssHeight,
      terrain?.yOffset ?? 0
    );

    // Temporarily attach worldX so shared uploader sees it cleanly without mutating caller state
    const envWithWorldX = {
      ...env,
      _worldX: viewportState.worldX ?? 0,
    };

    gl.bindVertexArray(this.emptyVao);
    gl.disable(gl.DEPTH_TEST);
    gl.disable(gl.STENCIL_TEST);
    gl.disable(gl.CULL_FACE);
    gl.disable(gl.BLEND);

    const runPass = (progName, targetFBO, tex0 = null, tex1 = null) => {
      const { program, uniforms } = this.programs[progName];
      const w = targetFBO.width;
      const h = targetFBO.height;
      gl.bindFramebuffer(gl.FRAMEBUFFER, targetFBO.fb);
      gl.viewport(0, 0, w, h);
      gl.useProgram(program);
      if (tex0) {
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, tex0);
        if (uniforms.uSceneTex) gl.uniform1i(uniforms.uSceneTex, 0);
        if (uniforms.uBikeTex) gl.uniform1i(uniforms.uBikeTex, 0);
      }
      if (tex1) {
        gl.activeTexture(gl.TEXTURE1);
        gl.bindTexture(gl.TEXTURE_2D, tex1);
        if (uniforms.uHeroTex) gl.uniform1i(uniforms.uHeroTex, 1);
      }
      this._uploadSharedUniforms(
        uniforms,
        w,
        h,
        envWithWorldX,
        paceState,
        stormState,
        heroPose,
        heroMetrics
      );
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    };

    // 1A-1B: Half-resolution Sky & Volumetric Clouds (cached on alternate calm Low frames)
    const loopPhaseNow = env.loopPhase ?? 0;
    const shakeMag = Math.abs(stormState?.cameraShakeX ?? 0) + Math.abs(stormState?.cameraShakeY ?? 0);
    const flashMag = stormState?.intensity ?? heroPose?.lightningFlash ?? 0;
    const phaseJump = Math.abs(loopPhaseNow - this._lastSkyLoopPhase);
    const mustUpdateSky =
      this._skyDirty ||
      this.debugMode !== 0 ||
      shakeMag > 0.0006 ||
      flashMag > 0.01 ||
      phaseJump > 0.006 ||
      this._skyFrameToggle === 0;

    if (mustUpdateSky) {
      runPass('sky', this.skyFBO);
      runPass('clouds', this.skyAuxFBO, this.skyFBO.tex);
      this._skyDirty = false;
      this._lastSkyLoopPhase = loopPhaseNow;
      this._skyFrameToggle = 1;
    } else {
      this._skyFrameToggle = 0;
    }

    // 1C-1E: Full-resolution Terrain (bilinear upsample sky/clouds), Props & Road => worldFBO
    runPass('terrain', this.worldFBO, this.skyAuxFBO.tex);
    runPass('props', this.auxFBO, this.worldFBO.tex);
    runPass('road', this.worldFBO, this.auxFBO.tex);

    // 2A-2B: Scissor-cropped 3D SDF Hero & union-scissored heroFBO clear
    const hs = heroMetrics.heroScale;
    const ox = heroMetrics.originX + (stormState?.cameraShakeX ?? 0);
    const oy = heroMetrics.originY + (stormState?.cameraShakeY ?? 0);
    const sx = Math.max(0, Math.floor(0.5 * ((ox - 0.92 * hs) * renderHeight + renderWidth)) - 2);
    const sy = Math.max(0, Math.floor(0.5 * ((oy - 0.14 * hs) * renderHeight + renderHeight)) - 2);
    const ex = Math.min(renderWidth, Math.ceil(0.5 * ((ox + 0.90 * hs) * renderHeight + renderWidth)) + 2);
    const ey = Math.min(renderHeight, Math.ceil(0.5 * ((oy + 1.50 * hs) * renderHeight + renderHeight)) + 2);
    const sw = Math.max(1, ex - sx);
    const sh = Math.max(1, ey - sy);

    gl.enable(gl.SCISSOR_TEST);
    if (this._prevHeroScissor) {
      const p = this._prevHeroScissor;
      const ux = Math.max(0, Math.min(p.x, sx));
      const uy = Math.max(0, Math.min(p.y, sy));
      const uex = Math.min(renderWidth, Math.max(p.ex, ex));
      const uey = Math.min(renderHeight, Math.max(p.ey, ey));
      gl.scissor(ux, uy, Math.max(1, uex - ux), Math.max(1, uey - uy));
    } else {
      gl.scissor(sx, sy, sw, sh);
    }
    gl.clearColor(0, 0, 0, 0);
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.heroFBO.fb);
    gl.clear(gl.COLOR_BUFFER_BIT);

    gl.scissor(sx, sy, sw, sh);
    runPass('hero_bike', this.auxFBO);
    runPass('hero_pelican', this.heroFBO, this.auxFBO.tex);
    gl.disable(gl.SCISSOR_TEST);
    this._prevHeroScissor = { x: sx, y: sy, ex, ey };

    // 2C: Composite, silky reflection, headlamp, grass & weather VFX => auxFBO
    runPass('vfx', this.auxFBO, this.worldFBO.tex, this.heroFBO.tex);

    // 3. Pass 3: Multi-stage linear HDR bloom pyramid (auxFBO -> bloomMips)
    if (this.debugMode === 0 && this.bloomMips.length > 0) {
      const { program, uniforms } = this.programs.bloom;
      const mips = this.bloomMips;

      gl.useProgram(program);
      gl.activeTexture(gl.TEXTURE0);
      if (uniforms.uInputTex) gl.uniform1i(uniforms.uInputTex, 0);
      if (uniforms.uFrame) gl.uniform1i(uniforms.uFrame, this.frameCount);

      const dreamLift = (env.moteIntensity ?? 0) * 0.12 + (env.auroraAlpha ?? 0) * 0.08;
      const threshold = Math.max(0.68, 0.92 - dreamLift);
      if (uniforms.uBloomThreshold) gl.uniform1f(uniforms.uBloomThreshold, threshold);
      if (uniforms.uBloomKnee) gl.uniform1f(uniforms.uBloomKnee, 0.45);
      if (uniforms.uBloomRadius) gl.uniform1f(uniforms.uBloomRadius, 1.08);
      if (uniforms.uBloomScatter) {
        gl.uniform1f(uniforms.uBloomScatter, this.renderFormat.isFloat ? 0.85 : 0.65);
      }

      // Stage 0: Bright-pass Karis average + soft-knee threshold (auxFBO -> mips[0])
      gl.disable(gl.BLEND);
      gl.bindTexture(gl.TEXTURE_2D, this.auxFBO.tex);
      gl.bindFramebuffer(gl.FRAMEBUFFER, mips[0].fb);
      gl.viewport(0, 0, mips[0].width, mips[0].height);
      if (uniforms.uBloomStage) gl.uniform1i(uniforms.uBloomStage, 0);
      if (uniforms.uTexelSize) gl.uniform2f(uniforms.uTexelSize, 1.0 / renderWidth, 1.0 / renderHeight);
      if (uniforms.uDstTexelSize) {
        gl.uniform2f(uniforms.uDstTexelSize, 1.0 / mips[0].width, 1.0 / mips[0].height);
      }
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      // Stage 1: 13-tap CoD downsample cascade (mips[i-1] -> mips[i])
      if (uniforms.uBloomStage) gl.uniform1i(uniforms.uBloomStage, 1);
      for (let i = 1; i < mips.length; i++) {
        const src = mips[i - 1];
        const dst = mips[i];
        gl.bindTexture(gl.TEXTURE_2D, src.tex);
        gl.bindFramebuffer(gl.FRAMEBUFFER, dst.fb);
        gl.viewport(0, 0, dst.width, dst.height);
        if (uniforms.uTexelSize) gl.uniform2f(uniforms.uTexelSize, 1.0 / src.width, 1.0 / src.height);
        if (uniforms.uDstTexelSize) gl.uniform2f(uniforms.uDstTexelSize, 1.0 / dst.width, 1.0 / dst.height);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }

      // Stage 2: 9-tap tent upsample with additive blend (mips[i] -> mips[i-1])
      gl.enable(gl.BLEND);
      gl.blendEquation(gl.FUNC_ADD);
      gl.blendFunc(gl.ONE, gl.ONE);
      if (uniforms.uBloomStage) gl.uniform1i(uniforms.uBloomStage, 2);
      for (let i = mips.length - 1; i >= 1; i--) {
        const src = mips[i];
        const dst = mips[i - 1];
        gl.bindTexture(gl.TEXTURE_2D, src.tex);
        gl.bindFramebuffer(gl.FRAMEBUFFER, dst.fb);
        gl.viewport(0, 0, dst.width, dst.height);
        if (uniforms.uTexelSize) gl.uniform2f(uniforms.uTexelSize, 1.0 / src.width, 1.0 / src.height);
        if (uniforms.uDstTexelSize) gl.uniform2f(uniforms.uDstTexelSize, 1.0 / dst.width, 1.0 / dst.height);
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      }
      gl.disable(gl.BLEND);
    }

    // 4. Pass 4: Final AgX tonemap + sRGB + TPDF dither -> Canvas
    {
      const { program, uniforms } = this.programs.post;
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.viewport(0, 0, canvasWidth, canvasHeight);
      gl.useProgram(program);

      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, this.auxFBO.tex);
      if (uniforms.uSceneTex) gl.uniform1i(uniforms.uSceneTex, 0);

      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, this.bloomMips[0]?.tex || this.auxFBO.tex);
      if (uniforms.uBloomTex) gl.uniform1i(uniforms.uBloomTex, 1);

      this._uploadSharedUniforms(
        uniforms,
        canvasWidth,
        canvasHeight,
        envWithWorldX,
        paceState,
        stormState,
        heroPose,
        heroMetrics
      );

      const flash = stormState?.intensity ?? 0;
      const bloomIntensity =
        0.09 +
        (env.moteIntensity ?? 0) * 0.035 +
        (env.auroraAlpha ?? 0) * 0.025 +
        flash * 0.045;
      const exposure = 1.03 + flash * 0.06;

      if (uniforms.uBloomIntensity) gl.uniform1f(uniforms.uBloomIntensity, bloomIntensity);
      if (uniforms.uExposure) gl.uniform1f(uniforms.uExposure, exposure);

      gl.drawArrays(gl.TRIANGLES, 0, 3);
    }

    gl.bindVertexArray(null);
    this.frameCount += 1;
    this.diagnostics.frameCount = this.frameCount;
  }

  /**
   * Return read-only renderer diagnostics & WebGL capability summary.
   * @returns {object}
   */
  getDiagnostics() {
    return {
      ...this.diagnostics,
      ready: this.ready,
      contextLost: this.contextLost,
      quality: this.quality,
      debugMode: this.debugMode,
      frameCount: this.frameCount,
      renderTier: this.renderTier,
      dimensions: { ...this.dimensions },
      extensions: { ...this.extensions },
      webglInfo: { ...this.diagnostics.webglInfo },
      programs: { ...this.diagnostics.programs },
      errors: [...this.diagnostics.errors],
    };
  }

  /**
   * @private
   */
  _destroyFBOs() {
    const gl = this.gl;
    const destroyTarget = (t) => {
      if (!t) return;
      if (t.fb) gl.deleteFramebuffer(t.fb);
      if (t.tex) gl.deleteTexture(t.tex);
    };
    destroyTarget(this.skyFBO);
    destroyTarget(this.skyAuxFBO);
    destroyTarget(this.worldFBO);
    destroyTarget(this.auxFBO);
    destroyTarget(this.heroFBO);
    for (const mip of this.bloomMips) destroyTarget(mip);
    this.skyFBO = null;
    this.skyAuxFBO = null;
    this.worldFBO = null;
    this.auxFBO = null;
    this.heroFBO = null;
    this.bloomMips = [];
  }

  /**
   * @private
   */
  _destroyPrograms() {
    const gl = this.gl;
    for (const entry of Object.values(this.programs)) {
      if (entry?.program) gl.deleteProgram(entry.program);
    }
    this.programs = {};
  }

  /**
   * Release all WebGL2 resources and detach event listeners.
   */
  dispose() {
    if (this.disposed) return;
    this.disposed = true;
    this.ready = false;
    this.diagnostics.ready = false;

    this.canvas.removeEventListener('webglcontextlost', this._onContextLost);
    this.canvas.removeEventListener('webglcontextrestored', this._onContextRestored);

    const gl = this.gl;
    if (gl && (!gl.isContextLost || !gl.isContextLost())) {
      this._destroyFBOs();
      this._destroyPrograms();
      if (this.emptyVao) {
        gl.deleteVertexArray(this.emptyVao);
        this.emptyVao = null;
      }
    }
  }
}

# Pelican & Spokes

A procedural **WebGL2 / GLSL ES 3.00** and **Web Audio** animated short film following a pelican cycling through a continuous six-chapter seasonal loop. The original single-file 2D Canvas short film is preserved intact at `pelican-bicycle-film.html` as the baseline reference.

## Six Chapters

1. `0` (`dawn-flats`) — **Dawn Salt Flats** (*Spring · Dawn · Morning Mist*)
2. `1` (`summer-meadows`) — **Sunlit Terraces** (*Summer · High Noon · Clear Breeze*)
3. `2` (`autumn-gale`) — **Amber Wind Ridge** (*Autumn · Sunset · Gusting Gale*)
4. `3` (`monsoon-causeway`) — **Monsoon Sea-Wall** (*Monsoon · Storm Dusk · Heavy Squall*)
5. `4` (`winter-bridge`) — **Starlit Snowbridge** (*Winter · Midnight · Quiet Snowfall*)
6. `5` (`cloudsea-dream`) — **Cloudsea Levitation** (*Dreamtime · Pre-Dawn · Luminous Drift*)

## Rendering & Audio Architecture

- **Pass 1A–1E — Modular World & Atmosphere** (`sky.frag.glsl`, `clouds.frag.glsl`, `terrain.frag.glsl`, `props.frag.glsl`, `road.frag.glsl`): Linear HDR (`RGBA16F` with `RGBA8` fallback) sky dome, twilight extinction, sun/crescent moon/starfield, volumetric aurora curtains, volumetric cloud slab & inversion cloudsea, three parallax mountain/hill layers, chapter landmarks, midground props, roadway, Fresnel water plane, and rain capillary ripples.
- **Pass 2A–2C — Modular 3D SDF Hero & Foreground VFX** (`hero_bike.frag.glsl`, `hero_pelican.frag.glsl`, `vfx.frag.glsl`): Bounding-box-culled 3D SDF vintage bicycle & articulated pelican driven by `PelicanRig` (`PelicanRig` 2-bone leg IK, spring-damped gular pouch, 11-node billowing scarf, blinking eye, wings, glowing headlamp cone, brass bell pulse), hardware-filtered rippled planar hero water reflection, breath vapor, wind-swayed foreground grass, and depth-layered weather particles.
- **Pass 3 — HDR Bloom** (`src/shaders/bloom.frag.glsl`): Karis-averaged bright-pass prefilter, 13-tap downsample pyramid (3/4/5 mips by quality tier), and 9-tap tent upsample.
- **Pass 4 — Post & Tonemapping** (`src/shaders/post.frag.glsl`): HDR bloom composite, vignette, film grain, AgX / AgX-Punchy tonemapping, single `linearToSrgb` conversion, TPDF dithering, and debug view outputs.
- **Procedural Web Audio** (`src/audio/soundscape.js`): Synthesized wind, rain, and tire noise beds, dual-oscillator ambient pad, modal generative melody with feedback delay, freewheel clicks, dual-strike brass bell, and thunder rumbles.

## Project Structure

```text
.
├── index.html                      # Standalone HTML5 entry shell (#pelican-root)
├── pelican-bicycle-film.html       # Preserved original single-file 2D Canvas baseline
├── README.md
├── styles/
│   └── cinema.css                  # Glassmorphic cinema HUD, mobile layout, cinema mode
├── scripts/
│   ├── serve.py                    # Local Python 3 static HTTP server (no-store + MIME map)
│   └── build_shaders.py            # GLSL ES 3.00 library bundler & validator
└── src/
    ├── main.js                     # Boot query params, loop orchestration, HUD & debug hooks
    ├── audio/
    │   └── soundscape.js           # SoundscapeEngine (Web Audio API synthesis)
    ├── core/
    │   ├── chapters.js             # CHAPTERS definitions, sRGB/linear palettes, sampleTimeline
    │   ├── pelicanRig.js           # solveLegIK & PelicanRig (HeroPose + 11-node scarf)
    │   └── physics.js              # PCG hashes, sampleTerrain, computePaceState, StormController
    ├── render/
    │   └── webglRenderer.js        # WebGLFilmRenderer (multi-pass FBO pipeline & uniforms)
    ├── shaders/
    │   ├── common.glsl             # Shared GLSL ES 3.00 uniform contract & #define ZERO
    │   ├── lib.glsl                # Bundled MIT math, noise, SDF, PBR, water & color helpers
    │   ├── fullscreen.vert.glsl    # Fullscreen triangle vertex shader (gl_VertexID)
    │   ├── sky.frag.glsl           # Pass 1A: sky dome, stars, moon, sun, god-rays, aurora
    │   ├── clouds.frag.glsl        # Pass 1B: volumetric clouds & storm lightning bolt
    │   ├── terrain.frag.glsl       # Pass 1C: mountain ridges, landmarks, cloudsea, water
    │   ├── props.frag.glsl         # Pass 1D: midground shrubs, birches, lamps, pines
    │   ├── road.frag.glsl          # Pass 1E: road aggregate, puddles, salt pans, viaduct
    │   ├── hero_bike.frag.glsl     # Pass 2A: 3D SDF vintage bicycle
    │   ├── hero_pelican.frag.glsl  # Pass 2B: 3D SDF pelican & scarf depth-merged over bike
    │   ├── vfx.frag.glsl           # Pass 2C: water reflection, headlamp, grass & weather VFX
    │   ├── bloom.frag.glsl         # Pass 3: HDR downsample/upsample bloom pyramid
    │   └── post.frag.glsl          # Pass 4: bloom composite, AgX tonemapping, TPDF dither
    └── ui/
        └── hud.js                  # createCinemaUI overlay, HUD controls & keyboard bindings
```

## Running Locally

Start the static development server from the workspace root (ES modules require HTTP rather than `file://`):

```bash
python scripts/serve.py
```

Then open `http://127.0.0.1:4173/`.

Optional server flags:
- `--port <port>` (default: `4173`)
- `--dir <path>` (default: workspace root)
- `--host <host>` (default: `127.0.0.1`)

## Checking & Bundling Shaders

Validate all shader files (`common.glsl`, `lib.glsl`, `sdf_march.glsl`, `.vert.glsl`, `.frag.glsl`) with GLSL ES 3.00, NaN-hazard, and `glsl_tools.py` checks:

```bash
python scripts/build_shaders.py --check
```

To regenerate `src/shaders/lib.glsl` and `src/shaders/sdf_march.glsl` from the local `shader-art-coding` skill library and re-check them:

```bash
python scripts/build_shaders.py
```

## Interactive Controls & Keyboard Shortcuts

- **Intro Overlay**: `Begin with Sound` (unlocks Web Audio) or `Watch Silently`
- **Timeline**: Drag the `#loop-scrubber` slider or click any stop in `#chapter-stops`
- **Pace**: `Auto Pace`, `Slow`, `Fast`
- **Quality Tiers (`QUALITY` / `uQuality`)**:
  - `1` — `Low` (0.65× resolution scale, 3 bloom mips; default)
  - `2` — `Medium` (0.90× resolution scale, 4 bloom mips)
  - `3` — `High` (up to `min(devicePixelRatio, 2.0)` scale, 5 bloom mips)
- **Debug Views (`DEBUG_MODE` / `uDebugMode`)**:
  - `0` — `Final`
  - `1` — `Normals`
  - `2` — `Depth`
  - `3` — `Lighting`
  - `4` — `SDF/Steps`

### Keyboard Shortcuts

| Key | Action |
| --- | --- |
| `Space` | Play / Pause |
| `M` | Toggle Sound On / Off |
| `B` | Ring brass bicycle bell |
| `1`–`6` | Jump to chapter `0`–`5` |
| `H` | Toggle unobstructed Cinema HUD mode (`Escape` restores HUD when hidden) |
| `V` or `D` | Cycle Debug View (`0`–`4`, hold `Shift` to cycle backwards) |

## URL Query Parameters

Boot options can be supplied via query string (example: `http://127.0.0.1:4173/?autostart=1&chapter=4&pace=fast&quality=3&debug=0`):

- `autostart=1`: Skips the intro overlay and starts playback immediately.
- `chapter=0..5` (or chapter slug such as `dawn-flats`, `winter-bridge`): Starts at the specified chapter.
- `pace=auto|slow|fast`: Sets initial riding pace mode.
- `quality=1|2|3` (or `low|medium|high`): Sets initial render quality tier.
- `debug=0..4` (or `final|normals|depth|lighting|steps`): Sets initial debug view mode.

## Credits

Procedural GLSL ES 3.00 library helpers (`src/shaders/lib.glsl`, `src/shaders/sdf_march.glsl`) and visual shader techniques (atmospheric scattering, volumetric clouds/aurora, Fresnel water and rain rings, `wind.glsl` harmonic gusts, PBR/clearcoat/feather shading, AgX tonemapping, and TPDF dithering) are adapted from [`shader-art-coding`](https://github.com/gokayfem/shader-skills) and [`glsl-studies`](https://github.com/gokayfem/glsl-studies) (MIT License).

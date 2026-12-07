#!/usr/bin/env python3
"""Shader library bundler and GLSL ES 3.00 validator for Pelican & Spokes.

Usage:
  python scripts/build_shaders.py
      Regenerate src/shaders/lib.glsl and src/shaders/sdf_march.glsl from
      shader-art-coding/glsl/ via glsl_tools.py and verify them.

  python scripts/build_shaders.py --check [SHADER...]
      Wrap WebGL2 .glsl files into Shadertoy form and run glsl_tools.py check
      plus WebGL2 / NaN-hazard / link-contract validation. With no SHADER args,
      validates all shaders currently present under src/shaders/.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT_DIR = Path(__file__).resolve().parents[1]
SHADER_DIR = ROOT_DIR / "src" / "shaders"

DEFAULT_GLSL_TOOLS = (
    Path.home()
    / ".gemini"
    / "config"
    / "skills"
    / "shader-art-coding"
    / "scripts"
    / "glsl_tools.py"
)

# Verified MIT helpers bundled into src/shaders/lib.glsl (NO map(vec3) dependencies)
LIB_SYMBOLS: list[str] = [
    # Math / Constants / Shaping
    "PI",
    "TAU",
    "saturate",
    "dot2",
    "rot2",
    "remap",
    "linearstep",
    "cubicPulse",
    "expImpulse",
    "gain",
    "parabola",
    "almostIdentity",
    # Integer / PCG Hashes & Dithering
    "pcgHash",
    "pcg3d",
    "pcg4d",
    "hash11",
    "hash12",
    "hash13",
    "hash22",
    "hash32",
    "hash33",
    "hash44",
    "interleavedGradientNoise",
    "r2Dither",
    # Noise & Procedural Patterns
    "valueNoiseD",
    "valueNoise",
    "gradientNoiseD",
    "gradientNoise",
    "simplexNoiseD",
    "simplexNoise",
    "fbm",
    "fbmLod",
    "erodedFbm",
    "ridgedFbm",
    "turbulence",
    "billowFbm",
    "warpedFbm",
    "curlNoise",
    "voronoi",
    "voronoiBorder",
    "smoothVoronoi",
    "hybridTerrainHeight",
    "triangleTileWeights",
    "filteredStripes",
    "filteredChecker",
    "filteredGrid",
    "hexGrid",
    "hexEdgeDistance",
    "truchetArcs",
    # 3D SDF Primitives
    "sdSphere",
    "sdBox",
    "sdRoundBox",
    "sdBoxFrame",
    "sdTorus",
    "sdCappedTorus",
    "sdLink",
    "sdCapsule",
    "sdVerticalCapsule",
    "sdCylinder",
    "sdCappedCone",
    "sdCone",
    "sdRoundCone",
    "sdEllipsoid",
    "sdCutHollowSphere",
    "sdCutSphere",
    "sdDeathStar",
    "sdHexPrism",
    "sdOctahedron",
    "sdQuadraticBezier",
    "sdPlane",
    # 2D SDF Primitives
    "sdCircle",
    "sdRoundedBox",
    "sdSegment",
    "sdUnevenCapsule",
    "sdTriangle",
    "sdEquilateralTriangle",
    "sdRegularPolygon",
    "sdStar",
    "sdVesica",
    "sdMoon",
    "sdHeart",
    "sdRhombus",
    "sdEllipse",
    "sdArc",
    "sdPie",
    "sdHorseshoe",
    "sdParabolaSegment",
    "sdEgg",
    # SDF Operators & Domain Transforms
    "opUnion",
    "opSubtract",
    "opIntersect",
    "smin",
    "smax",
    "sminCubic",
    "sminBlend",
    "smoothSubtract",
    "opChamferUnion",
    "opStairsUnion",
    "opEngrave",
    "opRound",
    "opOnion",
    "opExtrude",
    "opRevolve",
    "opElongate",
    "domRepeat",
    "domRepeatId",
    "domRepeatLimited",
    "domRepeatMirror",
    "domPolar",
    "domPolarId",
    "domPolarPair",
    "domPolarSector",
    "domFold",
    "domTwist",
    "domBend",
    # Analytic Ray Intersectors & Camera
    "iPlane",
    "iSphere",
    "iBox",
    "iEllipsoid",
    "cameraMatrix",
    "fovToFocal",
    "cameraRay",
    "projectedErrorPx",
    # Shading & PBR
    "fresnelSchlick",
    "distributionGGX",
    "visibilitySmithGGX",
    "specularGGX",
    "shadePBR",
    "envBRDFApprox",
    "wrapDiffuse",
    "hemisphereLight",
    "translucency",
    "rimLight",
    # Water Optics
    "waterDispersion",
    "waterWaveD",
    "fresnelDielectric",
    "beerTransmittance",
    "currentBend",
    "causticLace",
    # Sky, Atmosphere & Volumes
    "simpleSky",
    "atmosphereDensity",
    "atmosphereExtinction",
    "atmosphereSky",
    "sunDisk",
    "lunarDiskLight",
    "phaseIsotropic",
    "phaseRayleigh",
    "phaseHG",
    "phaseDualHG",
    "phaseCornetteShanks",
    "beerPowder",
    "volumeStep",
    "distanceFog",
    "heightFog",
    # Color & Tonemapping
    "srgbToLinear",
    "linearToSrgb",
    "luminance",
    "saturation",
    "linearSrgbToOklab",
    "oklabToLinearSrgb",
    "mixOklab",
    "oklchToLinearSrgb",
    "cosinePalette",
    "blackbody",
    "tonemapAgX",
    "tonemapAgXPunchy",
    "tonemapNeutral",
    "tonemapACES",
    "tonemapReinhard",
    # Post & AA
    "vignette",
    "filmGrain",
    "ditherTPDF",
    "aaOffset",
    "fillAA",
    "strokeAA",
    # Debug Visualization
    "debugDistance",
    "debugNormal",
    "debugIdColor",
    "debugHeat",
]

# Separated into src/shaders/sdf_march.glsl so non-SDF passes (world/bloom/post)
# never fail GLSL linking due to an unimplemented vec2 map(vec3 p) prototype.
SDF_MARCH_SYMBOLS: list[str] = [
    "RAYMARCH_MAX_STEPS",
    "raymarch",
    "calcNormal",
    "softShadow",
    "calcAO",
    "sdfThickness",
]

REQUIRED_COMMON_UNIFORMS: list[str] = [
    "uResolution",
    "uTime",
    "uFrame",
    "uQuality",
    "uDebugMode",
    "uWorldX",
    "uLoopPhase",
    "uTerrainAmp",
    "uTerrainFreq",
    "uCamShake",
    "uWeights",
    "uSkyTop",
    "uSkyMid",
    "uSkyHorizon",
    "uSunColor",
    "uSunDir",
    "uSunElevation",
    "uMoonAlpha",
    "uStarAlpha",
    "uAuroraAlpha",
    "uCloudTint",
    "uCloudLit",
    "uCloudDensity",
    "uFarMountain",
    "uMidMountain",
    "uNearHill",
    "uRoadTop",
    "uRoadEdge",
    "uWaterAlpha",
    "uWaterTint",
    "uAccentLight",
    "uFogAlpha",
    "uWindStrength",
    "uRainIntensity",
    "uSnowIntensity",
    "uPetalIntensity",
    "uLeafIntensity",
    "uMoteIntensity",
    "uAmbientWarmth",
    "uLightningFlash",
    "uLightningX",
    "uLightningSeed",
    "uHeroOrigin",
    "uHeroScale",
    "uHeroPitch",
    "uHeroLean",
    "uHeroBob",
    "uHeroEffort",
    "uPaceNorm",
    "uIsCoasting",
    "uWheelAngle",
    "uCrankAngle",
    "uPelvisPos",
    "uTorsoData",
    "uNeckBez01",
    "uNeckBez23",
    "uHeadData",
    "uBeakData",
    "uPouchEye",
    "uEyePos",
    "uNearLeg",
    "uFarLeg",
    "uNearWing",
    "uFarWing",
    "uScarfNodes",
    "uHeadlampData",
    "uHeadlampDir",
    "uBellData",
    "uBreathData",
]


def resolve_glsl_tools(explicit: str | None = None) -> Path:
    """Locate shader-art-coding's glsl_tools.py script."""
    candidates = []
    if explicit:
        candidates.append(Path(explicit))
    env_path = os.environ.get("GLSL_TOOLS_PATH")
    if env_path:
        candidates.append(Path(env_path))
    candidates.append(DEFAULT_GLSL_TOOLS)
    for cand in candidates:
        if cand.is_file():
            return cand
    raise SystemExit(
        "Could not locate glsl_tools.py. Pass --glsl-tools <path> or set GLSL_TOOLS_PATH."
    )


def strip_comments(code: str) -> str:
    """Remove /* ... */ and // ... comments while preserving line count."""
    def _block_repl(match: re.Match[str]) -> str:
        return "\n" * match.group(0).count("\n")

    code = re.sub(r"/\*.*?\*/", _block_repl, code, flags=re.S)
    return re.sub(r"//[^\n]*", "", code)


def run_glsl_tools_bundle(glsl_tools_path: Path, symbols: list[str], no_docs: bool = False) -> str:
    """Invoke glsl_tools.py bundle on a synthetic manifest referencing `symbols`."""
    with tempfile.TemporaryDirectory() as tmp:
        manifest_path = Path(tmp) / "manifest.glsl"
        out_path = Path(tmp) / "bundled.glsl"
        refs = ";\n".join(f"    /* ref */ {sym}" for sym in symbols)
        manifest_src = (
            "// Synthetic bundle manifest\n"
            "void mainImage(out vec4 fragColor, in vec2 fragCoord) {\n"
            f"{refs};\n"
            "    fragColor = vec4(0.0);\n"
            "}\n"
        )
        manifest_path.write_text(manifest_src, encoding="utf-8")

        cmd = [sys.executable, str(glsl_tools_path), "bundle", str(manifest_path), "-o", str(out_path)]
        if no_docs:
            cmd.append("--no-docs")
        res = subprocess.run(cmd, capture_output=True, text=True)
        if res.returncode != 0:
            raise RuntimeError(
                f"glsl_tools.py bundle failed:\n{res.stdout}\n{res.stderr}".strip()
            )
        bundled = out_path.read_text(encoding="utf-8")

    marker = "\n// ---- shader ----\n"
    if marker not in bundled:
        raise RuntimeError("Unexpected output from glsl_tools.py bundle (missing shader marker)")
    lib_section = bundled.split(marker, 1)[0].strip() + "\n"
    return lib_section


def build_libraries(glsl_tools_path: Path, no_docs: bool = False) -> tuple[Path, Path]:
    """Generate src/shaders/lib.glsl and src/shaders/sdf_march.glsl via glsl_tools.py."""
    SHADER_DIR.mkdir(parents=True, exist_ok=True)

    # 1. Core library bundle (no map(vec3) prototype or raymarch loops)
    lib_body = run_glsl_tools_bundle(glsl_tools_path, LIB_SYMBOLS, no_docs=no_docs)
    if re.search(r"^\s*#version\b", lib_body, re.M):
        raise RuntimeError("Generated lib.glsl unexpectedly contains #version")
    if re.search(r"\bvec2\s+map\s*\(", strip_comments(lib_body)):
        raise RuntimeError("Generated lib.glsl unexpectedly pulled in map(vec3)")

    lib_header = (
        "// ============================================================================\n"
        "// Pelican & Spokes — Bundled GLSL ES 3.00 Helper Library (lib.glsl)\n"
        "// Generated by scripts/build_shaders.py via shader-art-coding/scripts/glsl_tools.py\n"
        "// NOTE: Excluded map(vec3)-dependent raymarch helpers live in sdf_march.glsl.\n"
        "// ============================================================================\n\n"
    )
    lib_path = SHADER_DIR / "lib.glsl"
    lib_path.write_text(lib_header + lib_body, encoding="utf-8")

    # 2. Separated map(vec3)-dependent SDF raymarch/normal/shadow/AO/thickness bundle
    march_body = run_glsl_tools_bundle(glsl_tools_path, SDF_MARCH_SYMBOLS, no_docs=no_docs)
    # Guard ZERO so it never causes macro-redefinition errors after common.glsl
    march_body = re.sub(
        r"^#\s*define\s+ZERO\s+[^\n]*$",
        "#ifndef ZERO\n#define ZERO (min(uFrame, 0))\n#endif",
        march_body,
        flags=re.M,
    )
    march_header = (
        "// ============================================================================\n"
        "// Pelican & Spokes — SDF Raymarch Helpers (sdf_march.glsl)\n"
        "// Concatenated ONLY for SDF passes that define `vec2 map(vec3 p)` (hero.frag.glsl).\n"
        "// Generated by scripts/build_shaders.py via shader-art-coding/scripts/glsl_tools.py\n"
        "// ============================================================================\n\n"
    )
    march_path = SHADER_DIR / "sdf_march.glsl"
    march_path.write_text(march_header + march_body, encoding="utf-8")

    return lib_path, march_path


def check_balanced_delimiters(code: str, where: str) -> list[str]:
    """Verify matching (), [], {} across comment-stripped GLSL code."""
    errors: list[str] = []
    pairs = {"(": ")", "[": "]", "{": "}"}
    closing = {")": "(", "]": "[", "}": "{"}
    stack: list[tuple[str, int]] = []
    line = 1
    for ch in code:
        if ch == "\n":
            line += 1
        elif ch in pairs:
            stack.append((ch, line))
        elif ch in closing:
            if not stack or stack[-1][0] != closing[ch]:
                errors.append(f"ERROR {where}:{line}: unmatched closing '{ch}'")
            else:
                stack.pop()
    for opener, open_line in stack:
        errors.append(f"ERROR {where}:{open_line}: unclosed '{opener}'")
    return errors


def check_nan_and_es3_hazards(src: str, where: str, allow_version_line1: bool = False) -> tuple[list[str], list[str]]:
    """Run static GLSL ES 3.00 and NaN hazard checks on a shader file."""
    errors: list[str] = []
    warnings: list[str] = []
    code = strip_comments(src)

    # Check #version placement
    version_matches = list(re.finditer(r"^\s*#\s*version\b[^\n]*", code, re.M))
    if allow_version_line1:
        first_non_empty = next((ln.strip() for ln in src.splitlines() if ln.strip()), "")
        if not first_non_empty.startswith("#version 300 es"):
            errors.append(f"ERROR {where}:1: must start with '#version 300 es'")
        if len(version_matches) > 1:
            errors.append(f"ERROR {where}: duplicate #version directive")
    else:
        if version_matches:
            line = code.count("\n", 0, version_matches[0].start()) + 1
            errors.append(f"ERROR {where}:{line}: do not include #version (provided by common.glsl)")

    # Legacy WebGL1 / Shadertoy / sine-hash bans
    banned = [
        (r"\bgl_FragColor\b", "gl_FragColor is WebGL1; declare `layout(location = 0) out vec4 fragColor;`"),
        (r"\btexture2D\s*\(", "texture2D is WebGL1; use texture()"),
        (r"\biGlobalTime\b", "iGlobalTime is invalid in WebGL2; use uTime / iTime"),
        (r"\bfract\s*\(\s*[-+]?\s*(?:[\d.]+(?:[eE][-+]?\d+)?\s*\*\s*)?sin\s*\(|43758\.5453",
         "sine hash detected; use integer PCG hash12/hash22/hash33 from lib.glsl"),
    ]
    for pattern, msg in banned:
        seen_lines: set[int] = set()
        for m in re.finditer(pattern, code, re.M):
            line = code.count("\n", 0, m.start()) + 1
            if line not in seen_lines:
                seen_lines.add(line)
                errors.append(f"ERROR {where}:{line}: {msg}")

    # NaN hazards on literal arguments (extract full first argument to avoid false positives like `-0.5 * Q + sqrt(...)`)
    num_lit = r"[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?[fF]?"
    neg_lit_re = re.compile(rf"^\s*-\s*(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?[fF]?\s*$")
    nonpos_lit_re = re.compile(rf"^\s*(?:-\s*(?:\d+\.?\d*|\.\d+)|0+(?:\.0*)?)(?:[eE][+-]?\d+)?[fF]?\s*$")
    zero_lit_re = re.compile(r"^\s*[+-]?\s*0+(?:\.0*)?[fF]?\s*$")

    def _split_call_args(call_start: int) -> list[str]:
        depth = 0
        args: list[str] = []
        buf_start = call_start
        idx = call_start
        while idx < len(code):
            ch = code[idx]
            if ch == "(":
                depth += 1
            elif ch == ")":
                if depth == 0:
                    args.append(code[buf_start:idx])
                    return args
                depth -= 1
            elif ch == "," and depth == 0:
                args.append(code[buf_start:idx])
                buf_start = idx + 1
            idx += 1
        return args

    for m in re.finditer(r"\b(pow|sqrt|inversesqrt|log|log2|atan)\s*\(", code):
        fn = m.group(1)
        args = _split_call_args(m.end())
        if not args:
            continue
        arg0 = args[0]
        line = code.count("\n", 0, m.start()) + 1
        if fn == "pow":
            vec_m = re.match(r"^\s*vec[234]\s*\((.*)\)\s*$", arg0, re.S)
            has_neg_vec = bool(vec_m and any(neg_lit_re.match(c) for c in vec_m.group(1).split(",")))
            if neg_lit_re.match(arg0) or has_neg_vec:
                errors.append(f"ERROR {where}:{line}: pow() with negative literal base yields NaN in GLSL ES 3.00")
        elif fn == "sqrt":
            if neg_lit_re.match(arg0):
                errors.append(f"ERROR {where}:{line}: sqrt() of negative literal yields NaN")
        elif fn in ("inversesqrt", "log", "log2"):
            if nonpos_lit_re.match(arg0):
                errors.append(f"ERROR {where}:{line}: {fn}() of <= 0 literal yields Inf/NaN")
        elif fn == "atan" and len(args) >= 2:
            if zero_lit_re.match(arg0) and zero_lit_re.match(args[1]):
                errors.append(f"ERROR {where}:{line}: atan(0.0, 0.0) is undefined/NaN")

    # smoothstep edge monotonicity check
    for m in re.finditer(rf"\bsmoothstep\s*\(\s*({num_lit})\s*,\s*({num_lit})\s*,", code):
        if float(m[1]) >= float(m[2]):
            line = code.count("\n", 0, m.start()) + 1
            errors.append(f"ERROR {where}:{line}: smoothstep edges ({m[1]}, {m[2]}) must be strictly increasing")

    # round() portability warning
    for m in re.finditer(r"\bround\s*\(", code):
        line = code.count("\n", 0, m.start()) + 1
        warnings.append(f"WARNING {where}:{line}: round() is implementation-defined at .5; prefer floor(x + 0.5)")

    errors.extend(check_balanced_delimiters(code, where))
    return errors, warnings


def prepare_common_for_shadertoy(common_src: str) -> str:
    """Strip WebGL2 header and Shadertoy prelude-conflicting #defines for glsl_tools check."""
    out = re.sub(r"^\s*#\s*version\b[^\n]*\n?", "", common_src, flags=re.M)
    out = re.sub(r"^\s*precision\s+(?:highp|mediump|lowp)\s+\w+\s*;\s*\n?", "", out, flags=re.M)
    out = re.sub(r"^\s*#\s*define\s+(?:iTime|iFrame|iResolution)\b[^\n]*\n?", "", out, flags=re.M)
    return out


def wrap_fragment_to_shadertoy(
    frag_src: str,
    frag_name: str,
    common_src: str,
    lib_src: str,
    march_src: str | None = None,
) -> tuple[str, list[str]]:
    """Convert a WebGL2 pass fragment shader into a Shadertoy-checkable unit."""
    errors: list[str] = []
    code = strip_comments(frag_src)

    # Identify fragment output variable (prefer layout(location = 0) out vec4 <name>;)
    out_match = re.search(
        r"^\s*(?:layout\s*\(\s*location\s*=\s*0\s*\)\s*)?out\s+(?:highp\s+|mediump\s+|lowp\s+)?vec4\s+(\w+)\s*;",
        code,
        re.M,
    )
    if not out_match:
        errors.append(f"ERROR {frag_name}: missing fragment output `layout(location = 0) out vec4 fragColor;`")
        out_var = "fragColor"
    else:
        out_var = out_match.group(1)

    if not re.search(r"\bvoid\s+main\s*\(\s*(?:void)?\s*\)", code):
        errors.append(f"ERROR {frag_name}: missing `void main()` entry point")

    # Enforce map(vec3) separation contract
    defines_map = bool(re.search(r"\bvec2\s+map\s*\(\s*vec3\b", code))
    uses_march_helpers = bool(
        re.search(r"\b(?:raymarch|calcNormal|softShadow|calcAO|sdfThickness)\s*\(", code)
    )
    if frag_name == "hero.frag.glsl" and not defines_map:
        errors.append(f"ERROR {frag_name}: hero.frag.glsl must define `vec2 map(vec3 p)`")
    if uses_march_helpers and not defines_map:
        errors.append(
            f"ERROR {frag_name}: calls sdf_march helpers without defining `vec2 map(vec3 p)`"
        )

    # Rewrite fragment output and void main() -> void mainImage(out vec4 <out_var>, in vec2 fragCoord)
    wrapped_body = re.sub(
        r"^\s*(?:layout\s*\(\s*location\s*=\s*0\s*\)\s*)?out\s+(?:highp\s+|mediump\s+|lowp\s+)?vec4\s+"
        + re.escape(out_var)
        + r"\s*;\s*\n?",
        "",
        frag_src,
        count=1,
        flags=re.M,
    )
    wrapped_body = re.sub(
        r"\bvoid\s+main\s*\(\s*(?:void)?\s*\)",
        f"void mainImage(out vec4 {out_var}, in vec2 fragCoord)",
        wrapped_body,
        count=1,
    )

    parts = [prepare_common_for_shadertoy(common_src), lib_src]
    if (defines_map or uses_march_helpers) and march_src is not None:
        parts.append(march_src)
    parts.append(wrapped_body)
    return "\n\n".join(parts), errors


def run_glsl_tools_check(glsl_tools_path: Path, path: Path, defs: bool = False) -> tuple[int, str]:
    """Invoke `glsl_tools.py check` and capture status & output."""
    cmd = [sys.executable, str(glsl_tools_path), "check"]
    if defs:
        cmd.append("--defs")
    cmd.append(str(path))
    res = subprocess.run(cmd, capture_output=True, text=True)
    combined = (res.stdout + "\n" + res.stderr).strip()
    return res.returncode, combined


def validate_common_contract(common_src: str) -> list[str]:
    """Verify common.glsl exports every required uniform and shared helper."""
    errors: list[str] = []
    code = strip_comments(common_src)
    for uni in REQUIRED_COMMON_UNIFORMS:
        if not re.search(rf"\buniform\s+[^;]*\b{re.escape(uni)}\b", code):
            errors.append(f"ERROR common.glsl: missing required uniform `{uni}`")
    for helper in ("sampleTerrainGLSL", "pixelToView", "viewToPixel"):
        if not re.search(rf"\b{helper}\s*\(", code):
            errors.append(f"ERROR common.glsl: missing required helper `{helper}`")
    for macro in ("ZERO", "iTime", "iFrame", "iResolution"):
        if not re.search(rf"^\s*#\s*define\s+{macro}\b", code, re.M):
            errors.append(f"ERROR common.glsl: missing `#define {macro}`")
    return errors


def validate_lib_contract(lib_src: str) -> list[str]:
    """Verify lib.glsl contains requested symbols and zero map/Shadertoy global leaks."""
    errors: list[str] = []
    code = strip_comments(lib_src)
    for sym in LIB_SYMBOLS:
        if not re.search(rf"\b{re.escape(sym)}\b", code):
            errors.append(f"ERROR lib.glsl: missing required symbol `{sym}`")
    for forbidden in ("iTime", "iResolution", "iFrame", "iMouse", "map"):
        if re.search(rf"\b{forbidden}\b", code):
            errors.append(f"ERROR lib.glsl: forbidden undeclared global/prototype `{forbidden}` in code")
    return errors


def check_shaders(glsl_tools_path: Path, targets: list[Path]) -> int:
    """Validate the specified shader files (or all shaders in src/shaders/)."""
    if not targets:
        if not SHADER_DIR.is_dir():
            print("No src/shaders directory found.")
            return 1
        targets = sorted(SHADER_DIR.glob("*.glsl"))

    common_path = SHADER_DIR / "common.glsl"
    lib_path = SHADER_DIR / "lib.glsl"
    march_path = SHADER_DIR / "sdf_march.glsl"

    common_src = common_path.read_text(encoding="utf-8") if common_path.is_file() else ""
    lib_src = lib_path.read_text(encoding="utf-8") if lib_path.is_file() else ""
    march_src = march_path.read_text(encoding="utf-8") if march_path.is_file() else ""

    all_errors: list[str] = []
    all_warnings: list[str] = []

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = Path(tmpdir)
        for path in targets:
            if not path.is_file():
                all_errors.append(f"ERROR {path}: file does not exist")
                continue

            name = path.name
            src = path.read_text(encoding="utf-8")
            rel = str(path.relative_to(ROOT_DIR)) if ROOT_DIR in path.parents else str(path)

            if name == "common.glsl":
                errs, warns = check_nan_and_es3_hazards(src, rel, allow_version_line1=True)
                all_errors.extend(errs)
                all_warnings.extend(warns)
                all_errors.extend(validate_common_contract(src))

                stripped_common = tmp / "common_defs.glsl"
                stripped_common.write_text(prepare_common_for_shadertoy(src), encoding="utf-8")
                rc, msg = run_glsl_tools_check(glsl_tools_path, stripped_common, defs=True)
                if rc != 0:
                    all_errors.append(f"ERROR {rel}: glsl_tools.py check failed:\n{msg}")

            elif name == "lib.glsl":
                errs, warns = check_nan_and_es3_hazards(src, rel, allow_version_line1=False)
                all_errors.extend(errs)
                all_warnings.extend(warns)
                all_errors.extend(validate_lib_contract(src))
                rc, msg = run_glsl_tools_check(glsl_tools_path, path, defs=True)
                if rc != 0:
                    all_errors.append(f"ERROR {rel}: glsl_tools.py check failed:\n{msg}")

            elif name == "sdf_march.glsl":
                errs, warns = check_nan_and_es3_hazards(src, rel, allow_version_line1=False)
                all_errors.extend(errs)
                all_warnings.extend(warns)
                if "#ifndef ZERO" not in src:
                    all_errors.append(f"ERROR {rel}: must guard `#define ZERO` with `#ifndef ZERO`")
                rc, msg = run_glsl_tools_check(glsl_tools_path, path, defs=True)
                if rc != 0:
                    all_errors.append(f"ERROR {rel}: glsl_tools.py check failed:\n{msg}")

            elif name.endswith(".vert.glsl"):
                errs, warns = check_nan_and_es3_hazards(src, rel, allow_version_line1=True)
                all_errors.extend(errs)
                all_warnings.extend(warns)
                code = strip_comments(src)
                if not re.search(r"\bvoid\s+main\s*\(\s*(?:void)?\s*\)", code):
                    all_errors.append(f"ERROR {rel}: missing `void main()`")
                if "gl_Position" not in code:
                    all_errors.append(f"ERROR {rel}: vertex shader does not write `gl_Position`")

            elif name.endswith(".frag.glsl"):
                if not common_src or not lib_src:
                    all_errors.append(f"ERROR {rel}: common.glsl and lib.glsl must exist before checking fragment shaders")
                    continue
                errs, warns = check_nan_and_es3_hazards(src, rel, allow_version_line1=False)
                all_errors.extend(errs)
                all_warnings.extend(warns)

                wrapped_src, wrap_errs = wrap_fragment_to_shadertoy(
                    src, name, common_src, lib_src, march_src or None
                )
                all_errors.extend(wrap_errs)

                wrapped_path = tmp / f"wrapped_{name}"
                wrapped_path.write_text(wrapped_src, encoding="utf-8")
                rc, msg = run_glsl_tools_check(glsl_tools_path, wrapped_path, defs=False)
                if rc != 0:
                    all_errors.append(f"ERROR {rel}: glsl_tools.py check failed:\n{msg}")
                elif "WARNING" in msg:
                    all_warnings.append(f"WARNING {rel} (glsl_tools): {msg}")
            else:
                errs, warns = check_nan_and_es3_hazards(src, rel, allow_version_line1=False)
                all_errors.extend(errs)
                all_warnings.extend(warns)

            print(f"[checked] {rel}")

    for w in all_warnings:
        print(w)
    for e in all_errors:
        print(e)
    print(f"Shader check complete: {len(targets)} file(s), {len(all_errors)} error(s), {len(all_warnings)} warning(s)")
    return 1 if all_errors else 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="Check shaders using glsl_tools.py and ES3/NaN checks")
    parser.add_argument("--no-docs", action="store_true", help="Omit summary comments when generating lib.glsl")
    parser.add_argument("--glsl-tools", help="Path to shader-art-coding/scripts/glsl_tools.py")
    parser.add_argument("shaders", nargs="*", help="Optional shader paths for --check")
    args = parser.parse_args(argv)

    glsl_tools_path = resolve_glsl_tools(args.glsl_tools)

    if args.check:
        targets = [Path(s) if Path(s).is_absolute() else (ROOT_DIR / s) for s in args.shaders]
        return check_shaders(glsl_tools_path, targets)

    lib_path, march_path = build_libraries(glsl_tools_path, no_docs=args.no_docs)
    print(f"Generated {lib_path.relative_to(ROOT_DIR)} ({lib_path.stat().st_size} bytes)")
    print(f"Generated {march_path.relative_to(ROOT_DIR)} ({march_path.stat().st_size} bytes)")

    core_targets = [
        p for p in (SHADER_DIR / "common.glsl", lib_path, march_path) if p.is_file()
    ]
    return check_shaders(glsl_tools_path, core_targets)


if __name__ == "__main__":
    sys.exit(main())

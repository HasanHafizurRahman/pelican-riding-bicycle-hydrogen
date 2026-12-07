#!/usr/bin/env python3
"""Static HTTP development server for Pelican & Spokes.

Provides deterministic MIME mappings (essential on Windows where the system
registry may map .js to text/plain and break ES module imports) and disables
caching via `Cache-Control: no-store`.
"""

from __future__ import annotations

import argparse
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys

EXPLICIT_MIME_TYPES: dict[str, str] = {
    ".html": "text/html; charset=utf-8",
    ".htm": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "application/javascript; charset=utf-8",
    ".mjs": "application/javascript; charset=utf-8",
    ".glsl": "text/plain; charset=utf-8",
    ".vert": "text/plain; charset=utf-8",
    ".frag": "text/plain; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".webp": "image/webp",
    ".ico": "image/x-icon",
    ".woff2": "font/woff2",
}


class CinemaStaticHandler(SimpleHTTPRequestHandler):
    """HTTP request handler with explicit MIME types and no-store cache headers."""

    extensions_map = {
        **SimpleHTTPRequestHandler.extensions_map,
        **EXPLICIT_MIME_TYPES,
    }

    def guess_type(self, path: str) -> str:
        ext = Path(path).suffix.lower()
        if ext in EXPLICIT_MIME_TYPES:
            return EXPLICIT_MIME_TYPES[ext]
        return super().guess_type(path)

    def end_headers(self) -> None:
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    default_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(
        description="Serve Pelican & Spokes static assets for development and verification."
    )
    parser.add_argument(
        "--port",
        type=int,
        default=4173,
        help="TCP port to listen on (default: 4173)",
    )
    parser.add_argument(
        "--dir",
        type=Path,
        default=default_root,
        help="Root directory to serve (default: workspace root)",
    )
    parser.add_argument(
        "--host",
        default="127.0.0.1",
        help="Host interface to bind (default: 127.0.0.1)",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    serve_dir = args.dir.resolve()
    if not serve_dir.is_dir():
        print(f"Error: directory does not exist: {serve_dir}", file=sys.stderr)
        return 1

    handler_cls = partial(CinemaStaticHandler, directory=str(serve_dir))
    server = ThreadingHTTPServer((args.host, args.port), handler_cls)
    actual_port = server.server_address[1]
    print(f"Serving {serve_dir} at http://{args.host}:{actual_port}/", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nShutting down server.", flush=True)
    finally:
        server.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

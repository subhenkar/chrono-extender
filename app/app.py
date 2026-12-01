"""Executable entry point for the Chrono Kubernetes GPU scheduling extender."""

from __future__ import annotations

import sys

from chrono.config import ConfigurationError, load_config
from chrono.http_server import serve


def main() -> int:
    """Load configuration and run the Chrono HTTP server."""
    try:
        config = load_config()
    except ConfigurationError as exc:
        print(f"Configuration error: {exc}", file=sys.stderr)
        return 1

    try:
        serve(config)
    except OSError as exc:
        print(f"Server startup error: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())

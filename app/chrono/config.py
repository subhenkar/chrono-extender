"""Runtime configuration loading and validation for Chrono."""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass
import logging
import os

DEFAULT_HOST = "0.0.0.0"
DEFAULT_PORT = 8888
DEFAULT_GPU_RESOURCE_NAME = "nvidia.com/gpu"
DEFAULT_SCORING_POLICY = "capacity-binpack"
DEFAULT_MAX_REQUEST_BYTES = 1048576  # 1 MiB
MAX_ALLOWED_REQUEST_BYTES = 67108864  # 64 MiB upper safety bound
DEFAULT_LOG_LEVEL = "INFO"

SUPPORTED_SCORING_POLICIES: frozenset[str] = frozenset({"capacity-binpack"})
SUPPORTED_LOG_LEVELS: dict[str, int] = {
    "CRITICAL": logging.CRITICAL,
    "ERROR": logging.ERROR,
    "WARNING": logging.WARNING,
    "INFO": logging.INFO,
    "DEBUG": logging.DEBUG,
}


class ConfigurationError(ValueError):
    """Raised when startup configuration is invalid."""


@dataclass(frozen=True)
class ChronoConfig:
    """Immutable runtime configuration for the Chrono scheduling extender."""

    host: str = DEFAULT_HOST
    port: int = DEFAULT_PORT
    gpu_resource_name: str = DEFAULT_GPU_RESOURCE_NAME
    scoring_policy: str = DEFAULT_SCORING_POLICY
    max_request_bytes: int = DEFAULT_MAX_REQUEST_BYTES
    log_level: str = DEFAULT_LOG_LEVEL


def _parse_non_empty_str(raw: str | None, default: str, var_name: str) -> str:
    if raw is None:
        return default
    if not raw.strip():
        raise ConfigurationError(f"{var_name} must be a non-empty string.")
    return raw.strip()


def _parse_port(raw: str | None) -> int:
    if raw is None:
        return DEFAULT_PORT
    stripped = raw.strip()
    try:
        port = int(stripped)
    except ValueError as exc:
        raise ConfigurationError(
            f"CHRONO_PORT must be an integer between 1 and 65535, got {raw!r}."
        ) from exc
    if port < 1 or port > 65535:
        raise ConfigurationError(
            f"CHRONO_PORT must be between 1 and 65535, got {port}."
        )
    return port


def _parse_max_request_bytes(raw: str | None) -> int:
    if raw is None:
        return DEFAULT_MAX_REQUEST_BYTES
    stripped = raw.strip()
    try:
        value = int(stripped)
    except ValueError as exc:
        raise ConfigurationError(
            f"CHRONO_MAX_REQUEST_BYTES must be a positive integer, got {raw!r}."
        ) from exc
    if value < 1 or value > MAX_ALLOWED_REQUEST_BYTES:
        raise ConfigurationError(
            f"CHRONO_MAX_REQUEST_BYTES must be between 1 and {MAX_ALLOWED_REQUEST_BYTES}, got {value}."
        )
    return value


def _parse_scoring_policy(raw: str | None) -> str:
    if raw is None:
        return DEFAULT_SCORING_POLICY
    policy = raw.strip()
    if policy not in SUPPORTED_SCORING_POLICIES:
        supported = ", ".join(sorted(SUPPORTED_SCORING_POLICIES))
        raise ConfigurationError(
            f"Unsupported CHRONO_SCORING_POLICY {raw!r}; supported policies: {supported}."
        )
    return policy


def _parse_log_level(raw: str | None) -> str:
    if raw is None:
        return DEFAULT_LOG_LEVEL
    level = raw.strip().upper()
    if level not in SUPPORTED_LOG_LEVELS:
        supported = ", ".join(SUPPORTED_LOG_LEVELS)
        raise ConfigurationError(
            f"Unsupported CHRONO_LOG_LEVEL {raw!r}; supported levels: {supported}."
        )
    return level


def load_config(environ: Mapping[str, str] | None = None) -> ChronoConfig:
    """Load and validate Chrono configuration from environment variables."""
    env = os.environ if environ is None else environ

    host = _parse_non_empty_str(env.get("CHRONO_HOST"), DEFAULT_HOST, "CHRONO_HOST")
    port = _parse_port(env.get("CHRONO_PORT"))
    gpu_resource_name = _parse_non_empty_str(
        env.get("CHRONO_GPU_RESOURCE_NAME"),
        DEFAULT_GPU_RESOURCE_NAME,
        "CHRONO_GPU_RESOURCE_NAME",
    )
    scoring_policy = _parse_scoring_policy(env.get("CHRONO_SCORING_POLICY"))
    max_request_bytes = _parse_max_request_bytes(env.get("CHRONO_MAX_REQUEST_BYTES"))
    log_level = _parse_log_level(env.get("CHRONO_LOG_LEVEL"))

    return ChronoConfig(
        host=host,
        port=port,
        gpu_resource_name=gpu_resource_name,
        scoring_policy=scoring_policy,
        max_request_bytes=max_request_bytes,
        log_level=log_level,
    )

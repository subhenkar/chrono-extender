"""Strict integer quantity parsing for Kubernetes GPU extended resources."""

from __future__ import annotations

import re
from typing import Any

_ASCII_DIGITS_RE = re.compile(r"^[0-9]+$")


class QuantityError(ValueError):
    """Raised when a Kubernetes GPU resource quantity is malformed or unsupported."""


def parse_gpu_quantity(value: Any) -> int:
    """Parse a non-negative integer GPU resource quantity.

    Kubernetes extended resources (such as ``nvidia.com/gpu``) are whole-number
    quantities. Only non-negative integers and ASCII decimal digit strings are
    accepted. Booleans, floats, negative values, fractional strings, and SI
    suffixes (for example ``500m``) are rejected.
    """
    if isinstance(value, bool):
        raise QuantityError(f"Boolean value {value!r} is not a valid GPU quantity.")

    if isinstance(value, int):
        if value < 0:
            raise QuantityError(f"GPU quantity must be non-negative, got {value}.")
        return value

    if isinstance(value, str):
        if not value or not _ASCII_DIGITS_RE.fullmatch(value):
            raise QuantityError(
                f"GPU quantity string must be a non-negative integer, got {value!r}."
            )
        return int(value, 10)

    if isinstance(value, float):
        raise QuantityError(
            f"Floating-point GPU quantity {value!r} is not supported; use an integer."
        )

    raise QuantityError(
        f"Unsupported GPU quantity type {type(value).__name__}: {value!r}."
    )

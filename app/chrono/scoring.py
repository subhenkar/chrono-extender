"""Deterministic placement scoring for Chrono."""

from __future__ import annotations

from dataclasses import dataclass
import logging

from chrono.config import SUPPORTED_SCORING_POLICIES
from chrono.gpu import calculate_effective_gpu_request, extract_node_allocatable_gpu
from chrono.request_parser import ExtenderRequest

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class HostPriority:
    """Kubernetes extender HostPriority entry."""

    host: str
    score: int


def round_half_up_div(numerator: int, denominator: int) -> int:
    """Divide non-negative integers with deterministic round-half-up semantics."""
    if denominator <= 0:
        raise ValueError("denominator must be positive")
    if numerator < 0:
        raise ValueError("numerator must be non-negative")
    return (2 * numerator + denominator) // (2 * denominator)


def score_nodes(
    request: ExtenderRequest,
    resource_name: str,
    policy: str = "capacity-binpack",
) -> list[HostPriority]:
    """Score candidate nodes using the configured deterministic placement policy.

    Under ``capacity-binpack``, eligible nodes with smaller advertised GPU
    capacity classes receive higher scores (0..10 inclusive). Non-GPU pods,
    ``NodeNames``-only requests, and ineligible nodes receive score ``0``.
    """
    if policy not in SUPPORTED_SCORING_POLICIES:
        raise ValueError(f"Unsupported scoring policy: {policy!r}")

    effective_gpu = calculate_effective_gpu_request(request.pod, resource_name)

    if effective_gpu == 0:
        return [HostPriority(host=node.name, score=0) for node in request.candidates]

    if request.names_only:
        logger.warning(
            "Received NodeNames-only prioritize request for pod '%s'; "
            "allocatable %s capacity is unavailable, returning neutral scores.",
            request.pod.name or "<unnamed>",
            resource_name,
        )
        return [HostPriority(host=node.name, score=0) for node in request.candidates]

    capacities: list[int | None] = []
    eligible_capacities: list[int] = []

    for node in request.candidates:
        node_cap = extract_node_allocatable_gpu(node, resource_name)
        if (
            node_cap.error is None
            and node_cap.capacity is not None
            and node_cap.capacity >= effective_gpu
        ):
            capacities.append(node_cap.capacity)
            eligible_capacities.append(node_cap.capacity)
        else:
            capacities.append(None)

    if not eligible_capacities:
        return [HostPriority(host=node.name, score=0) for node in request.candidates]

    min_capacity = min(eligible_capacities)
    max_capacity = max(eligible_capacities)

    results: list[HostPriority] = []
    for node, cap in zip(request.candidates, capacities):
        if cap is None:
            score = 0
        elif max_capacity == min_capacity:
            score = 10
        else:
            penalty = round_half_up_div(
                10 * (cap - min_capacity),
                max_capacity - min_capacity,
            )
            score = max(0, min(10, 10 - penalty))
        results.append(HostPriority(host=node.name, score=score))

    return results

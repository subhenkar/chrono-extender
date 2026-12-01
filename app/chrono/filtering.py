"""Candidate node GPU feasibility filtering."""

from __future__ import annotations

from dataclasses import dataclass
import logging

from chrono.gpu import calculate_effective_gpu_request, extract_node_allocatable_gpu
from chrono.request_parser import ExtenderRequest

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class FilterResult:
    """Result of evaluating GPU feasibility across candidate nodes."""

    node_names: list[str]
    node_objects: list[dict[str, object]]
    failed_nodes: dict[str, str]
    names_only: bool
    effective_gpu_request: int


def filter_nodes(request: ExtenderRequest, resource_name: str) -> FilterResult:
    """Filter candidate nodes by advertised GPU capacity.

    For non-GPU pods (effective request == 0), all candidates are preserved.
    For ``NodeNames``-only requests where ``Node.status.allocatable`` is
    absent, candidate names are preserved because capacity cannot be inspected.
    """
    effective_gpu = calculate_effective_gpu_request(request.pod, resource_name)

    if request.names_only:
        logger.warning(
            "Received NodeNames-only filter request for pod '%s'; "
            "allocatable %s capacity is unavailable and could not be verified.",
            request.pod.name or "<unnamed>",
            resource_name,
        )
        return FilterResult(
            node_names=[node.name for node in request.candidates],
            node_objects=[],
            failed_nodes={},
            names_only=True,
            effective_gpu_request=effective_gpu,
        )

    if effective_gpu == 0:
        return FilterResult(
            node_names=[node.name for node in request.candidates],
            node_objects=[
                node.raw_object for node in request.candidates
                if node.raw_object is not None
            ],
            failed_nodes={},
            names_only=False,
            effective_gpu_request=0,
        )

    eligible: list[str] = []
    eligible_objects: list[dict[str, object]] = []
    failed: dict[str, str] = {}

    for node in request.candidates:
        node_cap = extract_node_allocatable_gpu(node, resource_name)
        if node_cap.error is not None:
            failed[node.name] = node_cap.error
            continue
        assert node_cap.capacity is not None
        if node_cap.capacity < effective_gpu:
            failed[node.name] = (
                f"insufficient {resource_name}: "
                f"advertised {node_cap.capacity}, requested {effective_gpu}"
            )
            continue
        eligible.append(node.name)
        if node.raw_object is not None:
            eligible_objects.append(node.raw_object)

    return FilterResult(
        node_names=eligible,
        node_objects=eligible_objects,
        failed_nodes=failed,
        names_only=False,
        effective_gpu_request=effective_gpu,
    )

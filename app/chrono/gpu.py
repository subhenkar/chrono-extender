"""Effective pod GPU request calculation and node allocatable GPU extraction."""

from __future__ import annotations

from dataclasses import dataclass

from chrono.quantities import QuantityError, parse_gpu_quantity
from chrono.request_parser import NormalizedContainer, NormalizedNode, NormalizedPod


class GpuValidationError(ValueError):
    """Raised when a pod declares invalid or unsupported GPU resource requests."""


@dataclass(frozen=True)
class NodeGpuCapacity:
    """Advertised GPU capacity extracted from a candidate node."""

    node_name: str
    capacity: int | None
    error: str | None = None


def _container_gpu_request(
    container: NormalizedContainer, resource_name: str, label: str
) -> int:
    has_req = resource_name in container.requests
    has_lim = resource_name in container.limits

    req_val: int | None = None
    lim_val: int | None = None

    if has_req:
        try:
            req_val = parse_gpu_quantity(container.requests[resource_name])
        except QuantityError as exc:
            raise GpuValidationError(
                f"Invalid {resource_name} request in {label}: {exc}"
            ) from exc

    if has_lim:
        try:
            lim_val = parse_gpu_quantity(container.limits[resource_name])
        except QuantityError as exc:
            raise GpuValidationError(
                f"Invalid {resource_name} limit in {label}: {exc}"
            ) from exc

    if req_val is not None and lim_val is not None:
        if req_val > lim_val:
            raise GpuValidationError(
                f"Conflicting {resource_name} declaration in {label}: "
                f"request ({req_val}) exceeds limit ({lim_val})."
            )
        return req_val

    if req_val is not None:
        return req_val

    if lim_val is not None:
        return lim_val

    return 0


def calculate_effective_gpu_request(pod: NormalizedPod, resource_name: str) -> int:
    """Calculate the pod's effective GPU request from regular and init containers.

    Pod-level ``spec.resources`` declarations are explicitly rejected because
    pod-level resource semantics are outside Part 1 scope.

    For ``initContainers``, non-restartable init containers run sequentially
    before regular containers, while restartable init sidecars
    (``restartPolicy: Always``) remain active alongside subsequent init
    containers and regular containers.
    """
    if pod.pod_level_resources is not None:
        raise GpuValidationError(
            "Pod-level 'spec.resources' declarations are not supported."
        )

    regular_sum = 0
    for idx, container in enumerate(pod.containers):
        label = container.name or f"containers[{idx}]"
        regular_sum += _container_gpu_request(container, resource_name, label)

    sidecar_sum = 0
    max_init_peak = 0
    for idx, init_container in enumerate(pod.init_containers):
        label = init_container.name or f"initContainers[{idx}]"
        init_req = _container_gpu_request(init_container, resource_name, label)
        if init_container.restart_policy == "Always":
            sidecar_sum += init_req
            if sidecar_sum > max_init_peak:
                max_init_peak = sidecar_sum
        else:
            peak = sidecar_sum + init_req
            if peak > max_init_peak:
                max_init_peak = peak

    return max(regular_sum + sidecar_sum, max_init_peak)


def extract_node_allocatable_gpu(
    node: NormalizedNode, resource_name: str
) -> NodeGpuCapacity:
    """Extract a node's advertised allocatable GPU capacity.

    ``Node.status.allocatable`` is total advertised capacity, not live
    unallocated capacity. Missing resource keys resolve to ``0`` advertised
    capacity; malformed values produce an error string on the node result
    rather than raising an exception for the whole request.
    """
    if node.allocatable is None:
        return NodeGpuCapacity(node_name=node.name, capacity=None, error=None)

    if resource_name not in node.allocatable:
        return NodeGpuCapacity(node_name=node.name, capacity=0, error=None)

    try:
        capacity = parse_gpu_quantity(node.allocatable[resource_name])
    except QuantityError:
        return NodeGpuCapacity(
            node_name=node.name,
            capacity=None,
            error=f"malformed allocatable {resource_name} quantity",
        )

    return NodeGpuCapacity(node_name=node.name, capacity=capacity, error=None)

"""Kubernetes scheduler extender request parsing and structural validation."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any


class RequestValidationError(ValueError):
    """Raised when an extender request payload fails structural validation."""


@dataclass(frozen=True)
class NormalizedContainer:
    """Normalized container resource declaration."""

    name: str
    requests: dict[str, Any]
    limits: dict[str, Any]
    restart_policy: str | None = None


@dataclass(frozen=True)
class NormalizedPod:
    """Normalized pod resource declaration extracted from extender input."""

    name: str
    namespace: str | None
    containers: tuple[NormalizedContainer, ...]
    init_containers: tuple[NormalizedContainer, ...]
    pod_level_resources: dict[str, Any] | None = None


@dataclass(frozen=True)
class NormalizedNode:
    """Normalized candidate node representation.

    When ``allocatable`` is ``None``, the request supplied only ``NodeNames``
    and node capacity cannot be inspected.
    """

    name: str
    allocatable: dict[str, Any] | None
    raw_object: dict[str, Any] | None = None


@dataclass(frozen=True)
class ExtenderRequest:
    """Normalized Kubernetes scheduler extender filter/prioritize request."""

    pod: NormalizedPod
    candidates: tuple[NormalizedNode, ...]
    names_only: bool


def _require_dict(value: Any, field_path: str) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise RequestValidationError(f"'{field_path}' must be a JSON object.")
    return value


def _require_list(value: Any, field_path: str) -> list[Any]:
    if not isinstance(value, list):
        raise RequestValidationError(f"'{field_path}' must be a JSON array.")
    return value


def _parse_container(raw: Any, field_path: str) -> NormalizedContainer:
    obj = _require_dict(raw, field_path)

    raw_name = obj.get("name", "")
    if raw_name is None:
        name = ""
    elif isinstance(raw_name, str):
        name = raw_name
    else:
        raise RequestValidationError(f"'{field_path}.name' must be a string.")

    raw_restart_policy = obj.get("restartPolicy")
    if raw_restart_policy is not None and not isinstance(raw_restart_policy, str):
        raise RequestValidationError(f"'{field_path}.restartPolicy' must be a string.")

    raw_resources = obj.get("resources")
    if raw_resources is None:
        return NormalizedContainer(
            name=name,
            requests={},
            limits={},
            restart_policy=raw_restart_policy,
        )

    resources = _require_dict(raw_resources, f"{field_path}.resources")

    raw_requests = resources.get("requests")
    if raw_requests is None:
        requests: dict[str, Any] = {}
    else:
        requests = dict(_require_dict(raw_requests, f"{field_path}.resources.requests"))

    raw_limits = resources.get("limits")
    if raw_limits is None:
        limits: dict[str, Any] = {}
    else:
        limits = dict(_require_dict(raw_limits, f"{field_path}.resources.limits"))

    return NormalizedContainer(
        name=name,
        requests=requests,
        limits=limits,
        restart_policy=raw_restart_policy,
    )


def _parse_pod(raw_pod: Any) -> NormalizedPod:
    pod_obj = _require_dict(raw_pod, "Pod")

    pod_name = ""
    pod_namespace: str | None = None
    raw_metadata = pod_obj.get("metadata")
    if raw_metadata is not None:
        metadata = _require_dict(raw_metadata, "Pod.metadata")
        raw_name = metadata.get("name")
        if raw_name is not None:
            if not isinstance(raw_name, str):
                raise RequestValidationError("'Pod.metadata.name' must be a string.")
            pod_name = raw_name
        raw_ns = metadata.get("namespace")
        if raw_ns is not None:
            if not isinstance(raw_ns, str):
                raise RequestValidationError(
                    "'Pod.metadata.namespace' must be a string."
                )
            pod_namespace = raw_ns

    if "spec" not in pod_obj or pod_obj["spec"] is None:
        raise RequestValidationError("'Pod.spec' is required.")
    spec = _require_dict(pod_obj["spec"], "Pod.spec")

    raw_pod_resources = spec.get("resources")
    pod_level_resources: dict[str, Any] | None = None
    if raw_pod_resources is not None:
        pod_level_resources = dict(_require_dict(raw_pod_resources, "Pod.spec.resources"))

    if "containers" not in spec or spec["containers"] is None:
        raise RequestValidationError("'Pod.spec.containers' is required.")
    raw_containers = _require_list(spec["containers"], "Pod.spec.containers")
    containers = tuple(
        _parse_container(item, f"Pod.spec.containers[{idx}]")
        for idx, item in enumerate(raw_containers)
    )

    raw_init = spec.get("initContainers")
    if raw_init is None:
        init_containers: tuple[NormalizedContainer, ...] = ()
    else:
        init_list = _require_list(raw_init, "Pod.spec.initContainers")
        init_containers = tuple(
            _parse_container(item, f"Pod.spec.initContainers[{idx}]")
            for idx, item in enumerate(init_list)
        )

    return NormalizedPod(
        name=pod_name,
        namespace=pod_namespace,
        containers=containers,
        init_containers=init_containers,
        pod_level_resources=pod_level_resources,
    )


def _parse_nodes_from_items(raw_nodes: Any) -> tuple[NormalizedNode, ...]:
    nodes_obj = _require_dict(raw_nodes, "Nodes")
    if "items" not in nodes_obj or nodes_obj["items"] is None:
        raise RequestValidationError("'Nodes.items' is required when 'Nodes' is provided.")
    items = _require_list(nodes_obj["items"], "Nodes.items")

    seen: set[str] = set()
    candidates: list[NormalizedNode] = []
    for idx, raw_node in enumerate(items):
        node_obj = _require_dict(raw_node, f"Nodes.items[{idx}]")
        raw_metadata = node_obj.get("metadata")
        if raw_metadata is None:
            raise RequestValidationError(f"'Nodes.items[{idx}].metadata' is required.")
        metadata = _require_dict(raw_metadata, f"Nodes.items[{idx}].metadata")

        raw_name = metadata.get("name")
        if not isinstance(raw_name, str) or not raw_name.strip():
            raise RequestValidationError(
                f"'Nodes.items[{idx}].metadata.name' must be a non-empty string."
            )

        if raw_name in seen:
            continue
        seen.add(raw_name)

        allocatable: dict[str, Any] = {}
        raw_status = node_obj.get("status")
        if raw_status is not None:
            status = _require_dict(raw_status, f"Nodes.items[{idx}].status")
            raw_alloc = status.get("allocatable")
            if raw_alloc is not None:
                allocatable = dict(
                    _require_dict(
                        raw_alloc, f"Nodes.items[{idx}].status.allocatable"
                    )
                )

        candidates.append(
            NormalizedNode(
                name=raw_name,
                allocatable=allocatable,
                raw_object=node_obj,
            )
        )

    return tuple(candidates)


def _parse_nodes_from_names(raw_names: Any) -> tuple[NormalizedNode, ...]:
    names_list = _require_list(raw_names, "NodeNames")
    seen: set[str] = set()
    candidates: list[NormalizedNode] = []
    for idx, raw_name in enumerate(names_list):
        if not isinstance(raw_name, str) or not raw_name.strip():
            raise RequestValidationError(
                f"'NodeNames[{idx}]' must be a non-empty string."
            )
        if raw_name in seen:
            continue
        seen.add(raw_name)
        candidates.append(NormalizedNode(name=raw_name, allocatable=None))
    return tuple(candidates)


def parse_extender_request(payload: Any) -> ExtenderRequest:
    """Parse and validate a Kubernetes scheduler extender request payload."""
    root = _require_dict(payload, "request")

    if "Pod" not in root or root["Pod"] is None:
        raise RequestValidationError("'Pod' is required.")
    pod = _parse_pod(root["Pod"])

    has_nodes = root.get("Nodes") is not None
    has_node_names = root.get("NodeNames") is not None

    if not has_nodes and not has_node_names:
        raise RequestValidationError(
            "Either 'Nodes' or 'NodeNames' must be provided."
        )

    if has_nodes:
        candidates = _parse_nodes_from_items(root["Nodes"])
        return ExtenderRequest(pod=pod, candidates=candidates, names_only=False)

    candidates = _parse_nodes_from_names(root["NodeNames"])
    return ExtenderRequest(pod=pod, candidates=candidates, names_only=True)

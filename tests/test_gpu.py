"""Unit tests for effective pod GPU request and node capacity extraction."""

from pathlib import Path
import sys
import unittest

APP_DIR = str(Path(__file__).resolve().parents[1] / "app")
if APP_DIR not in sys.path:
    sys.path.insert(0, APP_DIR)

from chrono.gpu import (
    GpuValidationError,
    calculate_effective_gpu_request,
    extract_node_allocatable_gpu,
)
from chrono.request_parser import NormalizedContainer, NormalizedNode, NormalizedPod

RESOURCE = "nvidia.com/gpu"


class TestGpuSemantics(unittest.TestCase):
    def test_single_regular_container_request(self) -> None:
        pod = NormalizedPod(
            name="p1",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={RESOURCE: "1"}, limits={}),
            ),
            init_containers=(),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 1)

    def test_multiple_regular_containers_summed(self) -> None:
        pod = NormalizedPod(
            name="p2",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={RESOURCE: "1"}, limits={}),
                NormalizedContainer(name="c2", requests={RESOURCE: 2}, limits={}),
            ),
            init_containers=(),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 3)

    def test_request_absent_limit_present_uses_limit(self) -> None:
        pod = NormalizedPod(
            name="p3",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={}, limits={RESOURCE: "2"}),
            ),
            init_containers=(),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 2)

    def test_request_and_limit_both_present(self) -> None:
        pod = NormalizedPod(
            name="p4",
            namespace="default",
            containers=(
                NormalizedContainer(
                    name="c1", requests={RESOURCE: "1"}, limits={RESOURCE: "2"}
                ),
            ),
            init_containers=(),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 1)

    def test_conflicting_request_exceeds_limit_rejected(self) -> None:
        pod = NormalizedPod(
            name="p4-bad",
            namespace="default",
            containers=(
                NormalizedContainer(
                    name="c1", requests={RESOURCE: "4"}, limits={RESOURCE: "2"}
                ),
            ),
            init_containers=(),
        )
        with self.assertRaises(GpuValidationError):
            calculate_effective_gpu_request(pod, RESOURCE)

    def test_no_gpu_request_returns_zero(self) -> None:
        pod = NormalizedPod(
            name="cpu-pod",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={"cpu": "2"}, limits={}),
            ),
            init_containers=(),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 0)

    def test_init_container_greater_than_regular_sum(self) -> None:
        pod = NormalizedPod(
            name="p-init",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={RESOURCE: "1"}, limits={}),
            ),
            init_containers=(
                NormalizedContainer(name="init1", requests={RESOURCE: "3"}, limits={}),
            ),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 3)

    def test_regular_sum_greater_than_init_maximum(self) -> None:
        pod = NormalizedPod(
            name="p-reg",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={RESOURCE: "2"}, limits={}),
                NormalizedContainer(name="c2", requests={RESOURCE: "2"}, limits={}),
            ),
            init_containers=(
                NormalizedContainer(name="init1", requests={RESOURCE: "1"}, limits={}),
                NormalizedContainer(name="init2", requests={RESOURCE: "3"}, limits={}),
            ),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 4)

    def test_multiple_non_restartable_init_containers_use_max(self) -> None:
        pod = NormalizedPod(
            name="p-inits",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={RESOURCE: "1"}, limits={}),
            ),
            init_containers=(
                NormalizedContainer(name="init1", requests={RESOURCE: "2"}, limits={}),
                NormalizedContainer(name="init2", requests={RESOURCE: "4"}, limits={}),
            ),
        )
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 4)

    def test_restartable_init_sidecar_cumulative_accounting(self) -> None:
        pod = NormalizedPod(
            name="p-sidecar",
            namespace="default",
            containers=(
                NormalizedContainer(name="app", requests={RESOURCE: "1"}, limits={}),
            ),
            init_containers=(
                NormalizedContainer(
                    name="sidecar",
                    requests={RESOURCE: "1"},
                    limits={},
                    restart_policy="Always",
                ),
                NormalizedContainer(name="init-step", requests={RESOURCE: "2"}, limits={}),
            ),
        )
        # During init-step: sidecar (1) + init-step (2) = 3.
        # During app: sidecar (1) + app (1) = 2. Effective = 3.
        self.assertEqual(calculate_effective_gpu_request(pod, RESOURCE), 3)

    def test_pod_level_resources_explicitly_rejected(self) -> None:
        pod = NormalizedPod(
            name="p-pod-res",
            namespace="default",
            containers=(
                NormalizedContainer(name="c1", requests={}, limits={}),
            ),
            init_containers=(),
            pod_level_resources={"requests": {RESOURCE: "1"}},
        )
        with self.assertRaises(GpuValidationError):
            calculate_effective_gpu_request(pod, RESOURCE)

    def test_node_allocatable_extraction(self) -> None:
        cap_ok = extract_node_allocatable_gpu(
            NormalizedNode(name="n1", allocatable={RESOURCE: "4"}), RESOURCE
        )
        self.assertEqual(cap_ok.capacity, 4)
        self.assertIsNone(cap_ok.error)

        cap_missing = extract_node_allocatable_gpu(
            NormalizedNode(name="n2", allocatable={"cpu": "8"}), RESOURCE
        )
        self.assertEqual(cap_missing.capacity, 0)
        self.assertIsNone(cap_missing.error)

        cap_bad = extract_node_allocatable_gpu(
            NormalizedNode(name="n3", allocatable={RESOURCE: "0.5"}), RESOURCE
        )
        self.assertIsNone(cap_bad.capacity)
        self.assertIsNotNone(cap_bad.error)

        cap_names_only = extract_node_allocatable_gpu(
            NormalizedNode(name="n4", allocatable=None), RESOURCE
        )
        self.assertIsNone(cap_names_only.capacity)
        self.assertIsNone(cap_names_only.error)


if __name__ == "__main__":
    unittest.main()

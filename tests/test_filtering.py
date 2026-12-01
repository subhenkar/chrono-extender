"""Unit tests for candidate node GPU feasibility filtering."""

from pathlib import Path
import sys
import unittest

APP_DIR = str(Path(__file__).resolve().parents[1] / "app")
if APP_DIR not in sys.path:
    sys.path.insert(0, APP_DIR)

from chrono.filtering import filter_nodes
from chrono.request_parser import parse_extender_request

RESOURCE = "nvidia.com/gpu"


def _pod_with_gpu(gpu: str | None) -> dict:
    reqs = {RESOURCE: gpu} if gpu is not None else {"cpu": "1"}
    return {
        "metadata": {"name": "test-pod"},
        "spec": {"containers": [{"name": "worker", "resources": {"requests": reqs}}]},
    }


class TestFiltering(unittest.TestCase):
    def test_capacity_equal_and_exceeding_eligible_below_rejected(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("2"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "n-eq"}, "status": {"allocatable": {RESOURCE: "2"}}},
                        {"metadata": {"name": "n-gt"}, "status": {"allocatable": {RESOURCE: "4"}}},
                        {"metadata": {"name": "n-lt"}, "status": {"allocatable": {RESOURCE: "1"}}},
                        {"metadata": {"name": "n-none"}, "status": {"allocatable": {"cpu": "8"}}},
                    ]
                },
            }
        )
        result = filter_nodes(req, RESOURCE)
        self.assertEqual(result.node_names, ["n-eq", "n-gt"])
        self.assertIn("n-lt", result.failed_nodes)
        self.assertIn("n-none", result.failed_nodes)

    def test_malformed_node_capacity_rejected_without_breaking_other_nodes(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "n-bad"}, "status": {"allocatable": {RESOURCE: "500m"}}},
                        {"metadata": {"name": "n-good"}, "status": {"allocatable": {RESOURCE: "1"}}},
                    ]
                },
            }
        )
        result = filter_nodes(req, RESOURCE)
        self.assertEqual(result.node_names, ["n-good"])
        self.assertIn("n-bad", result.failed_nodes)

    def test_non_gpu_pod_preserves_all_nodes(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu(None),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "cpu-node"}, "status": {"allocatable": {"cpu": "8"}}},
                        {"metadata": {"name": "gpu-node"}, "status": {"allocatable": {RESOURCE: "4"}}},
                    ]
                },
            }
        )
        result = filter_nodes(req, RESOURCE)
        self.assertEqual(result.node_names, ["cpu-node", "gpu-node"])
        self.assertEqual(result.failed_nodes, {})

    def test_empty_candidate_list_returns_valid_empty_result(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "Nodes": {"items": []},
            }
        )
        result = filter_nodes(req, RESOURCE)
        self.assertEqual(result.node_names, [])
        self.assertEqual(result.failed_nodes, {})

    def test_names_only_preserves_names_with_limitation_flag(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "NodeNames": ["node-b", "node-a"],
            }
        )
        with self.assertLogs("chrono.filtering", level="WARNING"):
            result = filter_nodes(req, RESOURCE)
        self.assertTrue(result.names_only)
        self.assertEqual(result.node_names, ["node-b", "node-a"])
        self.assertEqual(result.failed_nodes, {})

    def test_duplicate_candidates_do_not_create_duplicate_output_and_order_preserved(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "n-3"}, "status": {"allocatable": {RESOURCE: "4"}}},
                        {"metadata": {"name": "n-1"}, "status": {"allocatable": {RESOURCE: "1"}}},
                        {"metadata": {"name": "n-3"}, "status": {"allocatable": {RESOURCE: "4"}}},
                    ]
                },
            }
        )
        result = filter_nodes(req, RESOURCE)
        self.assertEqual(result.node_names, ["n-3", "n-1"])


if __name__ == "__main__":
    unittest.main()

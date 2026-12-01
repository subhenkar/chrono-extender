"""Unit tests for deterministic capacity-binpack scoring."""

from pathlib import Path
import sys
import unittest

APP_DIR = str(Path(__file__).resolve().parents[1] / "app")
if APP_DIR not in sys.path:
    sys.path.insert(0, APP_DIR)

from chrono.request_parser import parse_extender_request
from chrono.scoring import round_half_up_div, score_nodes

RESOURCE = "nvidia.com/gpu"


def _pod_with_gpu(gpu: str | None) -> dict:
    reqs = {RESOURCE: gpu} if gpu is not None else {"cpu": "1"}
    return {
        "metadata": {"name": "score-pod"},
        "spec": {"containers": [{"name": "worker", "resources": {"requests": reqs}}]},
    }


class TestScoring(unittest.TestCase):
    def test_round_half_up_div_exact_midpoint(self) -> None:
        self.assertEqual(round_half_up_div(1, 2), 1)
        self.assertEqual(round_half_up_div(5, 2), 3)
        self.assertEqual(round_half_up_div(10, 4), 3)
        self.assertEqual(round_half_up_div(10, 3), 3)
        self.assertEqual(round_half_up_div(20, 3), 7)

    def test_capacity_binpack_monotonic_and_range(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "gpu-1"}, "status": {"allocatable": {RESOURCE: "1"}}},
                        {"metadata": {"name": "gpu-2"}, "status": {"allocatable": {RESOURCE: "2"}}},
                        {"metadata": {"name": "gpu-4"}, "status": {"allocatable": {RESOURCE: "4"}}},
                    ]
                },
            }
        )
        scores = score_nodes(req, RESOURCE)
        by_host = {s.host: s.score for s in scores}
        self.assertEqual(by_host["gpu-1"], 10)
        self.assertEqual(by_host["gpu-4"], 0)
        self.assertGreater(by_host["gpu-1"], by_host["gpu-2"])
        self.assertGreater(by_host["gpu-2"], by_host["gpu-4"])
        for s in scores:
            self.assertGreaterEqual(s.score, 0)
            self.assertLessEqual(s.score, 10)

    def test_midpoint_rounding_in_score_nodes(self) -> None:
        # Capacities 1, 2, 3, 5: min=1, max=5, span=4.
        # For cap=2: 10*(1)/4 = 2.5 -> round_half_up = 3 -> score = 7.
        # For cap=3: 10*(2)/4 = 5.0 -> round_half_up = 5 -> score = 5.
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "n1"}, "status": {"allocatable": {RESOURCE: "1"}}},
                        {"metadata": {"name": "n2"}, "status": {"allocatable": {RESOURCE: "2"}}},
                        {"metadata": {"name": "n3"}, "status": {"allocatable": {RESOURCE: "3"}}},
                        {"metadata": {"name": "n5"}, "status": {"allocatable": {RESOURCE: "5"}}},
                    ]
                },
            }
        )
        scores = score_nodes(req, RESOURCE)
        self.assertEqual(
            [(s.host, s.score) for s in scores],
            [("n1", 10), ("n2", 7), ("n3", 5), ("n5", 0)],
        )

    def test_equal_capacities_tie_and_preserve_order(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("2"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "n-b"}, "status": {"allocatable": {RESOURCE: "4"}}},
                        {"metadata": {"name": "n-a"}, "status": {"allocatable": {RESOURCE: "4"}}},
                    ]
                },
            }
        )
        scores = score_nodes(req, RESOURCE)
        self.assertEqual([(s.host, s.score) for s in scores], [("n-b", 10), ("n-a", 10)])

    def test_single_candidate_scores_10(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "only"}, "status": {"allocatable": {RESOURCE: "8"}}}
                    ]
                },
            }
        )
        scores = score_nodes(req, RESOURCE)
        self.assertEqual([(s.host, s.score) for s in scores], [("only", 10)])

    def test_non_gpu_pod_yields_neutral_zero(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu(None),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "n1"}, "status": {"allocatable": {RESOURCE: "1"}}},
                        {"metadata": {"name": "n2"}, "status": {"allocatable": {RESOURCE: "4"}}},
                    ]
                },
            }
        )
        scores = score_nodes(req, RESOURCE)
        self.assertEqual([(s.host, s.score) for s in scores], [("n1", 0), ("n2", 0)])

    def test_names_only_yields_neutral_zero(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "NodeNames": ["n1", "n2"],
            }
        )
        with self.assertLogs("chrono.scoring", level="WARNING"):
            scores = score_nodes(req, RESOURCE)
        self.assertEqual([(s.host, s.score) for s in scores], [("n1", 0), ("n2", 0)])

    def test_ineligible_nodes_receive_zero(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("2"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "too-small"}, "status": {"allocatable": {RESOURCE: "1"}}},
                        {"metadata": {"name": "fit-2"}, "status": {"allocatable": {RESOURCE: "2"}}},
                        {"metadata": {"name": "fit-4"}, "status": {"allocatable": {RESOURCE: "4"}}},
                    ]
                },
            }
        )
        scores = score_nodes(req, RESOURCE)
        self.assertEqual(
            [(s.host, s.score) for s in scores],
            [("too-small", 0), ("fit-2", 10), ("fit-4", 0)],
        )

    def test_deterministic_repeated_calls(self) -> None:
        req = parse_extender_request(
            {
                "Pod": _pod_with_gpu("1"),
                "Nodes": {
                    "items": [
                        {"metadata": {"name": "n1"}, "status": {"allocatable": {RESOURCE: "1"}}},
                        {"metadata": {"name": "n2"}, "status": {"allocatable": {RESOURCE: "2"}}},
                        {"metadata": {"name": "n3"}, "status": {"allocatable": {RESOURCE: "4"}}},
                    ]
                },
            }
        )
        first = score_nodes(req, RESOURCE)
        second = score_nodes(req, RESOURCE)
        self.assertEqual(first, second)


if __name__ == "__main__":
    unittest.main()

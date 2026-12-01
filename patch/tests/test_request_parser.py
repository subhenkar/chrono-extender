"""Unit tests for Kubernetes extender request parsing and validation."""

from pathlib import Path
import sys
import unittest

APP_DIR = str(Path(__file__).resolve().parents[1] / "app")
if APP_DIR not in sys.path:
    sys.path.insert(0, APP_DIR)

from chrono.request_parser import RequestValidationError, parse_extender_request


def _valid_pod() -> dict:
    return {
        "metadata": {"name": "gpu-job", "namespace": "default"},
        "spec": {
            "containers": [
                {
                    "name": "worker",
                    "resources": {"requests": {"nvidia.com/gpu": "1"}},
                }
            ]
        },
    }


class TestRequestParser(unittest.TestCase):
    def test_valid_pod_with_nodes_items(self) -> None:
        payload = {
            "Pod": _valid_pod(),
            "Nodes": {
                "items": [
                    {
                        "metadata": {"name": "gpu-worker-1"},
                        "status": {"allocatable": {"nvidia.com/gpu": "4"}},
                    }
                ]
            },
        }
        req = parse_extender_request(payload)
        self.assertFalse(req.names_only)
        self.assertEqual(req.pod.name, "gpu-job")
        self.assertEqual(req.pod.namespace, "default")
        self.assertEqual(len(req.candidates), 1)
        self.assertEqual(req.candidates[0].name, "gpu-worker-1")
        self.assertEqual(req.candidates[0].allocatable, {"nvidia.com/gpu": "4"})
        self.assertEqual(
            req.candidates[0].raw_object,
            payload["Nodes"]["items"][0],
        )

    def test_valid_pod_with_node_names(self) -> None:
        payload = {
            "Pod": _valid_pod(),
            "NodeNames": ["gpu-worker-1", "gpu-worker-2"],
        }
        req = parse_extender_request(payload)
        self.assertTrue(req.names_only)
        self.assertEqual([n.name for n in req.candidates], ["gpu-worker-1", "gpu-worker-2"])
        self.assertIsNone(req.candidates[0].allocatable)

    def test_optional_metadata_absent(self) -> None:
        payload = {
            "Pod": {
                "spec": {
                    "containers": [{"name": "worker"}]
                }
            },
            "NodeNames": ["node-a"],
        }
        req = parse_extender_request(payload)
        self.assertEqual(req.pod.name, "")
        self.assertIsNone(req.pod.namespace)

    def test_non_object_root_rejected(self) -> None:
        for bad in ([], "hello", 123, None):
            with self.assertRaises(RequestValidationError):
                parse_extender_request(bad)

    def test_missing_pod_rejected(self) -> None:
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"NodeNames": ["node-a"]})

    def test_missing_both_candidate_representations_rejected(self) -> None:
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": _valid_pod()})

    def test_nodes_not_object_rejected(self) -> None:
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": _valid_pod(), "Nodes": []})

    def test_nodes_items_not_array_rejected(self) -> None:
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": _valid_pod(), "Nodes": {"items": {}}})

    def test_node_item_not_object_rejected(self) -> None:
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": _valid_pod(), "Nodes": {"items": ["node-1"]}})

    def test_node_metadata_missing_rejected(self) -> None:
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": _valid_pod(), "Nodes": {"items": [{}]}})

    def test_node_name_missing_or_empty_rejected(self) -> None:
        for bad_meta in ({}, {"name": ""}, {"name": "   "}, {"name": 123}):
            with self.assertRaises(RequestValidationError):
                parse_extender_request(
                    {"Pod": _valid_pod(), "Nodes": {"items": [{"metadata": bad_meta}]}}
                )

    def test_duplicate_node_names_deduplicated_preserving_order(self) -> None:
        payload = {
            "Pod": _valid_pod(),
            "Nodes": {
                "items": [
                    {"metadata": {"name": "node-b"}},
                    {"metadata": {"name": "node-a"}},
                    {"metadata": {"name": "node-b"}},
                ]
            },
        }
        req = parse_extender_request(payload)
        self.assertEqual([n.name for n in req.candidates], ["node-b", "node-a"])

    def test_malformed_pod_spec_and_containers_rejected(self) -> None:
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": {}, "NodeNames": ["n1"]})
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": {"spec": "bad"}, "NodeNames": ["n1"]})
        with self.assertRaises(RequestValidationError):
            parse_extender_request({"Pod": {"spec": {}}, "NodeNames": ["n1"]})
        with self.assertRaises(RequestValidationError):
            parse_extender_request(
                {"Pod": {"spec": {"containers": "bad"}}, "NodeNames": ["n1"]}
            )
        with self.assertRaises(RequestValidationError):
            parse_extender_request(
                {
                    "Pod": {"spec": {"containers": [], "initContainers": "bad"}},
                    "NodeNames": ["n1"],
                }
            )


if __name__ == "__main__":
    unittest.main()

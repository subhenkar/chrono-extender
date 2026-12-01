"""End-to-end in-process extender and configuration tests."""

from dataclasses import replace
from http.client import HTTPConnection
import json
from pathlib import Path
import sys
import threading
import unittest
from unittest.mock import patch

APP_DIR = str(Path(__file__).resolve().parents[1] / "app")
if APP_DIR not in sys.path:
    sys.path.insert(0, APP_DIR)

import app as app_entry
from chrono.config import ConfigurationError, load_config
from chrono.http_server import create_server


class TestExtenderEndToEnd(unittest.TestCase):
    def test_config_defaults_and_validation(self) -> None:
        cfg = load_config({})
        self.assertEqual(cfg.host, "0.0.0.0")
        self.assertEqual(cfg.port, 8888)
        self.assertEqual(cfg.gpu_resource_name, "nvidia.com/gpu")
        self.assertEqual(cfg.scoring_policy, "capacity-binpack")
        self.assertEqual(cfg.max_request_bytes, 1048576)
        self.assertEqual(cfg.log_level, "INFO")

        with self.assertRaises(ConfigurationError):
            load_config({"CHRONO_PORT": "70000"})
        with self.assertRaises(ConfigurationError):
            load_config({"CHRONO_GPU_RESOURCE_NAME": "   "})
        with self.assertRaises(ConfigurationError):
            load_config({"CHRONO_SCORING_POLICY": "random"})
        with self.assertRaises(ConfigurationError):
            load_config({"CHRONO_MAX_REQUEST_BYTES": "0"})
        with self.assertRaises(ConfigurationError):
            load_config({"CHRONO_LOG_LEVEL": "VERBOSE"})

    def test_app_main_exits_nonzero_on_invalid_config(self) -> None:
        with patch.dict("os.environ", {"CHRONO_SCORING_POLICY": "unsupported"}):
            rc = app_entry.main()
        self.assertEqual(rc, 1)

    def test_end_to_end_filter_then_prioritize_custom_resource(self) -> None:
        cfg = replace(
            load_config(
                {
                    "CHRONO_HOST": "127.0.0.1",
                    "CHRONO_PORT": "8888",
                    "CHRONO_GPU_RESOURCE_NAME": "example.com/gpu",
                    "CHRONO_LOG_LEVEL": "ERROR",
                }
            ),
            port=0,
        )
        server = create_server(cfg)
        port = server.server_address[1]
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            pod = {
                "metadata": {"name": "train-job", "namespace": "ml"},
                "spec": {
                    "initContainers": [
                        {
                            "name": "prep",
                            "resources": {"requests": {"example.com/gpu": "1"}},
                        }
                    ],
                    "containers": [
                        {
                            "name": "trainer",
                            "resources": {"requests": {"example.com/gpu": "2"}},
                        }
                    ],
                },
            }
            nodes = [
                {"metadata": {"name": "n-1"}, "status": {"allocatable": {"example.com/gpu": "1"}}},
                {"metadata": {"name": "n-2"}, "status": {"allocatable": {"example.com/gpu": "2"}}},
                {"metadata": {"name": "n-8"}, "status": {"allocatable": {"example.com/gpu": "8"}}},
            ]

            conn = HTTPConnection("127.0.0.1", port, timeout=5)
            try:
                conn.request(
                    "POST",
                    "/filter",
                    body=json.dumps({"Pod": pod, "Nodes": {"items": nodes}}).encode("utf-8"),
                    headers={"Content-Type": "application/json"},
                )
                f_resp = json.loads(conn.getresponse().read())
                eligible_nodes = f_resp["nodes"]["items"]
                self.assertEqual(
                    [n["metadata"]["name"] for n in eligible_nodes],
                    ["n-2", "n-8"],
                )
                self.assertIn("n-1", f_resp["failedNodes"])
                conn.request(
                    "POST",
                    "/prioritize",
                    body=json.dumps({"Pod": pod, "Nodes": {"items": eligible_nodes}}).encode("utf-8"),
                    headers={"Content-Type": "application/json"},
                )
                p_resp = json.loads(conn.getresponse().read())
                self.assertEqual(p_resp, [{"host": "n-2", "score": 10}, {"host": "n-8", "score": 0}])
            finally:
                conn.close()
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=5)


if __name__ == "__main__":
    unittest.main()

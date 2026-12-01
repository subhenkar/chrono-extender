"""HTTP server integration tests using an ephemeral local port."""

from concurrent.futures import ThreadPoolExecutor
from http.client import HTTPConnection
import json
from pathlib import Path
import socket
import sys
import threading
import unittest
from unittest.mock import patch

APP_DIR = str(Path(__file__).resolve().parents[1] / "app")
if APP_DIR not in sys.path:
    sys.path.insert(0, APP_DIR)

from chrono.config import ChronoConfig
from chrono.http_server import create_server


def _sample_payload(gpu_req: str = "1", nodes: list[dict] | None = None) -> dict:
    if nodes is None:
        nodes = [
            {"metadata": {"name": "gpu-small"}, "status": {"allocatable": {"nvidia.com/gpu": "1"}}},
            {"metadata": {"name": "gpu-large"}, "status": {"allocatable": {"nvidia.com/gpu": "4"}}},
            {"metadata": {"name": "cpu-only"}, "status": {"allocatable": {"cpu": "8"}}},
        ]
    return {
        "Pod": {
            "metadata": {"name": "gpu-job", "namespace": "default"},
            "spec": {
                "containers": [
                    {
                        "name": "worker",
                        "resources": {"requests": {"nvidia.com/gpu": gpu_req}},
                    }
                ]
            },
        },
        "Nodes": {"items": nodes},
    }


class TestHttpServer(unittest.TestCase):
    def setUp(self) -> None:
        self.config = ChronoConfig(
            host="127.0.0.1",
            port=0,
            max_request_bytes=1024,
            log_level="CRITICAL",
        )
        self.server = create_server(self.config)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)

    def _request(
        self,
        method: str,
        path: str,
        body: bytes | None = None,
        headers: dict[str, str] | None = None,
    ) -> tuple[int, dict[str, str], bytes]:
        conn = HTTPConnection("127.0.0.1", self.port, timeout=5)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            resp = conn.getresponse()
            data = resp.read()
            resp_headers = {k.lower(): v for k, v in resp.getheaders()}
            return resp.status, resp_headers, data
        finally:
            conn.close()

    def test_healthz_readyz_and_root(self) -> None:
        status, headers, data = self._request("GET", "/healthz")
        self.assertEqual(status, 200)
        self.assertEqual(headers["content-type"], "application/json")
        self.assertEqual(json.loads(data), {"status": "ok"})

        status, headers, data = self._request("GET", "/readyz")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data), {"status": "ready"})

        status, _, data = self._request("GET", "/")
        self.assertEqual(status, 200)
        root_json = json.loads(data)
        self.assertEqual(root_json["service"], "chrono")
        self.assertEqual(root_json["policy"], "capacity-binpack")

    def test_filter_valid_and_no_eligible_nodes(self) -> None:
        body = json.dumps(_sample_payload("1")).encode("utf-8")
        status, _, data = self._request(
            "POST", "/filter", body=body, headers={"Content-Type": "application/json"}
        )
        self.assertEqual(status, 200)
        parsed = json.loads(data)
        self.assertEqual(
            [node["metadata"]["name"] for node in parsed["nodes"]["items"]],
            ["gpu-small", "gpu-large"],
        )
        self.assertEqual(parsed["nodes"]["kind"], "NodeList")
        self.assertIn("cpu-only", parsed["failedNodes"])
        self.assertEqual(parsed["error"], "")

        body_none = json.dumps(_sample_payload("8")).encode("utf-8")
        status, _, data = self._request(
            "POST", "/filter", body=body_none, headers={"Content-Type": "application/json"}
        )
        self.assertEqual(status, 200)
        parsed_none = json.loads(data)
        self.assertEqual(parsed_none["nodes"]["items"], [])
        self.assertEqual(len(parsed_none["failedNodes"]), 3)
        self.assertEqual(parsed_none["error"], "")

    def test_prioritize_valid(self) -> None:
        payload = _sample_payload(
            "1",
            nodes=[
                {"metadata": {"name": "gpu-small"}, "status": {"allocatable": {"nvidia.com/gpu": "1"}}},
                {"metadata": {"name": "gpu-large"}, "status": {"allocatable": {"nvidia.com/gpu": "4"}}},
            ],
        )
        status, _, data = self._request(
            "POST",
            "/prioritize",
            body=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        self.assertEqual(status, 200)
        self.assertEqual(
            json.loads(data),
            [{"host": "gpu-small", "score": 10}, {"host": "gpu-large", "score": 0}],
        )

    def test_filter_node_names_only_uses_node_names_contract(self) -> None:
        payload = {
            "Pod": _sample_payload("1")["Pod"],
            "NodeNames": ["gpu-small", "gpu-large"],
        }
        status, _, data = self._request(
            "POST", "/filter", body=json.dumps(payload).encode("utf-8"),
            headers={"Content-Type": "application/json"},
        )
        self.assertEqual(status, 200)
        parsed = json.loads(data)
        self.assertEqual(parsed["nodenames"], ["gpu-small", "gpu-large"])
        self.assertNotIn("nodes", parsed)

    def test_unknown_route_404_and_wrong_method_405(self) -> None:
        status, _, data = self._request("GET", "/unknown")
        self.assertEqual(status, 404)
        self.assertIn("error", json.loads(data))

        status, headers, data = self._request("GET", "/filter")
        self.assertEqual(status, 405)
        self.assertEqual(headers.get("allow"), "POST")
        self.assertIn("error", json.loads(data))

        status, headers, _ = self._request("POST", "/healthz", body=b"{}")
        self.assertEqual(status, 405)
        self.assertEqual(headers.get("allow"), "GET")

    def test_invalid_json_utf8_non_object_and_content_type(self) -> None:
        status, _, _ = self._request(
            "POST", "/filter", body=b"{bad", headers={"Content-Type": "application/json"}
        )
        self.assertEqual(status, 400)

        status, _, _ = self._request(
            "POST", "/filter", body=b"\xff\xfe", headers={"Content-Type": "application/json"}
        )
        self.assertEqual(status, 400)

        status, _, _ = self._request(
            "POST", "/filter", body=b"[1, 2, 3]", headers={"Content-Type": "application/json"}
        )
        self.assertEqual(status, 400)

        status, _, _ = self._request(
            "POST", "/filter", body=b"{}", headers={"Content-Type": "text/plain"}
        )
        self.assertEqual(status, 415)

    def test_missing_and_invalid_content_length_raw_socket(self) -> None:
        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as sock:
            sock.sendall(b"POST /filter HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
            resp = sock.recv(4096)
        self.assertIn(b"400 Bad Request", resp)

        with socket.create_connection(("127.0.0.1", self.port), timeout=5) as sock:
            sock.sendall(
                b"POST /filter HTTP/1.1\r\nHost: localhost\r\n"
                b"Content-Length: abc\r\nConnection: close\r\n\r\n"
            )
            resp = sock.recv(4096)
        self.assertIn(b"400 Bad Request", resp)

    def test_oversized_body_returns_413(self) -> None:
        oversized = b"x" * 2048
        status, _, data = self._request(
            "POST",
            "/filter",
            body=oversized,
            headers={"Content-Type": "application/json"},
        )
        self.assertEqual(status, 413)
        self.assertIn("error", json.loads(data))

    def test_internal_error_returns_generic_500_without_traceback(self) -> None:
        body = json.dumps(_sample_payload("1")).encode("utf-8")
        with patch(
            "chrono.http_server.filter_nodes",
            side_effect=RuntimeError("sensitive internal trace"),
        ):
            status, _, data = self._request(
                "POST",
                "/filter",
                body=body,
                headers={"Content-Type": "application/json"},
            )
        self.assertEqual(status, 500)
        parsed = json.loads(data)
        self.assertEqual(parsed, {"error": "internal server error"})
        self.assertNotIn(b"sensitive internal trace", data)
        self.assertNotIn(b"Traceback", data)

    def test_concurrent_requests_consistent(self) -> None:
        filter_body = json.dumps(_sample_payload("1")).encode("utf-8")

        def run_one(idx: int) -> tuple[int, list[str]]:
            status, _, data = self._request(
                "POST",
                "/filter",
                body=filter_body,
                headers={"Content-Type": "application/json"},
            )
            return status, [
                node["metadata"]["name"]
                for node in json.loads(data)["nodes"]["items"]
            ]

        with ThreadPoolExecutor(max_workers=8) as pool:
            results = list(pool.map(run_one, range(24)))

        for status, names in results:
            self.assertEqual(status, 200)
            self.assertEqual(names, ["gpu-small", "gpu-large"])


if __name__ == "__main__":
    unittest.main()

"""Threaded HTTP server, routing, request limits, and error mapping."""

from __future__ import annotations

from functools import partial
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import logging
import signal
import sys
from typing import Any

from chrono import __version__
from chrono.config import ChronoConfig, SUPPORTED_LOG_LEVELS
from chrono.filtering import filter_nodes
from chrono.gpu import GpuValidationError
from chrono.request_parser import RequestValidationError, parse_extender_request
from chrono.scoring import score_nodes

logger = logging.getLogger(__name__)


class _RequestReadError(Exception):
    """Internal exception mapping HTTP body read failures to status codes."""

    def __init__(self, status: HTTPStatus, message: str) -> None:
        super().__init__(message)
        self.status = status
        self.message = message


def configure_logging(level_name: str) -> None:
    """Configure root logging for Chrono."""
    level = SUPPORTED_LOG_LEVELS.get(level_name.upper(), logging.INFO)
    logging.basicConfig(
        level=level,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
        force=True,
    )


class ThreadingChronoHTTPServer(ThreadingHTTPServer):
    """Concurrent HTTP server for Chrono extender requests."""

    daemon_threads = True
    allow_reuse_address = True

    def __init__(
        self,
        server_address: tuple[str, int],
        RequestHandlerClass: type[BaseHTTPRequestHandler],
        config: ChronoConfig,
    ) -> None:
        self.config = config
        super().__init__(server_address, RequestHandlerClass)


class ChronoRequestHandler(BaseHTTPRequestHandler):
    """HTTP request handler implementing the Chrono extender API."""

    protocol_version = "HTTP/1.1"

    def __init__(
        self,
        request: Any,
        client_address: Any,
        server: ThreadingChronoHTTPServer,
        *,
        config: ChronoConfig,
    ) -> None:
        self.config = config
        super().__init__(request, client_address, server)

    def log_message(self, format: str, *args: Any) -> None:
        """Route BaseHTTPRequestHandler logs through Python logging."""
        logger.debug("http %s - %s", self.address_string(), format % args)

    def _send_json(
        self,
        status: HTTPStatus,
        payload: Any,
        extra_headers: dict[str, str] | None = None,
    ) -> None:
        body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
        self.send_response(int(status))
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        if extra_headers:
            for key, value in extra_headers.items():
                self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def _send_error_json(
        self,
        status: HTTPStatus,
        message: str,
        extra_headers: dict[str, str] | None = None,
    ) -> None:
        self._send_json(status, {"error": message}, extra_headers=extra_headers)

    def _read_json_body(self) -> Any:
        content_type = self.headers.get("Content-Type")
        if content_type is not None:
            media_type = content_type.split(";", 1)[0].strip().lower()
            if media_type != "application/json":
                raise _RequestReadError(
                    HTTPStatus.UNSUPPORTED_MEDIA_TYPE,
                    "unsupported Content-Type; expected application/json",
                )

        raw_length = self.headers.get("Content-Length")
        if raw_length is None:
            raise _RequestReadError(
                HTTPStatus.BAD_REQUEST,
                "missing Content-Length header",
            )

        try:
            content_length = int(raw_length.strip())
        except ValueError as exc:
            raise _RequestReadError(
                HTTPStatus.BAD_REQUEST,
                "invalid Content-Length header",
            ) from exc

        if content_length < 0:
            raise _RequestReadError(
                HTTPStatus.BAD_REQUEST,
                "Content-Length must be non-negative",
            )

        if content_length > self.config.max_request_bytes:
            raise _RequestReadError(
                HTTPStatus.REQUEST_ENTITY_TOO_LARGE,
                "request body exceeds maximum allowed size",
            )

        raw_bytes = self.rfile.read(content_length)
        if len(raw_bytes) != content_length:
            raise _RequestReadError(
                HTTPStatus.BAD_REQUEST,
                "incomplete request body",
            )

        try:
            text = raw_bytes.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise _RequestReadError(
                HTTPStatus.BAD_REQUEST,
                "request body must be valid UTF-8",
            ) from exc

        try:
            return json.loads(text)
        except json.JSONDecodeError as exc:
            raise _RequestReadError(
                HTTPStatus.BAD_REQUEST,
                "malformed JSON payload",
            ) from exc

    def _handle_extender_post(self, route: str) -> None:
        try:
            payload = self._read_json_body()
            extender_req = parse_extender_request(payload)

            if route == "/filter":
                result = filter_nodes(extender_req, self.config.gpu_resource_name)
                # Kubernetes v1.34 only consumes NodeNames when
                # ExtenderConfig.NodeCacheCapable is true. This deployment sets
                # nodeCacheCapable=false so the extender MUST return a NodeList.
                # Preserve the original Node objects so the scheduler retains
                # metadata, labels, taints, capacity and allocatable fields.
                if extender_req.names_only:
                    response = {
                        "nodenames": result.node_names,
                        "failedNodes": result.failed_nodes,
                        "error": "",
                    }
                else:
                    response = {
                        "nodes": {
                            "apiVersion": "v1",
                            "kind": "NodeList",
                            "items": result.node_objects,
                        },
                        "failedNodes": result.failed_nodes,
                        "error": "",
                    }
                self._send_json(HTTPStatus.OK, response)
                logger.debug(
                    "POST /filter status=200 eligible=%d failed=%d",
                    len(result.node_names),
                    len(result.failed_nodes),
                )
                return

            if route == "/prioritize":
                scores = score_nodes(
                    extender_req,
                    self.config.gpu_resource_name,
                    self.config.scoring_policy,
                )
                response = [
                    {"host": item.host, "score": item.score} for item in scores
                ]
                self._send_json(HTTPStatus.OK, response)
                logger.debug(
                    "POST /prioritize status=200 candidates=%d",
                    len(response),
                )
                return

        except _RequestReadError as exc:
            logger.warning("POST %s status=%d reason=%s", route, int(exc.status), exc.message)
            self._send_error_json(exc.status, exc.message)
        except (RequestValidationError, GpuValidationError) as exc:
            logger.warning("POST %s status=400 reason=%s", route, str(exc))
            self._send_error_json(HTTPStatus.BAD_REQUEST, str(exc))
        except Exception:
            logger.exception("Unhandled error handling POST %s", route)
            self._send_error_json(
                HTTPStatus.INTERNAL_SERVER_ERROR,
                "internal server error",
            )

    def _route_path(self) -> str:
        return self.path.split("?", 1)[0]

    def do_GET(self) -> None:
        path = self._route_path()
        if path == "/healthz":
            self._send_json(HTTPStatus.OK, {"status": "ok"})
            return
        if path == "/readyz":
            self._send_json(HTTPStatus.OK, {"status": "ready"})
            return
        if path == "/":
            self._send_json(
                HTTPStatus.OK,
                {
                    "service": "chrono",
                    "version": __version__,
                    "policy": self.config.scoring_policy,
                },
            )
            return
        if path in ("/filter", "/prioritize"):
            logger.warning("GET %s status=405", path)
            self._send_error_json(
                HTTPStatus.METHOD_NOT_ALLOWED,
                "method not allowed",
                extra_headers={"Allow": "POST"},
            )
            return
        logger.warning("GET %s status=404", path)
        self._send_error_json(HTTPStatus.NOT_FOUND, "not found")

    def do_POST(self) -> None:
        path = self._route_path()
        if path in ("/filter", "/prioritize"):
            self._handle_extender_post(path)
            return
        if path in ("/healthz", "/readyz", "/"):
            logger.warning("POST %s status=405", path)
            self._send_error_json(
                HTTPStatus.METHOD_NOT_ALLOWED,
                "method not allowed",
                extra_headers={"Allow": "GET"},
            )
            return
        logger.warning("POST %s status=404", path)
        self._send_error_json(HTTPStatus.NOT_FOUND, "not found")

    def _reject_unsupported_method(self) -> None:
        path = self._route_path()
        if path in ("/healthz", "/readyz", "/"):
            self._send_error_json(
                HTTPStatus.METHOD_NOT_ALLOWED,
                "method not allowed",
                extra_headers={"Allow": "GET"},
            )
            return
        if path in ("/filter", "/prioritize"):
            self._send_error_json(
                HTTPStatus.METHOD_NOT_ALLOWED,
                "method not allowed",
                extra_headers={"Allow": "POST"},
            )
            return
        self._send_error_json(HTTPStatus.NOT_FOUND, "not found")

    def do_PUT(self) -> None:
        self._reject_unsupported_method()

    def do_DELETE(self) -> None:
        self._reject_unsupported_method()

    def do_PATCH(self) -> None:
        self._reject_unsupported_method()

    def do_HEAD(self) -> None:
        self._reject_unsupported_method()

    def do_OPTIONS(self) -> None:
        self._reject_unsupported_method()


def create_server(config: ChronoConfig) -> ThreadingChronoHTTPServer:
    """Create a configured ThreadingChronoHTTPServer instance."""
    handler_factory = partial(ChronoRequestHandler, config=config)
    return ThreadingChronoHTTPServer(
        (config.host, config.port),
        handler_factory,  # type: ignore[arg-type]
        config=config,
    )


def serve(config: ChronoConfig) -> None:
    """Start the Chrono HTTP server and run until interrupted."""
    configure_logging(config.log_level)
    server = create_server(config)
    bound_host, bound_port = server.server_address[:2]

    def _handle_sigterm(signum: int, _frame: Any) -> None:
        logger.info("Received signal %d; shutting down Chrono server.", signum)
        raise SystemExit(0)

    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, _handle_sigterm)

    logger.info(
        "Chrono v%s listening on %s:%d (resource=%s, policy=%s, max_request_bytes=%d, log_level=%s)",
        __version__,
        bound_host,
        bound_port,
        config.gpu_resource_name,
        config.scoring_policy,
        config.max_request_bytes,
        config.log_level,
    )
    try:
        server.serve_forever()
    except (KeyboardInterrupt, SystemExit):
        logger.info("Chrono server stopping.")
    finally:
        server.server_close()
        if sys.stdout:
            sys.stdout.flush()

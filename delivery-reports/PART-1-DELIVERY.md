# CHRONO — PART 1 DELIVERY REPORT

**Document ID:** CHRONO-DELIVERY-P1  
**Date:** 1 December 2026  
**Package Version:** 1.0.0  
**Target Repository Root:** `C:\ENSUC\chrono-extender`  

---

## 1. Part 1 Implementation Summary

Part 1 delivers the self-contained Python scheduling-extender core for Chrono using only the Python standard library (compatible with Python 3.12+ and verified on Python 3.11.2). It replaces the placeholder behavior in `app/app.py` with structured request validation, strict integer GPU quantity parsing, regular/init/sidecar container GPU request accounting, node allocatable GPU feasibility filtering, deterministic `capacity-binpack` scoring, bounded concurrent HTTP handling via `ThreadingHTTPServer`, dedicated `/healthz` and `/readyz` probe endpoints, standard-library unit/integration tests, and the Windows PowerShell verification runner.

---

## 2. Exact File List and Repository Destinations

| Package Path | Repository Destination | Purpose |
| :--- | :--- | :--- |
| `app/app.py` | `C:\ENSUC\chrono-extender\app\app.py` | Executable entry point |
| `app/chrono/__init__.py` | `C:\ENSUC\chrono-extender\app\chrono\__init__.py` | Package marker and `__version__ = "1.0.0"` |
| `app/chrono/config.py` | `C:\ENSUC\chrono-extender\app\chrono\config.py` | Immutable runtime configuration and env validation |
| `app/chrono/quantities.py` | `C:\ENSUC\chrono-extender\app\chrono\quantities.py` | Strict non-negative integer GPU quantity parser |
| `app/chrono/request_parser.py` | `C:\ENSUC\chrono-extender\app\chrono\request_parser.py` | Extender JSON payload parsing and structural validation |
| `app/chrono/gpu.py` | `C:\ENSUC\chrono-extender\app\chrono\gpu.py` | Pod effective GPU request and node capacity extraction |
| `app/chrono/filtering.py` | `C:\ENSUC\chrono-extender\app\chrono\filtering.py` | Candidate node GPU feasibility filter |
| `app/chrono/scoring.py` | `C:\ENSUC\chrono-extender\app\chrono\scoring.py` | Deterministic `capacity-binpack` scoring |
| `app/chrono/http_server.py` | `C:\ENSUC\chrono-extender\app\chrono\http_server.py` | `ThreadingHTTPServer`, routes, limits, and error mapping |
| `tests/test_quantities.py` | `C:\ENSUC\chrono-extender\tests\test_quantities.py` | Quantity parser unit tests |
| `tests/test_request_parser.py` | `C:\ENSUC\chrono-extender\tests\test_request_parser.py` | Request parser unit tests |
| `tests/test_gpu.py` | `C:\ENSUC\chrono-extender\tests\test_gpu.py` | Pod GPU request and node capacity unit tests |
| `tests/test_filtering.py` | `C:\ENSUC\chrono-extender\tests\test_filtering.py` | Filtering policy unit tests |
| `tests/test_scoring.py` | `C:\ENSUC\chrono-extender\tests\test_scoring.py` | Scoring policy and rounding unit tests |
| `tests/test_http_server.py` | `C:\ENSUC\chrono-extender\tests\test_http_server.py` | HTTP routes, limits, error codes, concurrency tests |
| `tests/test_extender.py` | `C:\ENSUC\chrono-extender\tests\test_extender.py` | End-to-end in-process filter/prioritize and config tests |
| `scripts/Test-ChronoPart1.ps1` | `C:\ENSUC\chrono-extender\scripts\Test-ChronoPart1.ps1` | Windows PowerShell Part 1 verification runner |
| `PART-1-DELIVERY.md` | Delivery documentation (outside repo tree) | Part 1 delivery report |
| `SHA256SUMS.txt` | Delivery checksums (outside repo tree) | SHA-256 digests for all delivered files |

---

## 3. Runtime Configuration Variables

Configuration is loaded once at startup in `chrono.config.load_config`:

| Variable | Default | Validation Rule |
| :--- | :--- | :--- |
| `CHRONO_HOST` | `0.0.0.0` | Non-empty, non-whitespace string |
| `CHRONO_PORT` | `8888` | Integer `1..65535` |
| `CHRONO_GPU_RESOURCE_NAME` | `nvidia.com/gpu` | Non-empty, non-whitespace string |
| `CHRONO_SCORING_POLICY` | `capacity-binpack` | Must be `capacity-binpack` |
| `CHRONO_MAX_REQUEST_BYTES` | `1048576` | Integer `1..67108864` (1 byte to 64 MiB) |
| `CHRONO_LOG_LEVEL` | `INFO` | One of `CRITICAL`, `ERROR`, `WARNING`, `INFO`, `DEBUG` |

Invalid configuration causes `app/app.py` to print a concise error to `stderr` and exit with status `1`.

---

## 4. API Routes and Response Behavior

All responses use `Content-Type: application/json`, UTF-8 encoding, and an explicit `Content-Length` header.

- `GET /healthz`: Returns `200` with `{"status":"ok"}`.
- `GET /readyz`: Returns `200` with `{"status":"ready"}`.
- `GET /`: Returns `200` with `{"service":"chrono","version":"1.0.0","policy":"capacity-binpack"}`.
- `POST /filter`: Validates request size/headers/JSON/structure and returns `200` with `{"NodeNames":[...],"FailedNodes":{...},"Error":""}`.
- `POST /prioritize`: Validates request size/headers/JSON/structure and returns `200` with `[{"Host":"...","Score":<0..10>}, ...]`.
- Unknown paths return `404` JSON; wrong HTTP methods on known paths return `405` JSON with an `Allow` header.
- Malformed JSON, invalid UTF-8, non-object JSON, missing/invalid `Content-Length`, structural validation errors, and invalid GPU quantities return `400` JSON.
- Requests exceeding `CHRONO_MAX_REQUEST_BYTES` return `413` JSON; non-`application/json` `Content-Type` returns `415` JSON.
- Unhandled internal exceptions log a server-side traceback and return a generic `500` `{"error":"internal server error"}` without leaking tracebacks.

---

## 5. GPU Request Calculation Semantics

- **Quantity parsing (`chrono.quantities.parse_gpu_quantity`)**: Accepts only non-negative integers and ASCII decimal digit strings (`^[0-9]+$`). Rejects booleans, floats, negative values, fractional strings (`"0.5"`), SI suffixes (`"500m"`), empty strings, and non-numeric values.
- **Container demand (`chrono.gpu.calculate_effective_gpu_request`)**:
  - Uses `resources.requests[resourceName]` if present, or falls back to `resources.limits[resourceName]` when `requests` is absent. Rejects conflicting declarations where `request > limit`.
  - Sums regular `spec.containers` GPU requests (`regular_sum`).
  - Accounts for `spec.initContainers` sequentially: non-restartable init containers contribute `sidecar_sum + init_req` to peak init demand, while restartable init sidecars (`restartPolicy: Always`) accumulate in `sidecar_sum` and remain active during subsequent init containers and regular containers.
  - Effective demand: `max(regular_sum + sidecar_sum, max_init_peak)`.
- **Pod-level resources (`spec.resources`)**: Explicitly rejected with `400` (`GpuValidationError`) rather than silently ignored, because pod-level resource semantics are outside Part 1 scope.

---

## 6. Filter Policy

- Reads `node.status.allocatable[CHRONO_GPU_RESOURCE_NAME]` as total advertised GPU capacity (never computing free GPU capacity from `Node.allocatable`).
- Missing GPU key on a full node object is treated as `0` advertised GPU capacity.
- Malformed node allocatable GPU quantity rejects only that node in `FailedNodes` without failing the entire request.
- For GPU pods (`effective_gpu > 0`), retains nodes with `allocatable >= effective_gpu` in original candidate order and records concise reasons in `FailedNodes` for rejected nodes.
- For non-GPU pods (`effective_gpu == 0`), preserves all candidate nodes without GPU capacity rejection.
- For `NodeNames`-only requests (where `Node.status.allocatable` is absent), preserves candidate names, logs a warning that allocatable capacity could not be verified, and does not claim capacity feasibility was proven.
- Duplicate candidate node names are deduplicated while preserving first-seen order.

---

## 7. Scoring Formula

Under `capacity-binpack`:

- Non-GPU pods (`effective_gpu == 0`), `NodeNames`-only requests, and ineligible nodes receive score `0`.
- Across eligible candidates (`capacity >= effective_gpu`), let `min_capacity` and `max_capacity` be the minimum and maximum advertised GPU capacities:
  - If `max_capacity == min_capacity`: `score = 10`.
  - Otherwise: `score = 10 - round_half_up(10 * (capacity - min_capacity) / (max_capacity - min_capacity))`, implemented using exact integer arithmetic `(2 * numerator + denominator) // (2 * denominator)`.
- Ties receive identical scores and preserve incoming candidate order.

---

## 8. Tests Executed

All 7 test modules (`tests/test_*.py`) were executed in full using Python's standard-library `unittest` runner, plus a live in-environment subprocess HTTP smoke test of `app/app.py` over loopback HTTP.

---

## 9. Exact Test Command and Actual Pass/Fail Totals

Command executed in the staged delivery directory:

```text
python3 -B -m unittest discover -s tests -p "test_*.py" -v
```

Actual output summary:

```text
Ran 59 tests in 6.123s

OK
```

- **Total tests:** 59
- **Passed:** 59
- **Failed:** 0
- **Errors:** 0
- **Skipped:** 0

---

## 10. Smoke Test Output

Live subprocess smoke test executed against `python3 -B app/app.py` on an ephemeral loopback port (`127.0.0.1:54153`):

```text
FILTER: {"NodeNames": ["gpu-small", "gpu-large"], "FailedNodes": {"cpu-only": "insufficient nvidia.com/gpu: advertised 0, requested 1"}, "Error": ""}
PRIORITIZE: [{"Host": "gpu-small", "Score": 10}, {"Host": "gpu-large", "Score": 0}, {"Host": "cpu-only", "Score": 0}]
SERVER_LOG: 2026-12-01 12:31:59,813 INFO chrono.http_server: Chrono v1.0.0 listening on 127.0.0.1:54153 (resource=nvidia.com/gpu, policy=capacity-binpack, max_request_bytes=1048576, log_level=INFO)
2026-12-01 12:31:59,861 INFO chrono.http_server: Received signal 15; shutting down Chrono server.
2026-12-01 12:31:59,861 INFO chrono.http_server: Chrono server stopping.
EXIT_CODE: 0
```

---

## 11. Known Limitations

- Chrono inspects `Node.status.allocatable` (total advertised capacity), not live unallocated GPU capacity; Kubernetes scheduler resource-fit remains authoritative for pod-to-GPU accounting.
- `NodeNames`-only extender payloads lack node capacity metadata; Chrono preserves supplied names and returns neutral `0` scores without claiming GPU feasibility.
- Pod-level `spec.resources` declarations are explicitly rejected with HTTP 400 in Part 1.

---

## 12. Explicit Statement of What Was Not Tested

- **No real Kubernetes scheduler integration was performed in Part 1.** No `kube-scheduler`, `kind` cluster, `kubectl`, Helm chart, or Docker container was built or tested.
- `scripts/Test-ChronoPart1.ps1` was authored to specification for Windows PowerShell 5.1+ / Python 3.12+, but **was not executed on Windows PowerShell** in this Linux build environment; run `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\Test-ChronoPart1.ps1` on the Windows 11 workstation to verify it in the target environment.
- Unit tests ran under Python 3.11.2 in the build environment using Python 3.12-compatible standard-library features; run `python -m unittest discover -s tests -p "test_*.py" -v` on the target Python 3.14.8 workstation during copy-in validation.

---

## 13. Deviations from Specification

None. All module boundaries, configuration variables, API routes, quantity rules, filtering rules, scoring formulas, and test categories match `CHRONO-PART1-DEVELOPER-HANDOVER-v1.md`.

---

## 14. Confirmation Regarding Original Incident Evidence

No files under `incident/evidence/` were accessed, modified, renamed, deleted, or included in this delivery package.

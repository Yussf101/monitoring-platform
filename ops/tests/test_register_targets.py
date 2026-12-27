"""Unit tests for ops/register-targets.py."""

from __future__ import annotations

import importlib.util
import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Self

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "register-targets.py"


def _load_register_module():
    spec = importlib.util.spec_from_file_location("register_targets", SCRIPT_PATH)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class _MockBackendServer:
    """Local stdlib HTTP server mocking /api/health and /api/targets."""

    def __init__(
        self,
        *,
        fail_health_count: int = 0,
        existing_targets: list[dict[str, Any]] | None = None,
    ) -> None:
        self.fail_health_count = fail_health_count
        self.health_calls = 0
        self.existing_targets = list(existing_targets or [])
        self.posted_targets: list[dict[str, Any]] = []
        self._server: ThreadingHTTPServer | None = None
        self._thread: threading.Thread | None = None

    @property
    def base_url(self) -> str:
        assert self._server is not None
        host, port = self._server.server_address
        return f"http://{host}:{port}"

    def __enter__(self) -> Self:
        parent = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, format: str, *args: Any) -> None:
                return

            def do_GET(self) -> None:
                if self.path == "/api/health":
                    parent.health_calls += 1
                    if parent.health_calls <= parent.fail_health_count:
                        self._send_json(503, {"status": "starting"})
                        return
                    self._send_json(
                        200,
                        {"status": "healthy", "service": "Monitoring Platform API"},
                    )
                    return

                if self.path == "/api/targets":
                    self._send_json(200, parent.existing_targets)
                    return

                self._send_json(404, {"detail": "Not found"})

            def do_POST(self) -> None:
                if self.path != "/api/targets":
                    self._send_json(404, {"detail": "Not found"})
                    return
                length = int(self.headers.get("Content-Length", "0"))
                raw = self.rfile.read(length)
                payload = json.loads(raw.decode("utf-8"))
                parent.posted_targets.append(payload)
                created = {"id": len(parent.existing_targets) + 1, **payload}
                parent.existing_targets.append(created)
                self._send_json(201, created)

            def _send_json(self, code: int, payload: Any) -> None:
                body = json.dumps(payload).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self._thread = threading.Thread(
            target=self._server.serve_forever, daemon=True
        )
        self._thread.start()
        return self

    def __exit__(self, *exc_info: object) -> None:
        if self._server is not None:
            self._server.shutdown()
            self._server.server_close()
        if self._thread is not None:
            self._thread.join(timeout=2)


def test_idempotent_registration_skips_existing_ips(tmp_path: Path) -> None:
    mod = _load_register_module()
    targets_file = tmp_path / "targets.json"
    targets_file.write_text(
        json.dumps(
            [
                {
                    "name": "vm-monitoring-core",
                    "ip_address": "10.20.1.10",
                    "port": 9100,
                    "os_type": "linux",
                    "environment": "production",
                    "ssh_user": "azureuser",
                    "is_active": True,
                },
                {
                    "name": "vm-target-01",
                    "ip_address": "10.20.2.11",
                    "port": 9100,
                    "os_type": "linux",
                    "environment": "production",
                    "ssh_user": "azureuser",
                    "is_active": True,
                },
            ]
        ),
        encoding="utf-8",
        newline="\n",
    )

    existing = [{"id": 1, "name": "vm-monitoring-core", "ip_address": "10.20.1.10"}]
    with _MockBackendServer(existing_targets=existing) as mock_srv:
        rc = mod.main(
            [
                "--targets-file",
                str(targets_file),
                "--backend-url",
                mock_srv.base_url,
                "--retries",
                "3",
                "--delay",
                "0.01",
            ]
        )

    assert rc == 0
    assert len(mock_srv.posted_targets) == 1
    assert mock_srv.posted_targets[0]["ip_address"] == "10.20.2.11"
    assert mock_srv.posted_targets[0]["name"] == "vm-target-01"


def test_waits_for_backend_health_before_registering(tmp_path: Path) -> None:
    mod = _load_register_module()
    targets_file = tmp_path / "targets.json"
    targets_file.write_text(
        json.dumps(
            [
                {
                    "name": "vm-target-01",
                    "ip_address": "10.20.2.11",
                    "port": 9100,
                }
            ]
        ),
        encoding="utf-8",
        newline="\n",
    )

    with _MockBackendServer(fail_health_count=2) as mock_srv:
        rc = mod.main(
            [
                "--targets-file",
                str(targets_file),
                "--backend-url",
                mock_srv.base_url,
                "--retries",
                "5",
                "--delay",
                "0.01",
            ]
        )

    assert rc == 0
    assert mock_srv.health_calls == 3
    assert len(mock_srv.posted_targets) == 1
    assert mock_srv.posted_targets[0]["ip_address"] == "10.20.2.11"
    assert mock_srv.posted_targets[0]["os_type"] == "linux"
    assert mock_srv.posted_targets[0]["is_active"] is True


def test_fails_when_backend_never_becomes_healthy(tmp_path: Path) -> None:
    mod = _load_register_module()
    targets_file = tmp_path / "targets.json"
    targets_file.write_text(
        json.dumps([{"name": "vm-target-01", "ip_address": "10.20.2.11"}]),
        encoding="utf-8",
        newline="\n",
    )

    with _MockBackendServer(fail_health_count=10) as mock_srv:
        rc = mod.main(
            [
                "--targets-file",
                str(targets_file),
                "--backend-url",
                mock_srv.base_url,
                "--retries",
                "2",
                "--delay",
                "0.01",
            ]
        )

    assert rc != 0
    assert mock_srv.health_calls == 2
    assert mock_srv.posted_targets == []


def test_supports_wrapped_targets_object_json_format(tmp_path: Path) -> None:
    mod = _load_register_module()
    targets_file = tmp_path / "targets.json"
    targets_file.write_text(
        json.dumps(
            {
                "targets": [
                    {
                        "name": "vm-monitoring-core",
                        "ip_address": "10.20.1.10",
                        "port": 9100,
                        "os_type": "linux",
                        "environment": "production",
                        "ssh_user": "azureuser",
                        "is_active": True,
                    },
                    {
                        "name": "vm-target-01",
                        "ip_address": "10.20.2.11",
                        "port": 9100,
                        "os_type": "linux",
                        "environment": "production",
                        "ssh_user": "azureuser",
                        "is_active": True,
                    },
                ]
            }
        ),
        encoding="utf-8",
        newline="\n",
    )

    existing = [{"id": 1, "name": "vm-monitoring-core", "ip_address": "10.20.1.10"}]
    with _MockBackendServer(existing_targets=existing) as mock_srv:
        rc = mod.main(
            [
                "--targets-file",
                str(targets_file),
                "--backend-url",
                mock_srv.base_url,
                "--retries",
                "3",
                "--delay",
                "0.01",
            ]
        )

    assert rc == 0
    assert len(mock_srv.posted_targets) == 1
    assert mock_srv.posted_targets[0]["ip_address"] == "10.20.2.11"
    assert mock_srv.posted_targets[0]["name"] == "vm-target-01"

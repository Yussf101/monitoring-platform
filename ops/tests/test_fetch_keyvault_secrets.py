"""Unit tests for ops/fetch-keyvault-secrets.py."""

from __future__ import annotations

import importlib.util
import json
import os
import stat
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Self

import pytest

SCRIPT_PATH = Path(__file__).resolve().parents[1] / "fetch-keyvault-secrets.py"


def _load_fetcher_module():
    spec = importlib.util.spec_from_file_location(
        "fetch_keyvault_secrets", SCRIPT_PATH
    )
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class _MockAzureServer:
    """Local stdlib HTTP server mocking Azure IMDS and Key Vault REST APIs."""

    def __init__(
        self,
        *,
        imds_status: int = 200,
        imds_token: str = "mock-imds-token",
        secrets: dict[str, str] | None = None,
    ) -> None:
        self.imds_status = imds_status
        self.imds_token = imds_token
        self.secrets = dict(secrets or {})
        self.imds_requests: list[dict[str, Any]] = []
        self.kv_requests: list[dict[str, Any]] = []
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
                if self.path.startswith("/metadata/identity/oauth2/token"):
                    parent.imds_requests.append(
                        {
                            "path": self.path,
                            "metadata": self.headers.get("Metadata"),
                        }
                    )
                    if parent.imds_status != 200:
                        self._send_json(
                            parent.imds_status, {"error": "imds_failure"}
                        )
                        return
                    if self.headers.get("Metadata") != "true":
                        self._send_json(400, {"error": "missing_metadata_header"})
                        return
                    self._send_json(200, {"access_token": parent.imds_token})
                    return

                if self.path.startswith("/secrets/"):
                    secret_name = self.path.split("/secrets/", 1)[1].split("?", 1)[0]
                    parent.kv_requests.append(
                        {
                            "path": self.path,
                            "secret_name": secret_name,
                            "authorization": self.headers.get("Authorization"),
                        }
                    )
                    expected_auth = f"Bearer {parent.imds_token}"
                    if self.headers.get("Authorization") != expected_auth:
                        self._send_json(401, {"error": "unauthorized"})
                        return
                    if secret_name not in parent.secrets:
                        self._send_json(
                            404,
                            {"error": {"code": "SecretNotFound"}},
                        )
                        return
                    self._send_json(200, {"value": parent.secrets[secret_name]})
                    return

                self._send_json(404, {"error": "unknown_route"})

            def _send_json(self, code: int, payload: dict[str, Any]) -> None:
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


def _parse_env_file(path: Path) -> dict[str, str]:
    raw = path.read_bytes()
    assert b"\r\n" not in raw, "secrets.env must use Unix LF line endings"
    entries: dict[str, str] = {}
    for line in raw.decode("utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        key, value = line.split("=", 1)
        entries[key] = value
    return entries


def _base_required_secrets() -> dict[str, str]:
    return {
        "postgres-user": "mon_usr",
        "postgres-password": "p@ss:w/rd#1%$",
        "grafana-admin-user": "monitoring_admin",
        "grafana-admin-password": "Graf#Pass$99",
        "edge-auth-user": "admin",
        "edge-auth-password-hash": "$2a$14$abc$def123",
    }


def test_builds_url_encoded_dsn_and_preserves_bcrypt_dollar_signs(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    mod = _load_fetcher_module()
    secrets = {
        **_base_required_secrets(),
        "telegram-bot-token": "123456:ABC-DEF",
        "telegram-chat-id": "-100998877",
    }
    out_file = tmp_path / "run" / "secrets.env"

    chmod_calls: list[tuple[str, int]] = []
    replace_calls: list[tuple[str, str]] = []
    real_chmod = os.chmod
    real_replace = os.replace

    def spy_chmod(path: Any, mode: int) -> None:
        chmod_calls.append((str(path), mode))
        real_chmod(path, mode)

    def spy_replace(src: Any, dst: Any) -> None:
        replace_calls.append((str(src), str(dst)))
        real_replace(src, dst)

    monkeypatch.setattr(mod.os, "chmod", spy_chmod)
    monkeypatch.setattr(mod.os, "replace", spy_replace)

    with _MockAzureServer(secrets=secrets) as mock_srv:
        rc = mod.main(
            [
                "--vault",
                "kv-mon-test01",
                "--output",
                str(out_file),
                "--imds-endpoint",
                mock_srv.base_url,
                "--vault-base-url",
                mock_srv.base_url,
            ]
        )

    assert rc == 0
    assert out_file.is_file()

    env_map = _parse_env_file(out_file)
    assert env_map["POSTGRES_USER"] == "mon_usr"
    assert env_map["POSTGRES_PASSWORD"] == "p@ss:w/rd#1%$"
    assert env_map["POSTGRES_DB"] == "monitoring_platform"
    assert env_map["DATABASE_URL"] == (
        "postgresql+asyncpg://mon_usr:p%40ss%3Aw%2Frd%231%25%24"
        "@db:5432/monitoring_platform"
    )
    assert env_map["PIPELINE_DATABASE_URL"] == (
        "postgresql://mon_usr:p%40ss%3Aw%2Frd%231%25%24"
        "@db:5432/monitoring_platform"
    )
    assert env_map["GF_SECURITY_ADMIN_USER"] == "monitoring_admin"
    assert env_map["GF_SECURITY_ADMIN_PASSWORD"] == "Graf#Pass$99"
    assert env_map["EDGE_AUTH_USER"] == "admin"
    assert env_map["EDGE_AUTH_PASSWORD_HASH"] == "$2a$14$abc$def123"
    assert env_map["TELEGRAM_BOT_TOKEN"] == "123456:ABC-DEF"
    assert env_map["TELEGRAM_CHAT_ID"] == "-100998877"

    assert any(mode == 0o600 for _, mode in chmod_calls)
    assert len(replace_calls) == 1
    assert replace_calls[0][1] == str(out_file)
    if os.name != "nt":
        assert stat.S_IMODE(out_file.stat().st_mode) == 0o600


def test_optional_telegram_404_defaults_to_empty(tmp_path: Path) -> None:
    mod = _load_fetcher_module()
    out_file = tmp_path / "secrets.env"

    with _MockAzureServer(secrets=_base_required_secrets()) as mock_srv:
        rc = mod.main(
            [
                "--vault",
                "kv-mon-test02",
                "--output",
                str(out_file),
                "--imds-endpoint",
                mock_srv.base_url,
                "--vault-base-url",
                mock_srv.base_url,
            ]
        )

    assert rc == 0
    env_map = _parse_env_file(out_file)
    assert env_map["TELEGRAM_BOT_TOKEN"] == ""
    assert env_map["TELEGRAM_CHAT_ID"] == ""
    assert env_map["EDGE_AUTH_PASSWORD_HASH"] == "$2a$14$abc$def123"


def test_required_secret_404_fails_without_clobbering_existing_file(
    tmp_path: Path,
) -> None:
    mod = _load_fetcher_module()
    out_file = tmp_path / "secrets.env"
    original_content = "POSTGRES_USER=existing_valid\n"
    out_file.write_text(original_content, encoding="utf-8", newline="\n")

    incomplete = _base_required_secrets()
    del incomplete["postgres-password"]

    with _MockAzureServer(secrets=incomplete) as mock_srv:
        rc = mod.main(
            [
                "--vault",
                "kv-mon-test03",
                "--output",
                str(out_file),
                "--imds-endpoint",
                mock_srv.base_url,
                "--vault-base-url",
                mock_srv.base_url,
            ]
        )

    assert rc != 0
    assert out_file.read_text(encoding="utf-8") == original_content
    leftover_tmps = list(tmp_path.glob(".secrets.*.tmp"))
    assert leftover_tmps == []


def test_imds_http_error_fails_fast_without_clobbering(tmp_path: Path) -> None:
    mod = _load_fetcher_module()
    out_file = tmp_path / "secrets.env"
    original_content = "POSTGRES_USER=existing_valid\n"
    out_file.write_text(original_content, encoding="utf-8", newline="\n")

    with _MockAzureServer(
        imds_status=500, secrets=_base_required_secrets()
    ) as mock_srv:
        rc = mod.main(
            [
                "--vault",
                "kv-mon-test04",
                "--output",
                str(out_file),
                "--imds-endpoint",
                mock_srv.base_url,
                "--vault-base-url",
                mock_srv.base_url,
            ]
        )

    assert rc != 0
    assert out_file.read_text(encoding="utf-8") == original_content


@pytest.mark.parametrize(
    "bad_vault",
    ["ab", "../evil", "bad.vault", "a" * 25, "vault/path", "kv_underscore"],
)
def test_invalid_vault_name_rejected(tmp_path: Path, bad_vault: str) -> None:
    mod = _load_fetcher_module()
    out_file = tmp_path / "secrets.env"

    with pytest.raises(ValueError, match="Invalid Key Vault name"):
        mod.validate_vault_name(bad_vault)

    rc = mod.main(["--vault", bad_vault, "--output", str(out_file)])
    assert rc != 0
    assert not out_file.exists()


def test_reads_key_vault_name_from_platform_env(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    mod = _load_fetcher_module()
    monkeypatch.delenv("KEY_VAULT_NAME", raising=False)
    platform_env = tmp_path / "platform.env"
    platform_env.write_text(
        "# Platform config\nKEY_VAULT_NAME=kv-from-env01\nSITE_ADDRESS=ex.com\n",
        encoding="utf-8",
        newline="\n",
    )
    out_file = tmp_path / "secrets.env"

    with _MockAzureServer(secrets=_base_required_secrets()) as mock_srv:
        rc = mod.main(
            [
                "--platform-env",
                str(platform_env),
                "--output",
                str(out_file),
                "--imds-endpoint",
                mock_srv.base_url,
                "--vault-base-url",
                mock_srv.base_url,
            ]
        )

    assert rc == 0
    assert out_file.is_file()

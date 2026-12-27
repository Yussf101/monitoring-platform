#!/usr/bin/env python3
"""Fetch runtime secrets from Azure Key Vault via IMDS into an atomic 0600 env file.

Standard-library only so the Core Monitoring VM requires zero third-party pip
packages on the host OS.
"""

from __future__ import annotations

import argparse
import http.client
import json
import os
import re
import ssl
import sys
import tempfile
import urllib.parse
from pathlib import Path
from typing import Any

VAULT_NAME_RE = re.compile(r"^[a-zA-Z0-9-]{3,24}$")
IMDS_TOKEN_PATH = (
    "/metadata/identity/oauth2/token"
    "?api-version=2018-02-01&resource=https%3A%2F%2Fvault.azure.net"
)
KEYVAULT_API_VERSION = "7.4"

REQUIRED_SECRETS: tuple[str, ...] = (
    "postgres-user",
    "postgres-password",
    "grafana-admin-user",
    "grafana-admin-password",
    "edge-auth-user",
    "edge-auth-password-hash",
)
OPTIONAL_SECRETS: tuple[str, ...] = (
    "telegram-bot-token",
    "telegram-chat-id",
)


class SecretFetchError(RuntimeError):
    """Raised when IMDS authentication or Key Vault secret retrieval fails."""


def validate_vault_name(vault_name: str) -> str:
    """Validate Azure Key Vault name against ^[a-zA-Z0-9-]{3,24}$."""
    if not vault_name or not VAULT_NAME_RE.fullmatch(vault_name):
        raise ValueError(
            "Invalid Key Vault name: must match ^[a-zA-Z0-9-]{3,24}$"
        )
    return vault_name


def parse_env_file(path: Path) -> dict[str, str]:
    """Safely parse KEY=VALUE lines from an env file without shell expansion."""
    values: dict[str, str] = {}
    if not path.is_file():
        return values
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
            value = value[1:-1]
        values[key] = value
    return values


def _http_get_json(
    url: str, headers: dict[str, str], timeout: float
) -> tuple[int, dict[str, Any]]:
    """Perform an explicit HTTP/HTTPS GET and return (status_code, json_body)."""
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme not in {"http", "https"} or not parsed.hostname:
        raise ValueError(f"Unsupported URL scheme or missing host: {parsed.scheme}")

    path = parsed.path or "/"
    if parsed.query:
        path = f"{path}?{parsed.query}"

    conn: http.client.HTTPConnection
    if parsed.scheme == "https":
        context = ssl.create_default_context()
        conn = http.client.HTTPSConnection(
            parsed.hostname,
            parsed.port or 443,
            timeout=timeout,
            context=context,
        )
    else:
        conn = http.client.HTTPConnection(
            parsed.hostname,
            parsed.port or 80,
            timeout=timeout,
        )

    try:
        conn.request("GET", path, headers=headers)
        resp = conn.getresponse()
        raw_body = resp.read()
        status = resp.status
    except (OSError, http.client.HTTPException) as exc:
        raise SecretFetchError(
            f"HTTP request failed for {parsed.scheme}://{parsed.netloc}{parsed.path}: "
            f"{exc}"
        ) from exc
    finally:
        conn.close()

    if not raw_body:
        return status, {}
    try:
        data = json.loads(raw_body.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        raise SecretFetchError(
            f"Invalid JSON response (HTTP {status}) from {parsed.netloc}"
        ) from exc
    if not isinstance(data, dict):
        raise SecretFetchError(
            f"Unexpected JSON payload type from {parsed.netloc}"
        )
    return status, data


def fetch_imds_token(imds_endpoint: str, timeout: float) -> str:
    """Obtain an Azure Key Vault OAuth2 access token from Azure IMDS."""
    token_url = f"{imds_endpoint.rstrip('/')}{IMDS_TOKEN_PATH}"
    status, data = _http_get_json(token_url, {"Metadata": "true"}, timeout=timeout)
    if status != 200:
        raise SecretFetchError(f"IMDS token request failed with HTTP {status}")
    token = data.get("access_token")
    if not isinstance(token, str) or not token:
        raise SecretFetchError("IMDS response missing non-empty access_token")
    return token


def fetch_keyvault_secret(
    vault_base_url: str,
    access_token: str,
    secret_name: str,
    *,
    required: bool,
    timeout: float,
) -> str:
    """Fetch a single secret value from Key Vault; optional secrets allow HTTP 404."""
    encoded_name = urllib.parse.quote(secret_name, safe="")
    secret_url = (
        f"{vault_base_url.rstrip('/')}/secrets/{encoded_name}"
        f"?api-version={KEYVAULT_API_VERSION}"
    )
    status, data = _http_get_json(
        secret_url,
        {"Authorization": f"Bearer {access_token}"},
        timeout=timeout,
    )
    if status == 404 and not required:
        return ""
    if status != 200:
        raise SecretFetchError(
            f"Key Vault failed fetching '{secret_name}' with HTTP {status}"
        )
    value = data.get("value")
    if not isinstance(value, str):
        raise SecretFetchError(
            f"Key Vault secret '{secret_name}' returned non-string value"
        )
    if required and value == "":
        raise SecretFetchError(
            f"Required Key Vault secret '{secret_name}' is empty"
        )
    return value


def render_secrets_env(
    secrets: dict[str, str],
    *,
    db_name: str = "monitoring_platform",
    db_host: str = "db",
    db_port: int = 5432,
) -> str:
    """Render Docker Compose env_file content with URL-encoded DSNs and raw bcrypt."""
    for key, val in secrets.items():
        if "\n" in val or "\r" in val:
            raise ValueError(
                f"Secret '{key}' contains forbidden newline characters"
            )

    pg_user = secrets["postgres-user"]
    pg_password = secrets["postgres-password"]
    encoded_user = urllib.parse.quote(pg_user, safe="")
    encoded_password = urllib.parse.quote(pg_password, safe="")

    database_url = (
        f"postgresql+asyncpg://{encoded_user}:{encoded_password}"
        f"@{db_host}:{db_port}/{db_name}"
    )
    pipeline_database_url = (
        f"postgresql://{encoded_user}:{encoded_password}"
        f"@{db_host}:{db_port}/{db_name}"
    )

    # Docker Compose env_file injects values literally without shell/YAML expansion,
    # so EDGE_AUTH_PASSWORD_HASH ($2a$14$...) must remain unquoted and unescaped.
    lines = [
        f"POSTGRES_USER={pg_user}",
        f"POSTGRES_PASSWORD={pg_password}",
        f"POSTGRES_DB={db_name}",
        f"DATABASE_URL={database_url}",
        f"PIPELINE_DATABASE_URL={pipeline_database_url}",
        f"GF_SECURITY_ADMIN_USER={secrets['grafana-admin-user']}",
        f"GF_SECURITY_ADMIN_PASSWORD={secrets['grafana-admin-password']}",
        f"EDGE_AUTH_USER={secrets['edge-auth-user']}",
        f"EDGE_AUTH_PASSWORD_HASH={secrets['edge-auth-password-hash']}",
        f"TELEGRAM_BOT_TOKEN={secrets.get('telegram-bot-token', '')}",
        f"TELEGRAM_CHAT_ID={secrets.get('telegram-chat-id', '')}",
    ]
    return "\n".join(lines) + "\n"


def write_atomic_secrets(output_path: Path, content: str) -> None:
    """Atomically write content to output_path with 0600 permissions."""
    parent = output_path.parent
    os.makedirs(parent, mode=0o700, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(
        prefix=".secrets.", suffix=".tmp", dir=str(parent)
    )
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(content.encode("utf-8"))
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp_path, 0o600)
        os.replace(tmp_path, str(output_path))
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def fetch_and_write_secrets(
    *,
    vault_name: str,
    output_path: Path,
    imds_endpoint: str = "http://169.254.169.254",
    vault_base_url: str | None = None,
    db_name: str = "monitoring_platform",
    db_host: str = "db",
    db_port: int = 5432,
    timeout: float = 10.0,
) -> None:
    """Fetch all required/optional Key Vault secrets and write output_path atomically."""
    validated_vault = validate_vault_name(vault_name)
    resolved_vault_url = (
        vault_base_url
        if vault_base_url
        else f"https://{validated_vault}.vault.azure.net"
    )
    access_token = fetch_imds_token(imds_endpoint, timeout=timeout)

    fetched: dict[str, str] = {}
    for secret_name in REQUIRED_SECRETS:
        fetched[secret_name] = fetch_keyvault_secret(
            resolved_vault_url,
            access_token,
            secret_name,
            required=True,
            timeout=timeout,
        )
    for secret_name in OPTIONAL_SECRETS:
        fetched[secret_name] = fetch_keyvault_secret(
            resolved_vault_url,
            access_token,
            secret_name,
            required=False,
            timeout=timeout,
        )

    rendered = render_secrets_env(
        fetched, db_name=db_name, db_host=db_host, db_port=db_port
    )
    write_atomic_secrets(output_path, rendered)


def _resolve_vault_name(cli_vault: str | None, platform_env_path: Path) -> str:
    if cli_vault:
        return cli_vault.strip()
    env_vault = os.environ.get("KEY_VAULT_NAME", "").strip()
    if env_vault:
        return env_vault
    platform_vars = parse_env_file(platform_env_path)
    return platform_vars.get("KEY_VAULT_NAME", "").strip()


def _build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Fetch Azure Key Vault secrets via IMDS into an atomic 0600 file."
    )
    parser.add_argument(
        "--vault",
        default=None,
        help="Azure Key Vault name (overrides KEY_VAULT_NAME env and platform.env).",
    )
    parser.add_argument(
        "--platform-env",
        default=os.environ.get("PLATFORM_ENV", "/etc/monitoring/platform.env"),
        help="Path to platform.env containing KEY_VAULT_NAME.",
    )
    parser.add_argument(
        "--output",
        default=os.environ.get("SECRETS_OUT_PATH", "/run/monitoring/secrets.env"),
        help="Destination path for atomic 0600 secrets.env file.",
    )
    parser.add_argument(
        "--db-name",
        default=os.environ.get("POSTGRES_DB", "monitoring_platform"),
        help="PostgreSQL database name.",
    )
    parser.add_argument(
        "--db-host",
        default=os.environ.get("POSTGRES_HOST", "db"),
        help="PostgreSQL host name.",
    )
    parser.add_argument(
        "--db-port",
        type=int,
        default=int(os.environ.get("POSTGRES_PORT", "5432")),
        help="PostgreSQL port.",
    )
    parser.add_argument(
        "--imds-endpoint",
        default=os.environ.get("IMDS_ENDPOINT", "http://169.254.169.254"),
        help="Azure IMDS base URL.",
    )
    parser.add_argument(
        "--vault-base-url",
        default=None,
        help="Optional Key Vault base URL override for local/unit testing.",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=10.0,
        help="HTTP timeout in seconds.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint returning 0 on success or 1 on error."""
    args = _build_arg_parser().parse_args(argv)
    try:
        vault_name = _resolve_vault_name(args.vault, Path(args.platform_env))
        fetch_and_write_secrets(
            vault_name=vault_name,
            output_path=Path(args.output),
            imds_endpoint=args.imds_endpoint,
            vault_base_url=args.vault_base_url,
            db_name=args.db_name,
            db_host=args.db_host,
            db_port=args.db_port,
            timeout=args.timeout,
        )
    except (ValueError, SecretFetchError, OSError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(
        f"Fetched Key Vault secrets from '{vault_name}' into '{args.output}'."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

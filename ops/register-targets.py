#!/usr/bin/env python3
"""Idempotently register monitoring targets against the backend REST API.

Standard-library only so it executes directly inside the hardened backend image
or on the Core VM host without installing extra packages.
"""

from __future__ import annotations

import argparse
import http.client
import json
import os
import ssl
import sys
import time
import urllib.parse
from pathlib import Path
from typing import Any


class RegistrationError(RuntimeError):
    """Raised when backend health checks or target API requests fail."""


def _http_request_json(
    method: str,
    url: str,
    *,
    payload: dict[str, Any] | None = None,
    timeout: float = 5.0,
) -> tuple[int, Any]:
    """Perform an explicit HTTP/HTTPS request and return (status_code, json_body)."""
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme not in {"http", "https"} or not parsed.hostname:
        raise ValueError(f"Unsupported URL scheme or missing host: {url}")

    path = parsed.path or "/"
    if parsed.query:
        path = f"{path}?{parsed.query}"

    conn: http.client.HTTPConnection
    if parsed.scheme == "https":
        conn = http.client.HTTPSConnection(
            parsed.hostname,
            parsed.port or 443,
            timeout=timeout,
            context=ssl.create_default_context(),
        )
    else:
        conn = http.client.HTTPConnection(
            parsed.hostname,
            parsed.port or 80,
            timeout=timeout,
        )

    headers: dict[str, str] = {"Accept": "application/json"}
    body_bytes: bytes | None = None
    if payload is not None:
        body_bytes = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = str(len(body_bytes))

    try:
        conn.request(method, path, body=body_bytes, headers=headers)
        resp = conn.getresponse()
        raw = resp.read()
        status = resp.status
    except (OSError, http.client.HTTPException) as exc:
        raise RegistrationError(
            f"HTTP {method} {parsed.path} failed: {exc}"
        ) from exc
    finally:
        conn.close()

    if not raw:
        return status, None
    try:
        return status, json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return status, raw.decode("utf-8", errors="replace")


def wait_for_health(
    backend_url: str, *, retries: int, delay: float, timeout: float
) -> None:
    """Poll GET /api/health until HTTP 200 or retries are exhausted."""
    health_url = f"{backend_url.rstrip('/')}/api/health"
    attempts = max(1, retries)
    last_error = "unknown error"

    for attempt in range(1, attempts + 1):
        try:
            status, _ = _http_request_json("GET", health_url, timeout=timeout)
            if status == 200:
                return
            last_error = f"HTTP {status}"
        except RegistrationError as exc:
            last_error = str(exc)

        if attempt < attempts and delay > 0:
            time.sleep(delay)

    raise RegistrationError(
        f"Backend health check at {health_url} did not return 200 after "
        f"{attempts} attempts (last error: {last_error})"
    )


def load_targets_file(targets_path: Path) -> list[dict[str, Any]]:
    """Load and normalize target entries from a JSON file."""
    if not targets_path.is_file():
        raise RegistrationError(f"Targets file not found: {targets_path}")

    raw_data = json.loads(targets_path.read_text(encoding="utf-8"))
    if isinstance(raw_data, dict) and isinstance(raw_data.get("targets"), list):
        items = raw_data["targets"]
    elif isinstance(raw_data, list):
        items = raw_data
    else:
        raise RegistrationError(
            "Targets file must contain a JSON list or {'targets': [...]}"
        )

    normalized: list[dict[str, Any]] = []
    for index, entry in enumerate(items):
        if not isinstance(entry, dict):
            raise RegistrationError(f"Target entry #{index} must be a JSON object")
        name = entry.get("name")
        ip_address = entry.get("ip_address")
        if not isinstance(name, str) or not name.strip():
            raise RegistrationError(f"Target entry #{index} missing valid 'name'")
        if not isinstance(ip_address, str) or not ip_address.strip():
            raise RegistrationError(
                f"Target entry #{index} missing valid 'ip_address'"
            )
        normalized.append(
            {
                "name": name.strip(),
                "ip_address": ip_address.strip(),
                "port": int(entry.get("port", 9100)),
                "os_type": str(entry.get("os_type", "linux")),
                "environment": str(entry.get("environment", "production")),
                "ssh_user": str(entry.get("ssh_user", "azureuser")),
                "is_active": bool(entry.get("is_active", True)),
            }
        )
    return normalized


def register_missing_targets(
    *,
    targets_file: Path,
    backend_url: str,
    retries: int = 30,
    delay: float = 2.0,
    timeout: float = 5.0,
) -> tuple[int, int]:
    """Wait for backend health and POST targets whose ip_address is not yet present."""
    targets = load_targets_file(targets_file)
    wait_for_health(backend_url, retries=retries, delay=delay, timeout=timeout)

    targets_url = f"{backend_url.rstrip('/')}/api/targets"
    status, existing_payload = _http_request_json(
        "GET", targets_url, timeout=timeout
    )
    if status != 200 or not isinstance(existing_payload, list):
        raise RegistrationError(
            f"GET {targets_url} failed with HTTP {status}"
        )

    existing_ips = {
        item["ip_address"]
        for item in existing_payload
        if isinstance(item, dict) and isinstance(item.get("ip_address"), str)
    }

    created_count = 0
    skipped_count = 0
    for target in targets:
        ip = target["ip_address"]
        if ip in existing_ips:
            skipped_count += 1
            print(f"Skipping existing target {target['name']} ({ip}).")
            continue

        post_status, _ = _http_request_json(
            "POST", targets_url, payload=target, timeout=timeout
        )
        if post_status not in {200, 201}:
            raise RegistrationError(
                f"POST {targets_url} for {ip} failed with HTTP {post_status}"
            )
        existing_ips.add(ip)
        created_count += 1
        print(f"Registered target {target['name']} ({ip}:{target['port']}).")

    return created_count, skipped_count


def _build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Idempotently register monitoring targets with the backend API."
    )
    parser.add_argument(
        "--targets-file",
        default=os.environ.get("TARGETS_FILE", "/etc/monitoring/targets.json"),
        help="Path to JSON file listing targets to register.",
    )
    parser.add_argument(
        "--backend-url",
        default=os.environ.get("BACKEND_URL", "http://backend:8000"),
        help="Monitoring backend base URL.",
    )
    parser.add_argument(
        "--retries",
        type=int,
        default=int(os.environ.get("REGISTER_RETRIES", "30")),
        help="Max health-check retries before failing.",
    )
    parser.add_argument(
        "--delay",
        type=float,
        default=float(os.environ.get("REGISTER_DELAY", "2.0")),
        help="Delay in seconds between health-check retries.",
    )
    parser.add_argument(
        "--timeout",
        type=float,
        default=5.0,
        help="Per-request HTTP timeout in seconds.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint returning 0 on success or 1 on failure."""
    args = _build_arg_parser().parse_args(argv)
    try:
        created, skipped = register_missing_targets(
            targets_file=Path(args.targets_file),
            backend_url=args.backend_url,
            retries=args.retries,
            delay=args.delay,
            timeout=args.timeout,
        )
    except (ValueError, RegistrationError, json.JSONDecodeError, OSError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print(
        f"Target registration complete: {created} created, {skipped} skipped."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

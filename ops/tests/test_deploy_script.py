"""End-to-end behavioral tests for ops/deploy.sh (happy path & dual rollback)."""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

OPS_DIR = Path(__file__).resolve().parents[1]
DEPLOY_SCRIPT = OPS_DIR / "deploy.sh"

PREV_SHA = "1111111aaaaaaa1111111aaaaaaa1111111aaaaa"
PREV_TAG = "sha-1111111"
NEW_SHA = "2222222bbbbbbb2222222bbbbbbb2222222bbbbb"
NEW_TAG = "sha-2222222"


def _write_lf(path: Path, content: str, executable: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content.encode("utf-8"))
    if executable and os.name != "nt":
        path.chmod(0o755)


def _create_deploy_fixture(
    tmp_path: Path,
    *,
    webhook_status: str = "403",
    discovery_status: str = "403",
    health_edge_status: str = "401",
    fail_first_health_curl: bool = False,
    backend_health_exit: int = 0,
    db_health_status: str = "healthy",
) -> dict[str, Path]:
    """Create isolated fake app dir, env files, and stub binaries (zero real git)."""
    state_dir = tmp_path / "state"
    bin_dir = tmp_path / "bin"
    app_dir = tmp_path / "app"
    etc_dir = tmp_path / "etc"
    run_dir = tmp_path / "run"

    for d in (state_dir, bin_dir, app_dir, etc_dir, run_dir):
        d.mkdir(parents=True, exist_ok=True)

    git_head_file = state_dir / "git_head"
    calls_log = state_dir / "calls.log"
    _write_lf(git_head_file, f"{PREV_SHA}\n")
    _write_lf(calls_log, "")

    platform_env = etc_dir / "platform.env"
    _write_lf(
        platform_env,
        "\n".join(
            [
                "KEY_VAULT_NAME=kv-mon-test01",
                "SITE_ADDRESS=monitor.westeurope.cloudapp.azure.com",
                "BACKUP_STORAGE_ACCOUNT=stmonbackup01",
                "BACKUP_CONTAINER=pg-backups",
                "IMAGE_REPO=ghcr.io/youssef-fatimi/monitoring-platform-v2",
                f"IMAGE_TAG={PREV_TAG}",
            ]
        )
        + "\n",
    )

    prev_release_file = run_dir / "previous-release.env"
    compose_file = app_dir / "docker-compose.prod.yml"
    _write_lf(compose_file, "services: {}\n")
    secrets_fetcher = app_dir / "fetch-keyvault-secrets.py"
    _write_lf(secrets_fetcher, "# stub fetcher path\n")

    # Stub git binary (operates strictly on STATE_DIR/git_head)
    _write_lf(
        bin_dir / "git",
        """#!/usr/bin/env bash
set -euo pipefail
echo "git $*" >> "$STUB_STATE_DIR/calls.log"
if [[ "${1:-}" == "-C" ]]; then
  shift 2
fi
cmd="${1:-}"
shift || true
case "$cmd" in
  rev-parse)
    cat "$STUB_STATE_DIR/git_head"
    ;;
  fetch)
    exit 0
    ;;
  checkout)
    target="${@: -1}"
    printf '%s\\n' "$target" > "$STUB_STATE_DIR/git_head"
    ;;
  *)
    echo "unexpected git command: $cmd" >&2
    exit 2
    ;;
esac
""",
        executable=True,
    )

    # Stub python3 binary (intercepts secrets fetcher invocation)
    _write_lf(
        bin_dir / "python3",
        """#!/usr/bin/env bash
set -euo pipefail
echo "python3 $*" >> "$STUB_STATE_DIR/calls.log"
exit 0
""",
        executable=True,
    )

    # Stub docker binary (compose pull/up, inspect db health, exec service checks)
    _write_lf(
        bin_dir / "docker",
        f"""#!/usr/bin/env bash
set -euo pipefail
echo "docker $*" >> "$STUB_STATE_DIR/calls.log"
sub="${{1:-}}"
case "$sub" in
  compose)
    exit 0
    ;;
  inspect)
    printf '%s\\n' "{db_health_status}"
    exit 0
    ;;
  exec)
    container="${{2:-}}"
    case "$container" in
      monitoring-backend)
        exit {backend_health_exit}
        ;;
      monitoring-prometheus)
        echo "Prometheus Server is Ready."
        exit 0
        ;;
      monitoring-grafana)
        echo '{{"database":"ok"}}'
        exit 0
        ;;
      *)
        exit 0
        ;;
    esac
    ;;
  *)
    exit 0
    ;;
esac
""",
        executable=True,
    )

    # Stub curl binary (emits configured HTTP status codes for Caddy edge probes)
    fail_first_flag = "1" if fail_first_health_curl else "0"
    _write_lf(
        bin_dir / "curl",
        f"""#!/usr/bin/env bash
set -euo pipefail
echo "curl $*" >> "$STUB_STATE_DIR/calls.log"
url="${{@: -1}}"
case "$url" in
  */api/health)
    count_file="$STUB_STATE_DIR/curl_health_attempts"
    count=0
    if [[ -f "$count_file" ]]; then
      count="$(cat "$count_file")"
    fi
    count=$((count + 1))
    printf '%s' "$count" > "$count_file"
    if [[ "{fail_first_flag}" == "1" && "$count" -eq 1 ]]; then
      printf '%s' "000"
      exit 7
    fi
    printf '%s' "{health_edge_status}"
    ;;
  */api/alerts/webhook)
    printf '%s' "{webhook_status}"
    ;;
  */api/discovery)
    printf '%s' "{discovery_status}"
    ;;
  *)
    printf '%s' "404"
    ;;
esac
""",
        executable=True,
    )

    return {
        "root": tmp_path,
        "state_dir": state_dir,
        "git_head": git_head_file,
        "calls_log": calls_log,
        "bin_dir": bin_dir,
        "app_dir": app_dir,
        "platform_env": platform_env,
        "prev_release_file": prev_release_file,
        "compose_file": compose_file,
        "secrets_fetcher": secrets_fetcher,
    }


def _pick_docker_bash_image(docker_bin: str) -> str | None:
    """Return a locally cached Linux image containing /bin/bash if Docker is up."""
    candidates = (
        "python:3.12-slim",
        "bash:5.2-alpine3.21",
        "monitoring-platform-v2-backend:latest",
        "postgres:16",
    )
    probe = subprocess.run(
        [docker_bin, "info", "--format", "{{.ServerVersion}}"],
        capture_output=True,
        text=True,
        check=False,
    )
    if probe.returncode != 0:
        return None
    for image in candidates:
        inspect = subprocess.run(
            [docker_bin, "image", "inspect", image],
            capture_output=True,
            text=True,
            check=False,
        )
        if inspect.returncode == 0:
            return image
    return None


def _to_wsl_path(path: Path) -> str:
    resolved = path.resolve()
    drive = resolved.drive.rstrip(":").lower()
    tail = resolved.as_posix().split(":", 1)[1].lstrip("/")
    return f"/mnt/{drive}/{tail}"


def _run_deploy(
    fixture: dict[str, Path], commit_sha: str, image_tag: str
) -> subprocess.CompletedProcess[str]:
    assert DEPLOY_SCRIPT.is_file(), f"Missing script: {DEPLOY_SCRIPT}"

    if os.name == "posix":
        env = {
            "PATH": (
                f"{fixture['bin_dir']}:/usr/local/sbin:/usr/local/bin:"
                "/usr/sbin:/usr/bin:/sbin:/bin"
            ),
            "STUB_STATE_DIR": str(fixture["state_dir"]),
            "APP_DIR": str(fixture["app_dir"]),
            "PLATFORM_ENV": str(fixture["platform_env"]),
            "PREV_RELEASE_FILE": str(fixture["prev_release_file"]),
            "SECRETS_FETCHER": str(fixture["secrets_fetcher"]),
            "COMPOSE_FILE": str(fixture["compose_file"]),
            "SITE_ADDRESS_OVERRIDE": "monitor.westeurope.cloudapp.azure.com",
            "HEALTH_RETRIES": "2",
            "HEALTH_DELAY": "0",
        }
        return subprocess.run(
            ["/bin/bash", str(DEPLOY_SCRIPT), commit_sha, image_tag],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )

    docker_bin = shutil.which("docker")
    docker_image = (
        _pick_docker_bash_image(docker_bin) if docker_bin is not None else None
    )
    if docker_bin is not None and docker_image is not None:
        sim_root = str(fixture["root"].resolve())
        ops_root = str(OPS_DIR.resolve())
        container_cmd = (
            'mkdir -p "$HOME/stubbin" '
            '&& cp /sim/bin/* "$HOME/stubbin/" '
            '&& chmod +x "$HOME/stubbin/"* '
            '&& export PATH="$HOME/stubbin:$PATH" '
            '&& exec /bin/bash /ops/deploy.sh "$1" "$2"'
        )
        return subprocess.run(
            [
                docker_bin,
                "run",
                "--rm",
                "-v",
                f"{sim_root}:/sim",
                "-v",
                f"{ops_root}:/ops:ro",
                "-e",
                "STUB_STATE_DIR=/sim/state",
                "-e",
                "APP_DIR=/sim/app",
                "-e",
                "PLATFORM_ENV=/sim/etc/platform.env",
                "-e",
                "PREV_RELEASE_FILE=/sim/run/previous-release.env",
                "-e",
                "SECRETS_FETCHER=/sim/app/fetch-keyvault-secrets.py",
                "-e",
                "COMPOSE_FILE=/sim/app/docker-compose.prod.yml",
                "-e",
                "SITE_ADDRESS_OVERRIDE=monitor.westeurope.cloudapp.azure.com",
                "-e",
                "HEALTH_RETRIES=2",
                "-e",
                "HEALTH_DELAY=0",
                "--entrypoint",
                "/bin/bash",
                docker_image,
                "-c",
                container_cmd,
                "_",
                commit_sha,
                image_tag,
            ],
            capture_output=True,
            text=True,
            check=False,
        )

    wsl_bin = shutil.which("wsl")
    if wsl_bin is not None:
        runner = fixture["root"] / "run_wsl.sh"
        _write_lf(
            runner,
            """#!/usr/bin/env bash
set -euo pipefail
sim_root="$1"
deploy_script="$2"
commit_sha="$3"
image_tag="$4"
stub_dir="$(mktemp -d)"
cleanup() { rm -rf "$stub_dir"; }
trap cleanup EXIT
cp "$sim_root/bin/"* "$stub_dir/"
chmod +x "$stub_dir/"*
export PATH="$stub_dir:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export STUB_STATE_DIR="$sim_root/state"
export APP_DIR="$sim_root/app"
export PLATFORM_ENV="$sim_root/etc/platform.env"
export PREV_RELEASE_FILE="$sim_root/run/previous-release.env"
export SECRETS_FETCHER="$sim_root/app/fetch-keyvault-secrets.py"
export COMPOSE_FILE="$sim_root/app/docker-compose.prod.yml"
export SITE_ADDRESS_OVERRIDE="monitor.westeurope.cloudapp.azure.com"
export HEALTH_RETRIES=2
export HEALTH_DELAY=0
exec /bin/bash "$deploy_script" "$commit_sha" "$image_tag"
""",
            executable=True,
        )
        return subprocess.run(
            [
                wsl_bin,
                "-d",
                "Ubuntu",
                "--exec",
                "/bin/bash",
                _to_wsl_path(runner),
                _to_wsl_path(fixture["root"]),
                _to_wsl_path(DEPLOY_SCRIPT),
                commit_sha,
                image_tag,
            ],
            capture_output=True,
            text=True,
            check=False,
        )

    raise RuntimeError(
        "Neither a running Docker bash image nor WSL Ubuntu is available to test "
        "deploy.sh"
    )


def _read_env_map(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        result[k] = v
    return result


def test_deploy_happy_path_updates_release_and_verifies_health_and_edge(
    tmp_path: Path,
) -> None:
    fixture = _create_deploy_fixture(tmp_path)
    proc = _run_deploy(fixture, NEW_SHA, NEW_TAG)

    assert proc.returncode == 0, f"stdout={proc.stdout}\nstderr={proc.stderr}"
    assert fixture["git_head"].read_text(encoding="utf-8").strip() == NEW_SHA

    env_after = _read_env_map(fixture["platform_env"])
    assert env_after["IMAGE_TAG"] == NEW_TAG
    assert env_after["KEY_VAULT_NAME"] == "kv-mon-test01"

    prev_env = _read_env_map(fixture["prev_release_file"])
    assert prev_env["PREV_COMMIT_SHA"] == PREV_SHA
    assert prev_env["PREV_IMAGE_TAG"] == PREV_TAG

    calls = fixture["calls_log"].read_text(encoding="utf-8")
    assert "python3 " in calls
    assert "docker compose " in calls
    assert " pull" in calls
    assert " up -d --remove-orphans" in calls
    assert "monitoring-db" in calls
    assert "monitoring-backend" in calls
    assert "monitoring-prometheus" in calls
    assert "monitoring-grafana" in calls
    assert "/api/health" in calls
    assert "/api/alerts/webhook" in calls
    assert "/api/discovery" in calls


def test_deploy_rolls_back_config_and_image_on_edge_probe_failure(
    tmp_path: Path,
) -> None:
    fixture = _create_deploy_fixture(tmp_path, webhook_status="200")
    proc = _run_deploy(fixture, NEW_SHA, NEW_TAG)

    assert proc.returncode != 0
    assert "Executing dual config + image rollback" in proc.stderr
    assert fixture["git_head"].read_text(encoding="utf-8").strip() == PREV_SHA

    env_after = _read_env_map(fixture["platform_env"])
    assert env_after["IMAGE_TAG"] == PREV_TAG

    calls = fixture["calls_log"].read_text(encoding="utf-8").splitlines()
    compose_up_calls = [c for c in calls if "docker compose " in c and " up -d" in c]
    assert len(compose_up_calls) >= 2, f"Expected deploy + rollback up -d, got: {calls}"

    checkout_calls = [c for c in calls if c.startswith("git ") and " checkout " in c]
    assert any(NEW_SHA in c for c in checkout_calls)
    assert PREV_SHA in checkout_calls[-1]


def test_deploy_rolls_back_config_and_image_on_backend_health_failure(
    tmp_path: Path,
) -> None:
    fixture = _create_deploy_fixture(tmp_path, backend_health_exit=1)
    proc = _run_deploy(fixture, NEW_SHA, NEW_TAG)

    assert proc.returncode != 0
    assert "Executing dual config + image rollback" in proc.stderr
    assert fixture["git_head"].read_text(encoding="utf-8").strip() == PREV_SHA

    env_after = _read_env_map(fixture["platform_env"])
    assert env_after["IMAGE_TAG"] == PREV_TAG

    calls = fixture["calls_log"].read_text(encoding="utf-8").splitlines()
    compose_up_calls = [c for c in calls if "docker compose " in c and " up -d" in c]
    assert len(compose_up_calls) >= 2


def test_deploy_rejects_invalid_commit_sha_without_mutating_state(
    tmp_path: Path,
) -> None:
    fixture = _create_deploy_fixture(tmp_path)
    proc = _run_deploy(fixture, "not-a-valid-sha!", NEW_TAG)

    assert proc.returncode != 0
    assert "Invalid COMMIT_SHA" in proc.stderr
    assert fixture["git_head"].read_text(encoding="utf-8").strip() == PREV_SHA
    assert _read_env_map(fixture["platform_env"])["IMAGE_TAG"] == PREV_TAG
    assert fixture["calls_log"].read_text(encoding="utf-8").strip() == ""


def test_deploy_retries_transient_curl_connection_failure_without_rollback(
    tmp_path: Path,
) -> None:
    fixture = _create_deploy_fixture(tmp_path, fail_first_health_curl=True)
    proc = _run_deploy(fixture, NEW_SHA, NEW_TAG)

    assert proc.returncode == 0, f"stdout={proc.stdout}\nstderr={proc.stderr}"
    assert fixture["git_head"].read_text(encoding="utf-8").strip() == NEW_SHA
    assert _read_env_map(fixture["platform_env"])["IMAGE_TAG"] == NEW_TAG
    attempts_file = fixture["state_dir"] / "curl_health_attempts"
    assert attempts_file.read_text(encoding="utf-8").strip() == "2"

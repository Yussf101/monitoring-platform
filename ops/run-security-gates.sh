#!/usr/bin/env bash
# Local Dockerized Shift-Left security & validation gate runner.
# Usage: ops/run-security-gates.sh [--scan-images]
set -euo pipefail

SCAN_IMAGES=0
for arg in "$@"; do
  case "$arg" in
    --scan-images)
      SCAN_IMAGES=1
      ;;
    -h|--help)
      echo "Usage: $0 [--scan-images]"
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument '$arg'. Usage: $0 [--scan-images]" >&2
      exit 1
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
TMP_SECRETS_FILE=""

trap 'if [[ -n "$TMP_SECRETS_FILE" && -f "$TMP_SECRETS_FILE" ]]; then rm -f "$TMP_SECRETS_FILE"; fi' EXIT

if ! docker info >/dev/null 2>&1; then
  echo "ERROR: Docker daemon is not reachable. Start Docker and re-run ops/run-security-gates.sh." >&2
  exit 1
fi

declare -a GATE_NAMES=()
declare -a GATE_STATUSES=()
declare -a GATE_DETAILS=()
FAILED_COUNT=0
PASSED_COUNT=0

record_result() {
  local name="$1"
  local rc="$2"
  GATE_NAMES+=("$name")
  if [[ "$rc" -eq 0 ]]; then
    GATE_STATUSES+=("PASS")
    GATE_DETAILS+=("exit 0")
    PASSED_COUNT=$((PASSED_COUNT + 1))
    printf '[PASS] %s\n' "$name"
  else
    GATE_STATUSES+=("FAIL")
    GATE_DETAILS+=("exit ${rc}")
    FAILED_COUNT=$((FAILED_COUNT + 1))
    printf '[FAIL] %s (exit %d)\n' "$name" "$rc" >&2
  fi
}

run_cmd_gate() {
  local name="$1"
  shift
  printf '\n--- Running gate: %s ---\n' "$name"
  local rc=0
  "$@" || rc=$?
  record_result "$name" "$rc"
}

check_hadolint() {
  local failed=0 df
  for df in backend/Dockerfile frontend/Dockerfile pipeline/Dockerfile; do
    echo "Linting ${df}"
    if ! docker run --rm -v "${REPO_ROOT}:/repo:ro" --entrypoint hadolint hadolint/hadolint:v2.14.0-alpine "/repo/${df}"; then
      failed=1
    fi
  done
  return "$failed"
}

check_shellcheck() {
  local -a scripts=("backend/entrypoint.sh")
  local path
  for path in "${REPO_ROOT}"/ops/*.sh; do
    scripts+=("ops/$(basename "$path")")
  done
  docker run --rm \
    -v "${REPO_ROOT}:/repo:ro" \
    -w /repo \
    koalaman/shellcheck:v0.11.0 \
    "${scripts[@]}"
}

check_compose() {
  local failed=0
  if ! (cd "$REPO_ROOT" && docker compose -f docker-compose.yml config --quiet); then
    failed=1
  fi
  if [[ ! -f "${REPO_ROOT}/docker-compose.prod.yml" ]]; then
    echo "ERROR: docker-compose.prod.yml not found." >&2
    return 1
  fi

  TMP_SECRETS_FILE="$(mktemp)"
  cat > "$TMP_SECRETS_FILE" <<'EOF'
POSTGRES_USER=monitoring
POSTGRES_PASSWORD=placeholder-password
POSTGRES_DB=monitoring_platform
GF_SECURITY_ADMIN_USER=monitoring_admin
GF_SECURITY_ADMIN_PASSWORD=placeholder-password
EDGE_AUTH_USER=admin
EDGE_AUTH_PASSWORD_HASH=$2a$14$dummyhashdummyhashdummyhashdummyhashdummyhashdummyhash
DATABASE_URL=postgresql+asyncpg://monitoring:placeholder-password@db:5432/monitoring_platform
PIPELINE_DATABASE_URL=postgresql://monitoring:placeholder-password@db:5432/monitoring_platform
TELEGRAM_BOT_TOKEN=
TELEGRAM_CHAT_ID=
EOF

  if ! (
    cd "$REPO_ROOT"
    SECRETS_FILE="$TMP_SECRETS_FILE" \
    SITE_ADDRESS="monitoring.example.com" \
    IMAGE_REPO="ghcr.io/example/monitoring-platform-v2" \
    IMAGE_TAG="latest" \
    DATA_DIR="/srv/monitoring-data" \
    docker compose -f docker-compose.prod.yml config --quiet
  ); then
    failed=1
  fi

  rm -f "$TMP_SECRETS_FILE"
  TMP_SECRETS_FILE=""
  return "$failed"
}

check_image() {
  local svc="$1"
  local tag="monitoring-local/${svc}:scan"
  docker build -t "$tag" "${REPO_ROOT}/${svc}" || return $?
  docker run --rm \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v trivy-cache:/root/.cache \
    aquasec/trivy:0.61.1 \
    image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$tag"
}

run_cmd_gate "gitleaks (full history)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" ghcr.io/gitleaks/gitleaks:v8.30.1 \
  detect --source /repo --log-opts="--all" --redact --exit-code 1

run_cmd_gate "pip-audit (backend)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" python:3.12.16-slim-trixie \
  sh -c 'pip install --quiet --no-cache-dir pip-audit && pip-audit -r /repo/backend/requirements.txt'

run_cmd_gate "pip-audit (pipeline)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" python:3.12.16-slim-trixie \
  sh -c 'pip install --quiet --no-cache-dir pip-audit && pip-audit -r /repo/pipeline/requirements.txt'

run_cmd_gate "bandit (-ll)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" -w /repo python:3.12.16-slim-trixie \
  sh -c 'pip install --quiet --no-cache-dir bandit && bandit -ll -r backend/app pipeline ops'

run_cmd_gate "ruff (backend/pipeline/ops)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" -w /repo python:3.12.16-slim-trixie \
  sh -c 'pip install --quiet --no-cache-dir ruff && ruff check --no-cache --config backend/pyproject.toml backend/ pipeline/ ops/'

printf '\n--- Running gate: hadolint (3 Dockerfiles) ---\n'
rc=0
check_hadolint || rc=$?
record_result "hadolint (3 Dockerfiles)" "$rc"

printf '\n--- Running gate: shellcheck (entrypoint + ops/*.sh) ---\n'
rc=0
check_shellcheck || rc=$?
record_result "shellcheck (entrypoint + ops/*.sh)" "$rc"

run_cmd_gate "trivy config (HIGH,CRITICAL)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" -v trivy-cache:/root/.cache \
  aquasec/trivy:0.61.1 config --severity HIGH,CRITICAL --exit-code 1 /repo

run_cmd_gate "terraform fmt -check" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" --entrypoint terraform hashicorp/terraform:1.10.4 \
  fmt -check -recursive /repo/terraform

run_cmd_gate "terraform validate (bootstrap)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" --entrypoint sh hashicorp/terraform:1.10.4 \
  -c 'cp -r /repo/terraform/bootstrap /tmp/tf && terraform -chdir=/tmp/tf init -backend=false -input=false && terraform -chdir=/tmp/tf validate'

run_cmd_gate "terraform validate (infra)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" --entrypoint sh hashicorp/terraform:1.10.4 \
  -c 'cp -r /repo/terraform/infra /tmp/tf && terraform -chdir=/tmp/tf init -backend=false -input=false && terraform -chdir=/tmp/tf validate'

run_cmd_gate "conftest verify (policy/terraform)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" -w /repo openpolicyagent/conftest:v0.71.1 \
  verify --policy policy/terraform

run_cmd_gate "conftest test (bootstrap + infra)" \
  docker run --rm -v "${REPO_ROOT}:/repo:ro" -w /repo openpolicyagent/conftest:v0.71.1 \
  test --policy policy/terraform terraform/bootstrap terraform/infra

run_cmd_gate "promtool check config" \
  docker run --rm -v "${REPO_ROOT}/prometheus:/etc/prometheus:ro" --entrypoint promtool prom/prometheus:v2.55.1 \
  check config /etc/prometheus/prometheus.yml

run_cmd_gate "promtool check rules" \
  docker run --rm -v "${REPO_ROOT}/prometheus:/etc/prometheus:ro" --entrypoint sh prom/prometheus:v2.55.1 \
  -c 'promtool check rules /etc/prometheus/alerts/*.yml'

run_cmd_gate "caddy validate (2.11.9-alpine)" \
  docker run --rm \
  -v "${REPO_ROOT}/caddy/Caddyfile:/etc/caddy/Caddyfile:ro" \
  -e "SITE_ADDRESS=monitoring.example.com" \
  -e "EDGE_AUTH_USER=admin" \
  -e "EDGE_AUTH_PASSWORD_HASH=\$2a\$14\$dummyhashdummyhashdummyhashdummyhashdummyhashdummyhash" \
  caddy:2.11.9-alpine caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile

printf '\n--- Running gate: docker compose config (dev + prod) ---\n'
rc=0
check_compose || rc=$?
record_result "docker compose config (dev + prod)" "$rc"

if [[ "$SCAN_IMAGES" -eq 1 ]]; then
  for svc in backend frontend pipeline; do
    printf '\n--- Running gate: docker build + trivy image (%s) ---\n' "$svc"
    rc=0
    check_image "$svc" || rc=$?
    record_result "docker build + trivy image (${svc})" "$rc"
  done
fi

printf '\n================ Security Gate Summary ================\n'
printf '%-38s %-6s %s\n' "GATE" "STATUS" "DETAIL"
printf '%-38s %-6s %s\n' "--------------------------------------" "------" "--------"
for i in "${!GATE_NAMES[@]}"; do
  printf '%-38s %-6s %s\n' "${GATE_NAMES[$i]}" "${GATE_STATUSES[$i]}" "${GATE_DETAILS[$i]}"
done
printf 'Total: %d | Passed: %d | Failed: %d\n' "${#GATE_NAMES[@]}" "$PASSED_COUNT" "$FAILED_COUNT"

if [[ "$FAILED_COUNT" -gt 0 ]]; then
  exit 1
fi
exit 0

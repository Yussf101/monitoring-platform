#!/usr/bin/env bash
# Atomic production deployment with dual config (git SHA) + image tag rollback.
# Usage: ops/deploy.sh <COMMIT_SHA> <IMAGE_TAG>
set -euo pipefail

read_env_value() {
  local file="$1"
  local target_key="$2"
  local line key val
  if [[ ! -f "$file" ]]; then
    return 0
  fi
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == \#* || "$line" != *=* ]] && continue
    key="${line%%=*}"
    val="${line#*=}"
    if [[ "$key" == "$target_key" ]]; then
      val="${val%$'\r'}"
      printf '%s' "$val"
      return 0
    fi
  done < "$file"
  return 0
}

update_env_value() {
  local file="$1"
  local target_key="$2"
  local new_value="$3"
  local dir tmp_file line key found=0

  dir="$(dirname "$file")"
  mkdir -p "$dir" || return 1
  tmp_file="$(mktemp "${dir}/.env.tmp.XXXXXX")" || return 1

  if [[ -f "$file" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      if [[ "$line" == *=* && "$line" != \#* ]]; then
        key="${line%%=*}"
        if [[ "$key" == "$target_key" ]]; then
          printf '%s=%s\n' "$target_key" "$new_value" >> "$tmp_file" || { rm -f "$tmp_file"; return 1; }
          found=1
          continue
        fi
      fi
      printf '%s\n' "$line" >> "$tmp_file" || { rm -f "$tmp_file"; return 1; }
    done < "$file"
  fi

  if [[ "$found" -eq 0 ]]; then
    printf '%s=%s\n' "$target_key" "$new_value" >> "$tmp_file" || { rm -f "$tmp_file"; return 1; }
  fi

  chmod 0644 "$tmp_file" || { rm -f "$tmp_file"; return 1; }
  mv "$tmp_file" "$file" || { rm -f "$tmp_file"; return 1; }
}

write_previous_release() {
  local prev_sha="$1"
  local prev_tag="$2"
  local dir tmp_file

  dir="$(dirname "$PREV_RELEASE_FILE")"
  mkdir -p "$dir" || return 1
  (
    umask 077
    tmp_file="$(mktemp "${dir}/.prev-release.XXXXXX")" || exit 1
    printf 'PREV_COMMIT_SHA=%s\nPREV_IMAGE_TAG=%s\n' "$prev_sha" "$prev_tag" > "$tmp_file" || { rm -f "$tmp_file"; exit 1; }
    chmod 0600 "$tmp_file" || { rm -f "$tmp_file"; exit 1; }
    mv "$tmp_file" "$PREV_RELEASE_FILE" || { rm -f "$tmp_file"; exit 1; }
  )
}

check_db_healthy() {
  local status
  status="$(docker inspect --format '{{.State.Health.Status}}' monitoring-db 2>/dev/null || true)"
  [[ "$status" == "healthy" ]]
}

check_backend_healthy() {
  docker exec monitoring-backend python -c \
    "import http.client, sys; c = http.client.HTTPConnection('127.0.0.1', 8000, timeout=3); c.request('GET', '/api/health'); r = c.getresponse(); sys.exit(0 if r.status == 200 else 1)" \
    >/dev/null 2>&1
}

check_prometheus_ready() {
  docker exec monitoring-prometheus wget -qO- http://127.0.0.1:9090/-/ready >/dev/null 2>&1
}

check_grafana_healthy() {
  docker exec monitoring-grafana wget -qO- http://127.0.0.1:3000/grafana/api/health >/dev/null 2>&1
}

wait_for_check() {
  local label="$1"
  local check_fn="$2"
  local attempt=1
  while [[ "$attempt" -le "$HEALTH_RETRIES" ]]; do
    if "$check_fn"; then
      echo "Health check passed: $label"
      return 0
    fi
    if [[ "$attempt" -lt "$HEALTH_RETRIES" && "$HEALTH_DELAY" != "0" ]]; then
      sleep "$HEALTH_DELAY"
    fi
    attempt=$((attempt + 1))
  done
  echo "ERROR: Health check failed after ${HEALTH_RETRIES} attempts: $label" >&2
  return 1
}

verify_edge_probe() {
  local base_url="$1"
  local route="$2"
  local expected_code="$3"
  local url="${base_url}${route}"
  local attempt=1
  local code=""
  local curl_rc=0
  local -a curl_args=(-sS -o /dev/null -w '%{http_code}' --max-time 10)

  if [[ "$EDGE_CURL_INSECURE" == "1" ]]; then
    curl_args+=(-k)
  fi

  while [[ "$attempt" -le "$HEALTH_RETRIES" ]]; do
    curl_rc=0
    code="$(curl "${curl_args[@]}" "$url" 2>/dev/null)" || curl_rc=$?
    if [[ "$curl_rc" -ne 0 || -z "$code" ]]; then
      code="000"
    fi

    if [[ "$code" == "$expected_code" ]]; then
      echo "Edge probe passed: GET ${route} -> HTTP ${code}"
      return 0
    fi
    case "$code" in
      000|502|503|504)
        if [[ "$attempt" -lt "$HEALTH_RETRIES" && "$HEALTH_DELAY" != "0" ]]; then
          sleep "$HEALTH_DELAY"
        fi
        attempt=$((attempt + 1))
        ;;
      *)
        echo "ERROR: Edge probe failed for ${route}: expected HTTP ${expected_code}, got HTTP ${code}" >&2
        return 1
        ;;
    esac
  done

  echo "ERROR: Edge probe timed out for ${route}: expected HTTP ${expected_code}, last HTTP ${code}" >&2
  return 1
}

verify_deployment() {
  local site_address edge_base_url

  wait_for_check "db healthy" check_db_healthy || return 1
  wait_for_check "backend /api/health (200)" check_backend_healthy || return 1
  wait_for_check "prometheus /-/ready (200)" check_prometheus_ready || return 1
  wait_for_check "grafana /grafana/api/health (200)" check_grafana_healthy || return 1

  site_address="${SITE_ADDRESS_OVERRIDE:-$(read_env_value "$PLATFORM_ENV" "SITE_ADDRESS")}"
  if [[ -z "$site_address" ]]; then
    echo "ERROR: SITE_ADDRESS is empty; cannot run Caddy edge verification probes." >&2
    return 1
  fi

  if [[ "$site_address" == http://* || "$site_address" == https://* ]]; then
    edge_base_url="${site_address%/}"
  else
    edge_base_url="${EDGE_SCHEME}://${site_address%/}"
  fi

  verify_edge_probe "$edge_base_url" "/api/health" "401" || return 1
  verify_edge_probe "$edge_base_url" "/api/alerts/webhook" "403" || return 1
  verify_edge_probe "$edge_base_url" "/api/discovery" "403" || return 1
}

rollback() {
  local rb_sha rb_tag rollback_errors=0
  set +e
  echo "WARN: Deployment failed. Executing dual config + image rollback..." >&2

  rb_sha="$(read_env_value "$PREV_RELEASE_FILE" "PREV_COMMIT_SHA")"
  rb_tag="$(read_env_value "$PREV_RELEASE_FILE" "PREV_IMAGE_TAG")"
  rb_sha="${rb_sha:-$PREV_COMMIT_SHA}"
  rb_tag="${rb_tag:-$PREV_IMAGE_TAG}"

  echo "Rolling back repository to ${rb_sha}..." >&2
  if ! git -C "$APP_DIR" checkout -f "$rb_sha"; then
    echo "ERROR: Rollback failed to checkout previous commit ${rb_sha}." >&2
    rollback_errors=$((rollback_errors + 1))
  fi

  echo "Rolling back IMAGE_TAG in ${PLATFORM_ENV} to ${rb_tag}..." >&2
  if ! update_env_value "$PLATFORM_ENV" "IMAGE_TAG" "$rb_tag"; then
    echo "ERROR: Rollback failed to restore IMAGE_TAG=${rb_tag} in ${PLATFORM_ENV}." >&2
    rollback_errors=$((rollback_errors + 1))
  fi

  if [[ -f "$SECRETS_FETCHER" ]]; then
    if ! python3 "$SECRETS_FETCHER" --platform-env "$PLATFORM_ENV"; then
      echo "ERROR: Rollback secret refresh failed; continuing with existing secrets.env." >&2
      rollback_errors=$((rollback_errors + 1))
    fi
  fi

  echo "Restarting Docker Compose stack with previous release..." >&2
  if ! docker compose --env-file "$PLATFORM_ENV" -f "$COMPOSE_FILE" up -d --remove-orphans; then
    echo "ERROR: Rollback failed to bring up Docker Compose stack for previous release." >&2
    rollback_errors=$((rollback_errors + 1))
  fi

  if [[ "$rollback_errors" -gt 0 ]]; then
    echo "ERROR: Rollback finished with ${rollback_errors} error(s) (target commit=${rb_sha}, image_tag=${rb_tag})." >&2
  else
    echo "Rollback completed to commit=${rb_sha}, image_tag=${rb_tag}. Exiting non-zero." >&2
  fi
  exit 1
}

deploy_release() {
  echo "Syncing ${APP_DIR} to commit ${COMMIT_SHA}..."
  git -C "$APP_DIR" fetch --depth 1 origin "$COMMIT_SHA" || return 1
  git -C "$APP_DIR" checkout -f "$COMMIT_SHA" || return 1

  echo "Refreshing runtime secrets via ${SECRETS_FETCHER}..."
  python3 "$SECRETS_FETCHER" --platform-env "$PLATFORM_ENV" || return 1

  echo "Updating IMAGE_TAG=${IMAGE_TAG} in ${PLATFORM_ENV}..."
  update_env_value "$PLATFORM_ENV" "IMAGE_TAG" "$IMAGE_TAG" || return 1

  echo "Pulling images and updating Compose stack..."
  docker compose --env-file "$PLATFORM_ENV" -f "$COMPOSE_FILE" pull || return 1
  docker compose --env-file "$PLATFORM_ENV" -f "$COMPOSE_FILE" up -d --remove-orphans || return 1

  echo "Verifying internal service health and Caddy edge controls..."
  verify_deployment || return 1
}

# Encapsulate top-level execution in main() so Bash parses the entire script into
# memory before `git checkout -f` can modify ops/deploy.sh on disk.
main() {
  if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <COMMIT_SHA> <IMAGE_TAG>" >&2
    exit 1
  fi

  COMMIT_SHA="$1"
  IMAGE_TAG="$2"

  local sha_re='^[0-9a-fA-F]{7,40}$'
  local tag_re='^[a-zA-Z0-9_][a-zA-Z0-9._-]{0,127}$'

  if [[ ! "$COMMIT_SHA" =~ $sha_re ]]; then
    echo "ERROR: Invalid COMMIT_SHA '$COMMIT_SHA' (expected 7-40 hex chars)." >&2
    exit 1
  fi
  if [[ ! "$IMAGE_TAG" =~ $tag_re ]]; then
    echo "ERROR: Invalid IMAGE_TAG '$IMAGE_TAG'." >&2
    exit 1
  fi

  APP_DIR="${APP_DIR:-/opt/monitoring}"
  PLATFORM_ENV="${PLATFORM_ENV:-/etc/monitoring/platform.env}"
  PREV_RELEASE_FILE="${PREV_RELEASE_FILE:-/run/monitoring/previous-release.env}"
  SECRETS_FETCHER="${SECRETS_FETCHER:-${APP_DIR}/ops/fetch-keyvault-secrets.py}"
  COMPOSE_FILE="${COMPOSE_FILE:-${APP_DIR}/docker-compose.prod.yml}"
  SITE_ADDRESS_OVERRIDE="${SITE_ADDRESS_OVERRIDE:-}"
  EDGE_SCHEME="${EDGE_SCHEME:-https}"
  EDGE_CURL_INSECURE="${EDGE_CURL_INSECURE:-0}"
  HEALTH_RETRIES="${HEALTH_RETRIES:-30}"
  HEALTH_DELAY="${HEALTH_DELAY:-2}"

  if [[ ! -f "$PLATFORM_ENV" ]]; then
    echo "ERROR: Platform env file not found: $PLATFORM_ENV" >&2
    exit 1
  fi

  PREV_COMMIT_SHA="$(git -C "$APP_DIR" rev-parse HEAD)"
  PREV_IMAGE_TAG="$(read_env_value "$PLATFORM_ENV" "IMAGE_TAG")"

  if [[ -z "$PREV_COMMIT_SHA" || -z "$PREV_IMAGE_TAG" ]]; then
    echo "ERROR: Failed to snapshot previous release state (SHA='${PREV_COMMIT_SHA}', TAG='${PREV_IMAGE_TAG}')." >&2
    exit 1
  fi

  write_previous_release "$PREV_COMMIT_SHA" "$PREV_IMAGE_TAG"
  echo "Snapshotted previous release: commit=${PREV_COMMIT_SHA}, image_tag=${PREV_IMAGE_TAG}"

  if ! deploy_release; then
    rollback
  fi

  echo "Deployment succeeded: commit=${COMMIT_SHA}, image_tag=${IMAGE_TAG}"
}

main "$@"

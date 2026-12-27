#!/usr/bin/env bash
# Stream a compressed PostgreSQL dump from monitoring-db and upload it to Azure
# Blob Storage using the VM's System-Assigned Managed Identity (IMDS REST API).
set -euo pipefail

PLATFORM_ENV="${PLATFORM_ENV:-/etc/monitoring/platform.env}"
SECRETS_ENV="${SECRETS_ENV:-/run/monitoring/secrets.env}"
DB_CONTAINER="${DB_CONTAINER:-monitoring-db}"
IMDS_ENDPOINT="${IMDS_ENDPOINT:-http://169.254.169.254}"

TMP_FILE=""
HEADER_FILE=""

cleanup() {
  if [[ -n "$TMP_FILE" && -f "$TMP_FILE" ]]; then
    rm -f "$TMP_FILE"
  fi
  if [[ -n "$HEADER_FILE" && -f "$HEADER_FILE" ]]; then
    rm -f "$HEADER_FILE"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

read_env_value() {
  local file="$1"
  local target_key="$2"
  local line key val
  if [[ ! -f "$file" ]]; then
    echo "ERROR: Required env file not found: $file" >&2
    return 1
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

BACKUP_STORAGE_ACCOUNT="$(read_env_value "$PLATFORM_ENV" "BACKUP_STORAGE_ACCOUNT")"
BACKUP_CONTAINER="$(read_env_value "$PLATFORM_ENV" "BACKUP_CONTAINER")"
BACKUP_CONTAINER="${BACKUP_CONTAINER:-pg-backups}"

POSTGRES_USER="$(read_env_value "$SECRETS_ENV" "POSTGRES_USER")"
POSTGRES_DB="$(read_env_value "$SECRETS_ENV" "POSTGRES_DB")"
POSTGRES_DB="${POSTGRES_DB:-monitoring_platform}"

ACCOUNT_RE='^[a-z0-9]{3,24}$'
CONTAINER_RE='^[a-z0-9][a-z0-9-]{1,61}[a-z0-9]$'
DB_NAME_RE='^[a-zA-Z0-9_-]+$'

if [[ ! "$BACKUP_STORAGE_ACCOUNT" =~ $ACCOUNT_RE ]]; then
  echo "ERROR: Invalid or missing BACKUP_STORAGE_ACCOUNT in $PLATFORM_ENV." >&2
  exit 1
fi
if [[ ! "$BACKUP_CONTAINER" =~ $CONTAINER_RE ]]; then
  echo "ERROR: Invalid BACKUP_CONTAINER '$BACKUP_CONTAINER'." >&2
  exit 1
fi
if [[ -z "$POSTGRES_USER" ]]; then
  echo "ERROR: Missing POSTGRES_USER in $SECRETS_ENV." >&2
  exit 1
fi
if [[ ! "$POSTGRES_DB" =~ $DB_NAME_RE ]]; then
  echo "ERROR: Invalid POSTGRES_DB '$POSTGRES_DB' (must match $DB_NAME_RE)." >&2
  exit 1
fi

umask 077
TMP_FILE="$(mktemp)"
HEADER_FILE="$(mktemp)"

echo "Starting PostgreSQL backup for database '${POSTGRES_DB}'..."
docker exec "$DB_CONTAINER" pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB" | gzip -9 > "$TMP_FILE"

if [[ ! -s "$TMP_FILE" ]]; then
  echo "ERROR: Generated PostgreSQL backup archive is empty." >&2
  exit 1
fi

IMDS_URL="${IMDS_ENDPOINT%/}/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fstorage.azure.com%2F"
TOKEN_JSON="$(curl -fsS --max-time 10 -H "Metadata: true" "$IMDS_URL")"
ACCESS_TOKEN="$(printf '%s' "$TOKEN_JSON" | python3 -c 'import json, sys; print(json.load(sys.stdin)["access_token"])')"

if [[ -z "$ACCESS_TOKEN" ]]; then
  echo "ERROR: IMDS did not return a storage access token." >&2
  exit 1
fi

TIMESTAMP="$(date -u +%Y%m%dT%H%M%SZ)"
RFC1123_DATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S GMT')"
BLOB_NAME="postgres-${POSTGRES_DB}-${TIMESTAMP}.sql.gz"
BLOB_URL="https://${BACKUP_STORAGE_ACCOUNT}.blob.core.windows.net/${BACKUP_CONTAINER}/${BLOB_NAME}"

# Pass Authorization header via a 0600 curl config file to avoid exposing the token in ps.
printf 'header = "Authorization: Bearer %s"\n' "$ACCESS_TOKEN" > "$HEADER_FILE"

curl -fsS --max-time 300 \
  -K "$HEADER_FILE" \
  -X PUT \
  -T "$TMP_FILE" \
  -H "x-ms-date: ${RFC1123_DATE}" \
  -H "x-ms-blob-type: BlockBlob" \
  -H "x-ms-version: 2023-11-03" \
  -H "Content-Type: application/gzip" \
  "$BLOB_URL"

BACKUP_BYTES="$(wc -c < "$TMP_FILE" | tr -d ' ')"
echo "Uploaded PostgreSQL backup '${BLOB_NAME}' (${BACKUP_BYTES} bytes) to '${BACKUP_STORAGE_ACCOUNT}/${BACKUP_CONTAINER}'."

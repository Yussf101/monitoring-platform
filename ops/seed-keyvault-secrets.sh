#!/usr/bin/env bash
# Out-of-band Azure Key Vault secret seeding script.
# Seeds all 8 platform secrets via `az keyvault secret set` without printing any
# secret values to stdout or leaking them into Terraform state.
set -euo pipefail

TMP_SECRET_FILE=""

cleanup() {
  if [[ -n "$TMP_SECRET_FILE" && -f "$TMP_SECRET_FILE" ]]; then
    rm -f "$TMP_SECRET_FILE"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

usage() {
  cat >&2 <<'EOF'
Usage: ops/seed-keyvault-secrets.sh <KEY_VAULT_NAME>

Optional environment overrides (defaults generated securely when omitted):
  POSTGRES_USER             (default: monitoring)
  POSTGRES_PASSWORD         (default: random 32-char secret)
  GRAFANA_ADMIN_USER        (default: monitoring_admin)
  GRAFANA_ADMIN_PASSWORD    (default: random 32-char secret)
  EDGE_AUTH_USER            (default: admin)
  EDGE_AUTH_PASSWORD        (required unless EDGE_AUTH_PASSWORD_HASH is set; prompted on TTY)
  EDGE_AUTH_PASSWORD_HASH   (pre-computed bcrypt hash; overrides EDGE_AUTH_PASSWORD)
  TELEGRAM_BOT_TOKEN        (optional; empty disables Telegram alerts)
  TELEGRAM_CHAT_ID          (optional; empty disables Telegram alerts)
EOF
}

VAULT_NAME="${1:-${KEY_VAULT_NAME:-}}"
if [[ -z "$VAULT_NAME" ]]; then
  usage
  exit 1
fi

VAULT_RE='^[a-zA-Z0-9-]{3,24}$'
if [[ ! "$VAULT_NAME" =~ $VAULT_RE ]]; then
  echo "ERROR: Invalid Key Vault name '$VAULT_NAME' (must match $VAULT_RE)." >&2
  exit 1
fi

if ! command -v az >/dev/null 2>&1; then
  echo "ERROR: Azure CLI ('az') is required to seed Key Vault secrets." >&2
  exit 1
fi

if ! az account show >/dev/null 2>&1; then
  echo "ERROR: Azure CLI is not authenticated. Run 'az login' first." >&2
  exit 1
fi

generate_secret() {
  local length="${1:-32}"
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -base64 48 | tr -dc 'A-Za-z0-9@#%_+=-' | cut -c1-"$length"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c "import secrets, string; chars = string.ascii_letters + string.digits + '@#%_+=-'; print(''.join(secrets.choice(chars) for _ in range($length)))"
  else
    echo "ERROR: Neither openssl nor python3 is available to generate random secrets." >&2
    return 1
  fi
}

hash_edge_password() {
  local plaintext="$1"
  if [[ "$plaintext" == *$'\n'* || "$plaintext" == *$'\r'* ]]; then
    echo "ERROR: Edge basic_auth password must not contain newline characters." >&2
    return 1
  fi
  if command -v caddy >/dev/null 2>&1; then
    printf '%s\n' "$plaintext" | caddy hash-password
  elif command -v docker >/dev/null 2>&1; then
    printf '%s\n' "$plaintext" | docker run --rm -i caddy:2.11.9-alpine caddy hash-password
  else
    echo "ERROR: Install 'caddy' or 'docker' (caddy:2.11.9-alpine) to compute bcrypt hashes." >&2
    return 1
  fi
}

umask 077
TMP_SECRET_FILE="$(mktemp)"

set_secret() {
  local secret_name="$1"
  local secret_value="$2"
  # Use --file so secret values never appear in process arguments or stdout.
  printf '%s' "$secret_value" > "$TMP_SECRET_FILE"
  az keyvault secret set \
    --vault-name "$VAULT_NAME" \
    --name "$secret_name" \
    --file "$TMP_SECRET_FILE" \
    --output none
  : > "$TMP_SECRET_FILE"
  echo "Seeded Key Vault secret: $secret_name"
}

POSTGRES_USER="${POSTGRES_USER:-monitoring}"
if [[ -z "${POSTGRES_PASSWORD:-}" ]]; then
  POSTGRES_PASSWORD="$(generate_secret 32)"
fi

GRAFANA_ADMIN_USER="${GRAFANA_ADMIN_USER:-monitoring_admin}"
if [[ -z "${GRAFANA_ADMIN_PASSWORD:-}" ]]; then
  GRAFANA_ADMIN_PASSWORD="$(generate_secret 32)"
fi

EDGE_AUTH_USER="${EDGE_AUTH_USER:-admin}"
EDGE_AUTH_PASSWORD_HASH="${EDGE_AUTH_PASSWORD_HASH:-}"

if [[ -z "$EDGE_AUTH_PASSWORD_HASH" ]]; then
  EDGE_AUTH_PASSWORD="${EDGE_AUTH_PASSWORD:-}"
  if [[ -z "$EDGE_AUTH_PASSWORD" ]]; then
    if [[ -t 0 ]]; then
      IFS= read -r -s -p "Enter Caddy edge basic_auth password (required): " EDGE_AUTH_PASSWORD
      echo >&2
      IFS= read -r -s -p "Confirm Caddy edge basic_auth password: " EDGE_AUTH_PASSWORD_CONFIRM
      echo >&2
      if [[ "$EDGE_AUTH_PASSWORD" != "$EDGE_AUTH_PASSWORD_CONFIRM" ]]; then
        echo "ERROR: Entered edge basic_auth passwords do not match." >&2
        exit 1
      fi
      unset EDGE_AUTH_PASSWORD_CONFIRM
    fi
    if [[ -z "$EDGE_AUTH_PASSWORD" ]]; then
      echo "ERROR: EDGE_AUTH_PASSWORD or EDGE_AUTH_PASSWORD_HASH must be provided (bcrypt is one-way; refusing to generate an unrecoverable random password)." >&2
      exit 1
    fi
  fi
  EDGE_AUTH_PASSWORD_HASH="$(hash_edge_password "$EDGE_AUTH_PASSWORD" | tr -d '\r\n')"
fi

if [[ "$EDGE_AUTH_PASSWORD_HASH" != \$2* ]]; then
  echo "ERROR: Computed edge-auth-password-hash does not look like a bcrypt hash." >&2
  exit 1
fi

TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:-}"

set_secret "postgres-user" "$POSTGRES_USER"
set_secret "postgres-password" "$POSTGRES_PASSWORD"
set_secret "grafana-admin-user" "$GRAFANA_ADMIN_USER"
set_secret "grafana-admin-password" "$GRAFANA_ADMIN_PASSWORD"
set_secret "edge-auth-user" "$EDGE_AUTH_USER"
set_secret "edge-auth-password-hash" "$EDGE_AUTH_PASSWORD_HASH"

if [[ -n "$TELEGRAM_BOT_TOKEN" ]]; then
  set_secret "telegram-bot-token" "$TELEGRAM_BOT_TOKEN"
else
  echo "Skipped optional secret: telegram-bot-token (not provided; alerts disable Telegram cleanly)."
fi

if [[ -n "$TELEGRAM_CHAT_ID" ]]; then
  set_secret "telegram-chat-id" "$TELEGRAM_CHAT_ID"
else
  echo "Skipped optional secret: telegram-chat-id (not provided; alerts disable Telegram cleanly)."
fi

echo "Key Vault '$VAULT_NAME' secret seeding completed successfully."

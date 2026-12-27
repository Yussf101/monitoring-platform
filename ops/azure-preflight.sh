#!/usr/bin/env bash
# Read-only Azure preflight check for monitoring-platform-v2.
# Inspects subscription, RBAC & Entra ID app permissions, Azure Policy allowed
# locations, VM SKU availability & vCPU quotas, and Resource Provider states.
set -euo pipefail

REGION="${1:-${AZURE_REGION:-westeurope}}"
FAILURES=0
WARNINGS=0

REQUIRED_PROVIDERS=(
  "Microsoft.Compute"
  "Microsoft.Network"
  "Microsoft.KeyVault"
  "Microsoft.Storage"
  "Microsoft.Insights"
  "Microsoft.Consumption"
)

REQUIRED_SKUS=(
  "Standard_B2s"
  "Standard_B1s"
)

section() {
  printf '\n=== %s ===\n' "$1"
}

pass() {
  printf '[PASS] %s\n' "$1"
}

warn() {
  printf '[WARN] %s\n' "$1"
  WARNINGS=$((WARNINGS + 1))
}

fail() {
  printf '[FAIL] %s\n' "$1"
  FAILURES=$((FAILURES + 1))
}

if ! command -v az >/dev/null 2>&1; then
  echo "ERROR: Azure CLI ('az') is not installed. Run natively or inside mcr.microsoft.com/azure-cli." >&2
  exit 1
fi

section "1. Active Azure Subscription & Tenant"
if ! ACCOUNT_JSON="$(az account show --output json 2>/dev/null)"; then
  fail "Not authenticated to Azure CLI. Run 'az login' and re-run this script."
  exit 1
fi

SUB_ID="$(printf '%s' "$ACCOUNT_JSON" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("id", ""))')"
SUB_NAME="$(printf '%s' "$ACCOUNT_JSON" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("name", ""))')"
TENANT_ID="$(printf '%s' "$ACCOUNT_JSON" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("tenantId", ""))')"
SUB_STATE="$(printf '%s' "$ACCOUNT_JSON" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("state", ""))')"
USER_NAME="$(printf '%s' "$ACCOUNT_JSON" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("user", {}).get("name", ""))')"

printf 'Subscription : %s (%s)\n' "$SUB_NAME" "$SUB_ID"
printf 'Tenant ID    : %s\n' "$TENANT_ID"
printf 'State        : %s\n' "$SUB_STATE"
printf 'Principal    : %s\n' "$USER_NAME"
printf 'Target Region: %s\n' "$REGION"

if [[ "$SUB_STATE" == "Enabled" ]]; then
  pass "Subscription is active and Enabled."
else
  fail "Subscription state is '${SUB_STATE}' (expected Enabled)."
fi

section "2. Operator RBAC Roles & Entra ID App Creation Capability"
USER_OID="$(az ad signed-in-user show --query id -o tsv 2>/dev/null || true)"
if [[ -n "$USER_OID" ]]; then
  ROLES="$(az role assignment list \
    --assignee "$USER_OID" \
    --scope "/subscriptions/${SUB_ID}" \
    --query "[].roleDefinitionName" \
    -o tsv 2>/dev/null || true)"
  if [[ -n "$ROLES" ]]; then
    printf 'Subscription roles:\n%s\n' "$ROLES"
    if printf '%s\n' "$ROLES" | grep -Eq '^(Owner|User Access Administrator|Role Based Access Control Administrator)$'; then
      pass "Principal has RBAC role-assignment privileges on the subscription."
    else
      warn "Principal lacks Owner/UAA/RBAC Admin at subscription scope; verify role assignment permissions before terraform apply."
    fi
  else
    warn "Could not list direct subscription role assignments (may be inherited via group)."
  fi
else
  warn "Could not resolve signed-in user Object ID via Microsoft Graph (common for SPs or restricted tenants)."
fi

ALLOW_APPS="$(az rest \
  --method GET \
  --uri "https://graph.microsoft.com/v1.0/policies/authorizationPolicy" \
  --query "defaultUserRolePermissions.allowedToCreateApps" \
  -o tsv 2>/dev/null || true)"

case "$ALLOW_APPS" in
  true|True)
    pass "Entra ID default policy permits app registration creation (manage_github_oidc = true supported)."
    ;;
  false|False)
    warn "Entra ID restricts app creation for default users. Set manage_github_oidc = false in terraform/bootstrap/terraform.tfvars unless you hold Application Administrator."
    ;;
  *)
    warn "Could not inspect Entra ID authorizationPolicy (read-only Graph query denied). If bootstrap fails on azuread_application, set manage_github_oidc = false."
    ;;
esac

section "3. Azure Policy Allowed Locations"
POLICY_JSON="$(az policy assignment list --output json 2>/dev/null || printf '[]')"
POLICY_RC=0
POLICY_CHECK="$(printf '%s' "$POLICY_JSON" | REGION_TARGET="$REGION" python3 -c '
import json, os, sys

raw = sys.stdin.read().strip()
target = os.environ["REGION_TARGET"].lower()
assignments = json.loads(raw) if raw else []
allowed_sets = []
for item in assignments:
    params = item.get("parameters") or {}
    loc_param = params.get("listOfAllowedLocations") or {}
    values = loc_param.get("value")
    if isinstance(values, list) and values:
        allowed_sets.append(
            (
                item.get("displayName") or item.get("name") or "policy",
                [str(v).lower() for v in values],
            )
        )

if not allowed_sets:
    print("NONE")
else:
    blocked = False
    for name, locs in allowed_sets:
        status = "ALLOWED" if target in locs else "BLOCKED"
        if status == "BLOCKED":
            blocked = True
        print(f"POLICY:{status}:{name}:{chr(44).join(locs)}")
    if blocked:
        sys.exit(2)
')" || POLICY_RC=$?

if [[ "$POLICY_CHECK" == "NONE" ]]; then
  pass "No Azure Policy 'listOfAllowedLocations' restrictions detected."
elif [[ "$POLICY_RC" -eq 0 ]]; then
  printf '%s\n' "$POLICY_CHECK"
  pass "Target region '${REGION}' is permitted by Azure Policy allowed locations."
else
  printf '%s\n' "$POLICY_CHECK"
  fail "Target region '${REGION}' is blocked by an Azure Policy allowed-locations assignment. Choose an allowed region."
fi

section "4. VM SKU Availability & vCPU Quotas (${REGION})"
SKUS_JSON="$(az vm list-skus \
  --location "$REGION" \
  --size Standard_B \
  --resource-type virtualMachines \
  --output json 2>/dev/null || printf '[]')"

for sku in "${REQUIRED_SKUS[@]}"; do
  SKU_STATUS="$(printf '%s' "$SKUS_JSON" | python3 -c '
import json, sys

raw = sys.stdin.read().strip()
skus = json.loads(raw) if raw else []
target = sys.argv[1]
match = next((s for s in skus if s.get("name") == target), None)
if not match:
    print("MISSING")
    sys.exit(0)
restrictions = match.get("restrictions") or []
location_restricted = any(
    r.get("type") == "Location" and r.get("reasonCode") == "NotAvailableForSubscription"
    for r in restrictions
)
if location_restricted:
    print("RESTRICTED")
else:
    print("AVAILABLE")
' "$sku")"
  case "$SKU_STATUS" in
    AVAILABLE)
      pass "VM SKU ${sku} is available in ${REGION}."
      ;;
    RESTRICTED)
      fail "VM SKU ${sku} is restricted for this subscription in ${REGION}."
      ;;
    *)
      fail "VM SKU ${sku} was not found in ${REGION}."
      ;;
  esac
done

USAGE_JSON="$(az vm list-usage --location "$REGION" --output json 2>/dev/null || printf '[]')"
QUOTA_OUT="$(printf '%s' "$USAGE_JSON" | python3 -c '
import json, sys

raw = sys.stdin.read().strip()
usages = json.loads(raw) if raw else []
targets = {
    "cores": ("Total Regional vCPUs", 4),
    "standardBSFamily": ("Standard BS Family vCPUs", 4),
}
for key, (label, needed) in targets.items():
    entry = next((u for u in usages if (u.get("name") or {}).get("value") == key), None)
    if not entry:
        print(f"WARN:{label}:quota entry not returned")
        continue
    current = int(entry.get("currentValue", 0))
    limit = int(entry.get("limit", 0))
    free = limit - current
    if free >= needed:
        print(f"PASS:{label}:{current}/{limit} used ({free} free, need >= {needed})")
    elif free >= 3:
        print(f"WARN:{label}:{current}/{limit} used ({free} free; supports 1 target VM, not 2)")
    else:
        print(f"FAIL:{label}:{current}/{limit} used ({free} free, need >= 3 for Core + 1 Target VM)")
')" || true

while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  level="${line%%:*}"
  rest="${line#*:}"
  case "$level" in
    PASS) pass "$rest" ;;
    WARN) warn "$rest" ;;
    FAIL) fail "$rest" ;;
  esac
done <<< "$QUOTA_OUT"

section "5. Required Azure Resource Providers"
for ns in "${REQUIRED_PROVIDERS[@]}"; do
  STATE="$(az provider show --namespace "$ns" --query registrationState -o tsv 2>/dev/null || printf 'Unknown')"
  if [[ "$STATE" == "Registered" ]]; then
    pass "${ns}: Registered"
  else
    fail "${ns}: ${STATE} (register via: az provider register --namespace ${ns})"
  fi
done

section "Preflight Summary"
printf 'Region: %s | Warnings: %d | Failures: %d\n' "$REGION" "$WARNINGS" "$FAILURES"
if [[ "$FAILURES" -gt 0 ]]; then
  echo "Preflight FAILED. Resolve the [FAIL] items above before running terraform apply." >&2
  exit 1
fi

echo "Preflight PASSED. Ready for terraform/bootstrap and terraform/infra."

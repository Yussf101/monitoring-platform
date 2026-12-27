# Azure Deployment Runbook

End-to-end operational guide for deploying, verifying, rolling back, and cleanly tearing down `monitoring-platform-v2` on Microsoft Azure using Terraform, keyless GitHub Actions OIDC, Azure Key Vault, and hardened Docker Compose.

## Prerequisites

- Docker Desktop running locally (used for security gates, optional containerized `az` CLI, and bcrypt hashing).
- Terraform `>= 1.7.0` (CLI installed locally or invoked via `hashicorp/terraform:1.10.4`).
- Azure CLI (`az`) installed locally or executed via `mcr.microsoft.com/azure-cli`.
- OpenSSH key pair (for example `~/.ssh/id_ed25519` and `~/.ssh/id_ed25519.pub`).
- An active Azure subscription (Azure for Students supported).

---

## Step 1: Run Local Security & Validation Gates

Execute the Dockerized gate suite before pushing or provisioning cloud resources. All checks are blocking and exit non-zero on failure.

PowerShell (Windows):

```powershell
./ops/run-security-gates.ps1 -ScanImages
```

Bash (Linux / WSL / macOS):

```bash
./ops/run-security-gates.sh --scan-images
```

What the flags and stages cover:

- Default (no flag): runs `gitleaks` (full Git history), `pip-audit` (`backend` and `pipeline`), `bandit -ll`, `ruff` (using `backend/pyproject.toml`), `hadolint` (all 3 Dockerfiles), `shellcheck` (`backend/entrypoint.sh` and `ops/*.sh`), `trivy config` (`HIGH,CRITICAL`), `terraform fmt -check`, `terraform validate` (`bootstrap` and `infra`), `conftest verify/test` (`policy/terraform`), `promtool check config/rules`, `caddy validate` (`caddy:2.11.9-alpine`), and `docker compose config` (`docker-compose.yml` and `docker-compose.prod.yml`).
- `-ScanImages` / `--scan-images`: additionally builds `backend`, `frontend`, and `pipeline` images locally and runs blocking `trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1` using the persistent `trivy-cache` Docker volume.

Proceed only when the summary table reports `Failed: 0`.

---

## Step 2: Make GHCR Container Packages Public

The Core VM pulls container images anonymously from `ghcr.io/<owner>/<repo>/{backend,frontend,pipeline}` without storing a GitHub Personal Access Token on the VM.

After the first green `CI` run on `main` pushes images:

1. Open GitHub -> your profile or org -> **Packages**.
2. Open each of the three packages: `backend`, `frontend`, `pipeline`.
3. Under **Package settings** -> **Danger Zone** -> **Change package visibility**, set visibility to **Public**.

---

## Step 3: Run Read-Only Azure Preflight

Check subscription status, RBAC permissions, Entra ID app-registration policy, Azure Policy allowed-locations restrictions (common on Azure for Students), `Standard_B2s` / `Standard_B1s` availability, vCPU quotas, and required Resource Providers.

Using native Azure CLI:

```bash
az login
./ops/azure-preflight.sh westeurope
```

Using Docker (no local `az` install required):

```bash
docker run --rm -it \
  -v "${PWD}:/work:ro" -w /work \
  mcr.microsoft.com/azure-cli \
  bash -c 'az login --use-device-code && ./ops/azure-preflight.sh westeurope'
```

Flag/argument notes:

- Positional argument `westeurope`: target Azure region. If Azure Policy blocks `westeurope` on your subscription, re-run with an allowed region (for example `northeurope` or `francecentral`) and use that same region in `terraform/bootstrap/terraform.tfvars`.
- Quota check requires at least 4 free vCPUs in `Total Regional vCPUs` and `Standard BS Family vCPUs` for Core (`Standard_B2s`, 2 vCPUs) + 2 Target VMs (`Standard_B1s`, 1 vCPU each), or 3 free vCPUs for Core + 1 Target VM (`target_vm_count = 1`).
- If Entra ID reports `allowedToCreateApps = false`, set `manage_github_oidc = false` in Step 4.

---

## Step 4: Apply Persistent Bootstrap Stack (`terraform/bootstrap/`)

The bootstrap root creates long-lived governance and state resources:

- `rg-monitoring-tfstate` and a private, versioned, RBAC-only Storage Account (`stmontfstate<suffix>`, container `tfstate`) with firewall rules restricted to your IP.
- `rg-monitoring-platform` (persistent empty Resource Group so Terraform infra CI only needs RG-scoped roles, never subscription-wide Contributor).
- Dual least-privilege Entra ID OIDC Service Principals (`sp-monitoring-cd` and `sp-monitoring-infra`) with federated credentials locked to `ref:refs/heads/main`, `pull_request`, and `environment:production`.
- A monthly FinOps budget alert (`azurerm_consumption_budget_resource_group.app`) notifying at 50% actual, 80% actual, and 100% forecasted spend.

Create and edit `terraform/bootstrap/terraform.tfvars`:

```bash
cp terraform/bootstrap/terraform.tfvars.example terraform/bootstrap/terraform.tfvars
```

Key variables:

- `location`: allowed Azure region confirmed by Step 3 (default `"westeurope"`).
- `operator_ip`: your public IPv4 address (`curl -s https://ifconfig.me`) allowlisted on the tfstate Storage Account firewall.
- `github_repository`: `"<OWNER>/<REPO>"` used to bind OIDC federated credential subjects.
- `manage_github_oidc`: `true` by default. Set to `false` only if your tenant blocks app registration creation; in that case supply pre-created object IDs in `github_cd_principal_id` and `github_infra_principal_id`.
- `monthly_budget_amount`: monthly spending threshold in USD (defaults to `5`, i.e., \$5/mo).
- `alert_emails`: plural list of email addresses, e.g., `["ops@example.com"]`.

Initialize and apply:

```bash
terraform -chdir=terraform/bootstrap init
terraform -chdir=terraform/bootstrap plan -out=bootstrap.tfplan
terraform -chdir=terraform/bootstrap apply bootstrap.tfplan
rm -f terraform/bootstrap/bootstrap.tfplan
```

Generate the partial backend config file for `terraform/infra/` and inspect outputs needed in Steps 5 and 6:

```bash
terraform -chdir=terraform/bootstrap output -raw backend_hcl_snippet > terraform/infra/backend.hcl
terraform -chdir=terraform/bootstrap output
```

Note the values of:

- `tfstate_resource_group_name`
- `tfstate_storage_account_name`
- `tfstate_container_name`
- `app_resource_group_name`
- `github_cd_client_id`
- `github_cd_principal_id`
- `github_infra_client_id`

---

## Step 5: Configure GitHub Repository Variables & `production` Environment

All Azure authentication uses keyless OIDC (`id-token: write`). Do **not** store `AZURE_CREDENTIALS` or static client secrets in GitHub.

1. Go to GitHub repository -> **Settings** -> **Environments** -> **New environment** -> name it `production`.
   - Optionally enable **Required reviewers** so `terraform.yml` `apply` / `destroy` runs require manual approval.
2. Go to **Settings** -> **Secrets and variables** -> **Actions** -> **Variables** and add:

| Variable | Source / Value | Used By |
|---|---|---|
| `AZURE_CD_CLIENT_ID` | `github_cd_client_id` output from bootstrap | `cd.yml` |
| `AZURE_INFRA_CLIENT_ID` | `github_infra_client_id` output from bootstrap | `terraform.yml` |
| `AZURE_TENANT_ID` | `az account show --query tenantId -o tsv` | `cd.yml`, `terraform.yml` |
| `AZURE_SUBSCRIPTION_ID` | `az account show --query id -o tsv` | `cd.yml`, `terraform.yml` |
| `AZURE_RESOURCE_GROUP` | `app_resource_group_name` (`rg-monitoring-platform`) | `cd.yml` |
| `AZURE_CORE_VM_NAME` | `vm-monitoring-core` | `cd.yml` |
| `TFSTATE_RESOURCE_GROUP` | `tfstate_resource_group_name` (`rg-monitoring-tfstate`) | `terraform.yml` |
| `TFSTATE_STORAGE_ACCOUNT` | `tfstate_storage_account_name` output from bootstrap | `terraform.yml` |
| `TFSTATE_CONTAINER` | `tfstate_container_name` (`tfstate`) | `terraform.yml` |

If you run `terraform.yml` (`plan` on PRs or `workflow_dispatch`), also configure the Terraform input variables required by `terraform/infra/variables.tf` (the workflow validates required entries and exports optional ones only when non-empty):

- `TF_VAR_SSH_PUBLIC_KEY` (required): contents of your OpenSSH public key (`ssh-ed25519 ...`).
- `TF_VAR_ALERT_EMAILS` (required): JSON list string, e.g., `["ops@example.com"]`.
- Optional: `TF_VAR_OPERATOR_IP`, `TF_VAR_GITHUB_CD_PRINCIPAL_ID` (`github_cd_principal_id` output from bootstrap), `TF_VAR_OPERATOR_PRINCIPAL_ID`, and `TF_VAR_ADMIN_CIDR`.

> **Remote state firewall note:** `stmontfstate*` sets `network_rules.default_action = "Deny"`. Dynamic GitHub-hosted runner IPs are blocked from reading/writing state unless you allowlist them in `allowed_tfstate_ips` in `terraform/bootstrap/terraform.tfvars`, run `terraform` locally from your allowlisted `operator_ip`, or use a self-hosted runner with a fixed egress IP.

---

## Step 6: Apply Disposable Infrastructure Stack (`terraform/infra/`)

Create and edit `terraform/infra/terraform.tfvars`:

```bash
cp terraform/infra/terraform.tfvars.example terraform/infra/terraform.tfvars
```

Key variables:

- `operator_ip`: your public IPv4 address (allowlisted on Key Vault and backup Storage Account firewalls).
- `ssh_public_key`: OpenSSH public key (`ssh-ed25519`, `ssh-rsa`, or `ecdsa-sha2-nistp256`) installed on Core and Target VMs.
- `alert_emails`: plural list of email addresses for Azure Monitor CPU/memory alerts, e.g., `["ops@example.com"]`.
- `github_cd_principal_id`: `github_cd_principal_id` from Step 4 (grants `Virtual Machine Contributor` strictly on `vm-monitoring-core`).
- `admin_cidr`: optional single IPv4 CIDR (e.g., `"203.0.113.10/32"`) to permit SSH port 22. Leave `""` to keep port 22 closed publicly and use `az vm run-command invoke` / Serial Console.
- `target_vm_count`: `1` (default, 3 vCPUs total) or `2` (4 vCPUs total).

Initialize using the generated `backend.hcl` (which sets `use_azuread_auth = true` — Entra ID RBAC, zero storage keys) and apply:

```bash
terraform -chdir=terraform/infra init -backend-config=backend.hcl
terraform -chdir=terraform/infra plan -out=infra.tfplan
terraform -chdir=terraform/infra apply infra.tfplan
rm -f terraform/infra/infra.tfplan
```

Capture key outputs:

```bash
terraform -chdir=terraform/infra output
```

Note `key_vault_name`, `app_url`, `core_vm_fqdn`, `core_vm_name`, `backup_storage_account_name`, and `target_vm_private_ips`.

---

## Step 7: Seed Key Vault Secrets Out-of-Band

Terraform intentionally creates zero `azurerm_key_vault_secret` resources so secret values never enter `tfstate`.

Run `ops/seed-keyvault-secrets.sh` with the `key_vault_name` output from Step 6:

```bash
KV_NAME="$(terraform -chdir=terraform/infra output -raw key_vault_name)"
./ops/seed-keyvault-secrets.sh "${KV_NAME}"
```

Notes:

- The script passes values via a temporary `0600` file (`az keyvault secret set --file`), so plaintext secrets never appear in process arguments or stdout.
- Required secrets seeded: `postgres-user`, `postgres-password`, `grafana-admin-user`, `grafana-admin-password`, `edge-auth-user`, and `edge-auth-password-hash` (bcrypt hash computed via local `caddy` or Docker `caddy:2.11.9-alpine`).
- Optional secrets (set as env vars before invoking): `TELEGRAM_BOT_TOKEN` and `TELEGRAM_CHAT_ID`. When omitted, Telegram alerting disables cleanly.
- If your workstation IP changed since Step 6, update `operator_ip` or allowlist it on Key Vault temporarily before seeding.

Day-0 handoff to `systemd`:

During cloud-init, the Core VM enables `monitoring-platform.service` with `Restart=on-failure` and `RestartSec=30s`. Before secrets are seeded, `ExecStartPre=/usr/bin/python3 /opt/monitoring/ops/fetch-keyvault-secrets.py` exits non-zero and retries every 30 seconds. As soon as `ops/seed-keyvault-secrets.sh` completes, the next retry fetches all secrets via IMDS into `/run/monitoring/secrets.env` (`0600`, RAM-backed `tmpfs`), pulls the GHCR images, starts Compose, and registers `vm-monitoring-core` and private Target VMs via `/etc/monitoring/targets.json`.

Watch the boot handoff if desired:

```bash
az vm run-command invoke \
  --resource-group rg-monitoring-platform \
  --name vm-monitoring-core \
  --command-id RunShellScript \
  --scripts "systemctl status monitoring-platform.service --no-pager; journalctl -u monitoring-platform.service -n 40 --no-pager"
```

---

## Step 8: End-to-End Live Azure Verification

Set convenience variables:

```bash
APP_URL="$(terraform -chdir=terraform/infra output -raw app_url)"
RG="$(terraform -chdir=terraform/infra output -raw resource_group_name)"
VM="$(terraform -chdir=terraform/infra output -raw core_vm_name)"
BAK_SA="$(terraform -chdir=terraform/infra output -raw backup_storage_account_name)"
BAK_CONTAINER="$(terraform -chdir=terraform/infra output -raw backup_container_name)"
```

### 8.1 Verify IMDS `secrets.env` (`0600`) in RAM `tmpfs`

```bash
az vm run-command invoke \
  --resource-group "${RG}" \
  --name "${VM}" \
  --command-id RunShellScript \
  --scripts "stat -c '%a %U:%G %n' /run/monitoring/secrets.env && df -T /run/monitoring && findmnt -T /srv/monitoring-data"
```

Expected: mode `600`, owner `root:root`, filesystem type `tmpfs` for `/run/monitoring`, and `/srv/monitoring-data` mounted from the Managed Data Disk.

### 8.2 Verify Let's Encrypt HTTPS, `basic_auth` (`401`/`200`), and Blocked Internal Routes (`403`)

```bash
# Unauthenticated API call must return 401
curl -sS -o /dev/null -w 'unauth /api/health -> %{http_code}\n' "${APP_URL}/api/health"

# Authenticated API call must return 200 (prompts for password without storing it in shell history)
EDGE_USER="${EDGE_AUTH_USER:-admin}"
curl -sS -u "${EDGE_USER}" -o /dev/null -w 'auth /api/health -> %{http_code}\n' "${APP_URL}/api/health"

# Internal-only routes must be blocked at the Caddy edge with 403
curl -sS -o /dev/null -w '/api/alerts/webhook -> %{http_code}\n' "${APP_URL}/api/alerts/webhook"
curl -sS -o /dev/null -w '/api/discovery -> %{http_code}\n' "${APP_URL}/api/discovery"
```

Expected: valid TLS certificate (no `-k` flag needed), `401`, `200`, `403`, `403`.

### 8.3 Verify Grafana Native Login & Containers Dashboard

1. Open `${APP_URL}/grafana` in a browser (bypasses Caddy `basic_auth` and uses Grafana native auth).
2. Retrieve credentials securely from Key Vault when needed:
   ```bash
   KV_NAME="$(terraform -chdir=terraform/infra output -raw key_vault_name)"
   az keyvault secret show --vault-name "${KV_NAME}" --name grafana-admin-user --query value -o tsv
   az keyvault secret show --vault-name "${KV_NAME}" --name grafana-admin-password --query value -o tsv
   ```
3. Sign in and confirm the **Cloud-Native Infrastructure & Containers** dashboard renders live container and host metrics.

### 8.4 Verify Private Target VM Scraping & UDR NAT Egress

```bash
az vm run-command invoke \
  --resource-group "${RG}" \
  --name "${VM}" \
  --command-id RunShellScript \
  --scripts "docker exec monitoring-prometheus wget -qO- 'http://127.0.0.1:9090/api/v1/targets' | jq -r '.data.activeTargets[] | \"\(.labels.job) \(.labels.instance) \(.health)\"'"
```

Expected: `node`, `core-node`, `cadvisor`, and `prometheus` targets report `up`, including private Target VM `10.20.2.11:9100`. Confirm the private subnet has zero public IP and reaches HTTPS updates through the Core VM UDR (`rt-private-nat` + `monitoring-nat-docker-user.service`).

### 8.5 Verify Automated PostgreSQL Backup Timer & Blob Upload

Trigger `monitoring-backup.service` manually and confirm a `.sql.gz` blob appears in Azure Blob Storage:

```bash
az vm run-command invoke \
  --resource-group "${RG}" \
  --name "${VM}" \
  --command-id RunShellScript \
  --scripts "systemctl list-timers monitoring-backup.timer --no-pager && systemctl start monitoring-backup.service && journalctl -u monitoring-backup.service -n 20 --no-pager"

az storage blob list \
  --account-name "${BAK_SA}" \
  --container-name "${BAK_CONTAINER}" \
  --auth-mode login \
  --query "[].{name:name,size:properties.contentLength,modified:properties.lastModified}" \
  --output table
```

### 8.6 Verify `cd.yml` & `ops/deploy.sh` Rollback

1. Trigger `.github/workflows/cd.yml` via GitHub Actions -> **CD** -> **Run workflow** (with empty `commit_sha` to deploy `main` HEAD) and confirm the job succeeds with `DEPLOY_STATUS=OK` in stdout.
2. Verify automatic dual rollback (Git SHA + `IMAGE_TAG`) by running `ops/deploy.sh` with a valid commit SHA and a nonexistent tag (`sha-0000000`). Confirm the script rolls back to the previous commit and image tag, brings Compose back up healthy, and exits non-zero (causing `cd.yml` to fail rather than silently succeeding).

---

## Step 9: Pre-Destroy Backup Export & Clean FinOps Teardown

Before destroying ephemeral infrastructure, run a final backup and optionally download it locally:

```bash
RG="$(terraform -chdir=terraform/infra output -raw resource_group_name)"
VM="$(terraform -chdir=terraform/infra output -raw core_vm_name)"
BAK_SA="$(terraform -chdir=terraform/infra output -raw backup_storage_account_name)"
BAK_CONTAINER="$(terraform -chdir=terraform/infra output -raw backup_container_name)"

az vm run-command invoke \
  --resource-group "${RG}" \
  --name "${VM}" \
  --command-id RunShellScript \
  --scripts "systemctl start monitoring-backup.service"

LATEST_BLOB="$(az storage blob list \
  --account-name "${BAK_SA}" \
  --container-name "${BAK_CONTAINER}" \
  --auth-mode login \
  --query "sort_by(@, &properties.lastModified)[-1].name" \
  -o tsv)"

az storage blob download \
  --account-name "${BAK_SA}" \
  --container-name "${BAK_CONTAINER}" \
  --name "${LATEST_BLOB}" \
  --file "./${LATEST_BLOB}" \
  --auth-mode login
```

Destroy **only** `terraform/infra/` to stop all billable compute, disk, IP, and storage charges while keeping `terraform/bootstrap/` (remote state, `rg-monitoring-platform`, OIDC identities, and FinOps budget) intact:

```bash
terraform -chdir=terraform/infra destroy
```

Alternatively, trigger `.github/workflows/terraform.yml` with `action: destroy` in the `production` GitHub Environment.

Do **not** run `terraform -chdir=terraform/bootstrap destroy` unless permanently decommissioning the project and remote state backend. Note that Azure Key Vault has purge protection enabled (7-day soft-delete retention), and `terraform/infra/` uses a random 6-character suffix so a future re-apply succeeds without name collisions.

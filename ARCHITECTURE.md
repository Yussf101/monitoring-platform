# Architecture

> **Platform**: Distributed System & Container Observability Platform
> **Deployment Targets**: Local Docker Compose (dev) & Microsoft Azure Cloud-Native IaC (production)

## Azure Cloud-Native Production Architecture

Production infrastructure is split into two Terraform roots:
- **`terraform/bootstrap/` (persistent)**: `rg-monitoring-tfstate`, RBAC-only remote state Storage Account (`shared_access_key_enabled = false`, TLS 1.2+, versioning, `Deny` firewall), pre-created `rg-monitoring-platform`, dual GitHub Actions OIDC identities (`sp-monitoring-cd`, `sp-monitoring-infra`), and a monthly FinOps budget alert (default $5/mo).
- **`terraform/infra/` (disposable)**: Modular `network`, `security`, `compute`, and `monitoring` modules inside `rg-monitoring-platform` that can be torn down and rebuilt cleanly in minutes.

```mermaid
graph TB
    User["Operator / Browser"] -->|HTTPS :443| PIP["Azure Public IP<br/>*.cloudapp.azure.com"]

    subgraph RG_APP ["rg-monitoring-platform (terraform/infra)"]
        subgraph VNET ["vnet-monitoring (10.20.0.0/16)"]
            subgraph SNET_PUB ["snet-public (10.20.1.0/24) + nsg-public"]
                PIP --> CORE["Core Monitoring VM<br/>Standard_B2s (2 vCPU / 4 GB)<br/>10.20.1.10 + Managed Identity<br/>32 GB Data Disk (/srv/monitoring-data)"]
            end

            subgraph SNET_PRIV ["snet-private (10.20.2.0/24) + nsg-private"]
                T1["Private Target VM 1..2<br/>Standard_B1s (NO Public IP)<br/>Node Exporter :9100"]
            end

            CORE -->|Private Scrape :9100| T1
            T1 -->|UDR 0.0.0.0/0 → 10.20.1.10<br/>nftables + DOCKER-USER NAT| CORE
        end

        KV["Azure Key Vault<br/>RBAC-only + Purge Protection<br/>Firewall: Deny + snet-public"]
        BLOB["Backup Storage Account<br/>pg-backups (14d lifecycle)<br/>RBAC-only + Deny firewall"]
        AZMON["Azure Monitor<br/>CPU > 85% / Mem < 600 MiB"]
    end

    CORE -.->|IMDS Token → /run/monitoring/secrets.env| KV
    CORE -.->|Daily systemd pg_dump via MI| BLOB
    AZMON -.->|Email Alerts| User
```

## Container Stack & Network Segmentation (`docker-compose.prod.yml`)

The Core VM runs **12 hardened containers** within an explicit **3,072 MB** memory budget (leaving ~1 GB headroom on `Standard_B2s`) across three isolated Docker networks:
- **`edge_net` (bridge)**: `caddy`, `frontend`, `backend`, `grafana` — only `caddy` publishes host ports (`80:80`, `443:443`).
- **`monitoring_net` (bridge)**: `backend`, `grafana`, `prometheus`, `alertmanager`, `cadvisor`, `node-exporter`, `metrics-producer` — internal scraping, HTTP SD, and webhook delivery.
- **`data_net` (`internal: true`)**: `backend`, `db`, `kafka`, `metrics-producer`, `metrics-consumer` — zero outbound internet access.

```mermaid
graph LR
    subgraph EDGE ["edge_net"]
        CADDY["Caddy :80/:443"]
        FE["Frontend :8080"]
        BE["Backend :8000"]
        GF["Grafana :3000"]
    end

    subgraph MON ["monitoring_net"]
        PROM["Prometheus :9090"]
        AM["Alertmanager :9093"]
        CADV["cAdvisor :8080"]
        NE["Node Exporter :9100"]
        PROD["Metrics Producer"]
    end

    subgraph DATA ["data_net (internal: true)"]
        DB[("PostgreSQL 16 :5432")]
        KAFKA["Kafka 3.9 :9092"]
        CONS["Metrics Consumer"]
    end

    CADDY --> FE
    CADDY --> BE
    CADDY --> GF
    GF --> PROM
    PROM --> BE
    PROM --> AM
    PROM --> CADV
    PROM --> NE
    AM --> BE
    BE --> DB
    PROD --> PROM
    PROD --> KAFKA
    KAFKA --> CONS
    CONS --> DB
```

## Component Reference (Production Stack)

| Service | Image / Technology | Container | UID:GID | Mem Limit | Networks | Responsibility |
|---|---|---|---|---:|---|---|
| **Caddy** | `caddy:2.11.9-alpine` | `monitoring-caddy` | `0:0` (`NET_BIND_SERVICE`) | 64 MB | `edge_net` | Auto-HTTPS TLS, security headers, `basic_auth`, `403` guard on internal routes |
| **Frontend** | React 19 + `nginx-unprivileged:1.31.11` | `monitoring-frontend` | `101:101` | 32 MB | `edge_net` | Admin SPA served on `:8080` with `read_only` rootfs |
| **Backend** | Python 3.12 + FastAPI | `monitoring-backend` | `10001:10001` | 320 MB | `edge_net`, `monitoring_net`, `data_net` | REST API, Alembic migrations, Prometheus HTTP SD, alert webhook, Telegram |
| **Database** | `postgres:16.8-alpine` | `monitoring-db` | `70:70` | 512 MB | `data_net` | Persistent targets, alerts, and metric snapshots on Managed Data Disk |
| **Prometheus** | `prom/prometheus:v2.55.1` | `monitoring-prometheus` | `65534:65534` | 512 MB | `monitoring_net` | Scrapes targets, cAdvisor, and core node; evaluates node + container rules (15d / 5 GB) |
| **Alertmanager** | `prom/alertmanager:v0.28.1` | `monitoring-alertmanager` | `65534:65534` | 64 MB | `monitoring_net` | Groups, deduplicates, and dispatches firing/resolved alerts to backend webhook |
| **Kafka** | `apache/kafka:3.9.0` (KRaft) | `monitoring-kafka` | `1000:1000` | 768 MB | `data_net` | Broker for `server-metrics` topic (`-Xmx384m -Xms256m`) |
| **Metrics Producer** | Python 3.12 (`kafka-python`) | `monitoring-metrics-producer` | `10001:10001` | 128 MB | `monitoring_net`, `data_net` | Polls Prometheus every 60s, publishes `MetricSnapshot` events to Kafka |
| **Metrics Consumer** | Python 3.12 (`psycopg2`) | `monitoring-metrics-consumer` | `10001:10001` | 128 MB | `data_net` | Batch-consumes Kafka events and inserts into PostgreSQL |
| **Grafana** | `grafana/grafana:11.5.2` | `monitoring-grafana` | `472:472` | 384 MB | `edge_net`, `monitoring_net` | Served at `/grafana` with native login and provisioned fleet/node/container dashboards |
| **cAdvisor** | `gcr.io/cadvisor/cadvisor:v0.49.1` | `monitoring-cadvisor` | container default | 128 MB | `monitoring_net` | Container CPU/memory/restart telemetry under `cap_drop: [ALL]` (no `privileged`) |
| **Node Exporter** | `prom/node-exporter:v1.8.2` | `monitoring-node-exporter` | `nobody` | 32 MB | `monitoring_net` | Core VM host metrics scraped by Prometheus (`core-node` job) |

*Total memory limits: **3,072 MB**. All 12 services enforce `cap_drop: [ALL]`, `no-new-privileges:true`, CPU limits, `json-file` log rotation, `restart: unless-stopped`, and real healthchecks; 11/12 enforce `read_only: true` + `tmpfs` (Kafka excluded due to `/opt/kafka` runtime writes).*

## Security, Secrets & Access Control

- **Zero Secrets in Git or Terraform State**: Terraform creates the Key Vault without any `azurerm_key_vault_secret` resources. `ops/seed-keyvault-secrets.sh` seeds secrets out-of-band via Azure CLI (`--file`).
- **RAM-Only Secret Delivery**: On boot and before every deploy, `ops/fetch-keyvault-secrets.py` authenticates to Azure IMDS (`169.254.169.254`) using the Core VM's System-Assigned Managed Identity, retrieves Key Vault secrets over HTTPS, URL-encodes credentials into `DATABASE_URL`/`PIPELINE_DATABASE_URL`, and atomically writes `/run/monitoring/secrets.env` (`0600`) inside RAM `tmpfs`.
- **Verbatim Secret Injection**: `docker-compose.prod.yml` mounts `secrets.env` with `env_file[].format: raw` so `$` characters inside Caddy bcrypt hashes and complex passwords are never interpolated by Docker Compose.
- **Edge Route Isolation (`caddy/Caddyfile`)**:
  - `/api/alerts/webhook*` and `/api/discovery*` return HTTP **`403`** at the edge before authentication.
  - `/grafana` and `/grafana/*` bypass Caddy `basic_auth` and use Grafana native login.
  - `/api/*`, `/docs*`, `/redoc*`, `/openapi.json`, and `/` require Caddy `basic_auth` and attach `Strict-Transport-Security`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, and `Referrer-Policy: no-referrer` while stripping the `Server` header.

## Data Flow: Target Management

```mermaid
sequenceDiagram
    participant User
    participant Frontend as React Frontend
    participant Backend as FastAPI Backend
    participant DB as PostgreSQL
    participant Prom as Prometheus
    participant NE as Node Exporter

    User->>Frontend: Add target (name, IP, port)
    Frontend->>Backend: POST /api/targets
    Backend->>DB: INSERT INTO targets
    DB-->>Backend: Target record (id, is_active=true)
    Backend-->>Frontend: 201 Created + TargetRead

    Note over Prom: Every 30 seconds (internal monitoring_net)
    Prom->>Backend: GET /api/discovery
    Backend->>DB: SELECT * FROM targets WHERE is_active
    DB-->>Backend: Active targets list
    Backend-->>Prom: HTTP SD JSON response

    Prom->>NE: Scrape :9100/metrics
```

## Data Flow: Alerting Pipeline (Node & Container Alerts)

Both target VM alerts (`target_id` set) and container/infrastructure alerts (`scope: infrastructure`, `target_id = NULL`, `source_label` set) flow through the same pipeline with independent deduplication and resolution.

```mermaid
sequenceDiagram
    participant SRC as Node Exporter / cAdvisor
    participant Prom as Prometheus
    participant AM as Alertmanager
    participant Backend as FastAPI Backend
    participant DB as PostgreSQL
    participant TG as Telegram Bot

    SRC->>Prom: Host & container metrics
    Prom->>Prom: Evaluate node_alerts.yml & container_alerts.yml

    alt Alert fires
        Prom->>AM: Fire alert (alertname, severity, instance/container, scope)
        AM->>Backend: POST /api/alerts/webhook (internal monitoring_net)
        Backend->>DB: Match target_id OR set target_id=NULL + source_label
        Backend->>DB: INSERT INTO alerts (deduplicated)
        Backend->>TG: Send FIRING notification (if configured)
    end

    alt Alert resolves
        Prom->>AM: Resolve alert
        AM->>Backend: POST /api/alerts/webhook (status=resolved)
        Backend->>DB: UPDATE alert SET status='resolved', resolved_at=now()
        Backend->>TG: Send RESOLVED notification (if configured)
    end
```

## Data Flow: Metrics Pipeline (Kafka)

```mermaid
sequenceDiagram
    participant Prom as Prometheus
    participant Producer as Metrics Producer
    participant Kafka as Kafka Broker
    participant Consumer as Metrics Consumer
    participant DB as PostgreSQL

    Note over Producer: Every 60 seconds (POLL_INTERVAL)
    Producer->>Prom: GET /api/v1/query (CPU, memory, disk, load, network)
    Prom-->>Producer: Query results per instance
    Producer->>Kafka: Publish MetricSnapshot to "server-metrics"

    Kafka-->>Consumer: Batch of messages (BATCH_SIZE=50)
    Consumer->>DB: Map instance → target_id
    Consumer->>DB: Batch INSERT INTO metric_snapshots
```

## Database Schema

```mermaid
erDiagram
    targets {
        int id PK
        string name
        string ip_address
        int port
        string os_type
        string environment
        string ssh_user
        boolean is_active
        datetime created_at
        datetime updated_at
    }

    alerts {
        int id PK
        int target_id FK "nullable (NULL for infrastructure/container alerts)"
        string source_label "nullable (e.g. container/job label)"
        string alert_name
        string severity
        string status
        text message
        datetime fired_at
        datetime resolved_at
        datetime created_at
    }

    metric_snapshots {
        int id PK
        int target_id FK
        string instance
        float cpu_usage_percent
        float memory_usage_percent
        float disk_usage_percent
        float load_1m
        float memory_total_bytes
        float memory_available_bytes
        float disk_total_bytes
        float disk_free_bytes
        float network_receive_rate
        float network_transmit_rate
        datetime recorded_at
        datetime created_at
    }

    targets ||--o{ alerts : "triggers"
    targets ||--o{ metric_snapshots : "records"
```

## Shift-Left CI/CD & Atomic Rollback

- **`.github/workflows/ci.yml`**: 5 blocking jobs (`security-static`, `terraform-validate`, `backend-lint-test`, `frontend-lint-test-build`, `container-build-scan-push`). Images are scanned locally with `trivy image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1` **before** pushing immutable `sha-<short>` and `latest` tags to `ghcr.io` on `main`.
- **`.github/workflows/cd.yml`**: Triggered after `CI` succeeds on `main` (or via manual `workflow_dispatch`). Authenticates via keyless Entra ID OIDC (`sp-monitoring-cd`, scoped strictly to Core VM), invokes `ops/deploy.sh` via `az vm run-command invoke`, and checks a fail-closed `[stdout]` `DEPLOY_STATUS=OK` sentinel. If healthchecks or Caddy edge probes (`401`/`403`) fail, `ops/deploy.sh` atomically rolls back both Git checkout and `IMAGE_TAG`.
- **`.github/workflows/terraform.yml`**: Static validation + Conftest on PRs; OIDC `terraform plan` + Conftest on `tfplan.json`; manual `workflow_dispatch` (`plan | apply | destroy`) gated by GitHub `production` environment.

## Key Design Decisions

| Decision | Choice | Rationale |
|---|---|---|
| **Compute Topology** | Docker Compose on Azure VMs (Core `B2s` + Private Target `B1s`) | Fits full observability stack inside ~USD 35–40/mo (or ~USD 0.05/mo torn down) without AKS control-plane/node overhead |
| **Terraform Split** | Persistent `bootstrap/` vs. disposable `infra/` | Enables clean `terraform destroy` of VMs/VNet without losing remote state storage, OIDC federation, or budget alerts |
| **Private Egress** | UDR → Core VM `nftables` + `DOCKER-USER` MASQUERADE | Zero-cost private-subnet egress for Target VM `apt` updates instead of a ~USD 35/mo Azure NAT Gateway |
| **Secret Management** | Azure Key Vault + Managed Identity IMDS → `tmpfs` | Zero static cloud secrets, zero plaintext secrets on disk or in Terraform state |
| **Edge Proxy** | Caddy 2 (`basic_auth` + `403` internal blocking) | Automatic Let's Encrypt HTTPS, clean same-origin routing, and zero exposure of internal webhooks/SD |
| **Service Discovery** | Prometheus HTTP SD (`http_sd_configs`) | Zero-downtime target registration without Prometheus restarts |
| **Message Broker** | Apache Kafka 3.9 (KRaft mode) | Decouples scraping from PostgreSQL writes without ZooKeeper overhead |
| **CI/CD Auth** | Dual Least-Privilege Entra ID OIDC Service Principals | Separates VM-only CD permissions from RG-scoped Terraform permissions with zero static credentials |

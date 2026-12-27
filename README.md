# Multi-VM Monitoring Platform

> Cloud-native distributed observability platform deployed on Microsoft Azure with Terraform IaC, hardened containers, centralized Key Vault secrets, and Shift-Left CI/CD.

[![CI](https://github.com/Yussf101/monitoring-platform/actions/workflows/ci.yml/badge.svg)](https://github.com/Yussf101/monitoring-platform/actions/workflows/ci.yml)
[![Azure](https://img.shields.io/badge/Microsoft_Azure-VNet%20%7C%20Key_Vault%20%7C%20OIDC-0078D4?logo=microsoftazure&logoColor=white)](docs/azure-deployment-runbook.md)
[![Terraform](https://img.shields.io/badge/Terraform-1.10-7B42BC?logo=terraform&logoColor=white)](terraform/)
[![Docker Compose](https://img.shields.io/badge/Docker_Compose-12_prod_services-2496ED?logo=docker&logoColor=white)](docker-compose.prod.yml)
[![Python](https://img.shields.io/badge/Python-3.12-3776AB?logo=python&logoColor=white)](https://www.python.org/)
[![React](https://img.shields.io/badge/React-19-61DAFB?logo=react&logoColor=black)](https://react.dev/)

[![observability](https://img.shields.io/badge/observability-333333)](https://github.com/topics/observability)
[![prometheus](https://img.shields.io/badge/prometheus-e6522c?logo=prometheus&logoColor=white)](https://github.com/topics/prometheus)
[![grafana](https://img.shields.io/badge/grafana-F46800?logo=grafana&logoColor=white)](https://github.com/topics/grafana)
[![fastapi](https://img.shields.io/badge/fastapi-009688?logo=fastapi&logoColor=white)](https://github.com/topics/fastapi)
[![kafka](https://img.shields.io/badge/kafka-231F20?logo=apachekafka&logoColor=white)](https://github.com/topics/kafka)
[![caddy](https://img.shields.io/badge/caddy-1F88C0?logo=caddy&logoColor=white)](caddy/Caddyfile)
[![trivy](https://img.shields.io/badge/trivy-1904DA?logo=aquasecurity&logoColor=white)](ops/run-security-gates.sh)
[![opa](https://img.shields.io/badge/OPA%2FConftest-7D9199?logo=openpolicyagent&logoColor=white)](policy/terraform/)

---

## Overview

A distributed infrastructure and container observability platform originally built as a 2nd-year (2A) PFA project at INSEA (Data & Software Engineering) in partnership with Orange Maroc, upgraded for production cloud-native deployment on Microsoft Azure. It replaces a [previous manual monitoring stack](https://github.com/Yussf101/Monitoring-Stack-with-Grafana) with an automated, API-driven, security-hardened platform.

## Features

- **Dynamic Target Management**: Register or remove monitored Linux VMs via REST API. Prometheus updates scrape targets automatically via HTTP Service Discovery (`/api/discovery`) with zero restarts.
- **Metrics Data Pipeline**: Scraped metrics flow from Prometheus through Apache Kafka (KRaft) into PostgreSQL for historical retention and trend queries.
- **Node & Container Alerting**: Prometheus evaluates both host (`node_alerts.yml`) and container (`container_alerts.yml` via cAdvisor) alert rules, routing through Alertmanager to a FastAPI webhook for PostgreSQL persistence and Telegram notifications.
- **Cloud-Native Azure IaC**: Modular, split Terraform (`terraform/bootstrap/` persistent state & OIDC vs. `terraform/infra/` disposable workloads) provisioning an Azure VNet (`snet-public` + `snet-private`), strict NSGs, zero-public-IP private Target VMs with UDR NAT egress, Azure Monitor alerts, and a $5/mo FinOps budget alert.
- **Centralized Secrets & Hardened Runtime**: Azure Key Vault (RBAC-only, purge protection, `Deny` firewall) seeded out-of-band; Core VM fetches secrets via Managed Identity IMDS into RAM-only `tmpfs` (`/run/monitoring/secrets.env`, `0600`). All containers run with pinned tags, non-root numeric UIDs, `cap_drop: [ALL]`, `no-new-privileges:true`, `read_only: true`, segmented Docker networks, and Caddy edge TLS (`basic_auth` + HTTP `403` on internal routes).
- **Resilience & Automated Backups**: Dedicated 32 GB Azure Managed Data Disk (`/srv/monitoring-data`), daily `systemd` PostgreSQL dumps to RBAC-authenticated Azure Blob Storage (14-day retention), and atomic Git SHA + image tag rollback on deploy failure.
- **Shift-Left Security & Keyless OIDC CI/CD**: Blocking gates (`gitleaks`, `pip-audit`, `bandit`, `ruff`, `hadolint`, `shellcheck`, `trivy config`, `trivy image`, OPA/Conftest, `promtool`) and keyless GitHub Actions → Azure Entra ID OIDC workflows for Terraform and CD.

## Tech Stack

- **Cloud & IaC**: Microsoft Azure (VNet, NSG, UDR, Key Vault, Blob Storage, Managed Identity, Azure Monitor), Terraform 1.10, OPA/Conftest, Ansible
- **Edge & Runtime**: Caddy 2.11 (auto-HTTPS, security headers, `basic_auth`), Docker Compose (12 hardened prod services, 3,072 MB budget)
- **Backend & Frontend**: Python 3.12, FastAPI, SQLAlchemy (asyncpg), Alembic, React 19, Vite, shadcn/ui, Nginx unprivileged
- **Database & Streaming**: PostgreSQL 16.8, Apache Kafka 3.9.0 (KRaft mode)
- **Observability**: Prometheus v2.55.1, Alertmanager v0.28.1, Grafana 11.5.2, cAdvisor v0.49.1, Node Exporter v1.8.2
- **Security & CI/CD**: GitHub Actions (OIDC + GHCR), Gitleaks, Trivy, Bandit, pip-audit, Hadolint, ShellCheck

## Architecture

Production deploys on Azure inside a segmented VNet (`10.20.0.0/16`) with a single public entry point (Caddy TLS `:443`) and private, zero-public-IP Linux targets.

```mermaid
graph TB
    User["Operator Browser"] -->|HTTPS :443| Caddy["Caddy TLS Edge<br/>basic_auth + 403 internal"]

    subgraph Azure ["Azure VNet (10.20.0.0/16)"]
        subgraph PubSubnet ["snet-public (10.20.1.0/24) — Core Monitoring VM (Standard_B2s)"]
            Caddy -->|edge_net| FE["Frontend (Nginx :8080)"]
            Caddy -->|edge_net| BE["FastAPI Backend (:8000)"]
            Caddy -->|edge_net| GF["Grafana (:3000 /grafana)"]

            PROM["Prometheus (:9090)"] -->|HTTP SD| BE
            PROM -->|Rules| AM["Alertmanager (:9093)"]
            AM -->|Webhook| BE
            PROM -->|Scrape| CADV["cAdvisor (:8080)"]
            PROM -->|Scrape| NE_CORE["Node Exporter (:9100)"]
            GF -->|Query| PROM

            PROD["Metrics Producer"] -->|Query| PROM
            PROD -->|Publish| KAFKA["Kafka KRaft (:9092)"]
            KAFKA -->|Consume| CONS["Metrics Consumer"]
            CONS -->|Batch Insert| DB[("PostgreSQL 16<br/>Managed Data Disk")]
            BE -->|CRUD| DB
        end

        subgraph PrivSubnet ["snet-private (10.20.2.0/24) — No Public IP"]
            T1["Target VM(s) (Standard_B1s)<br/>Node Exporter :9100"]
        end

        PROM -->|Private Scrape :9100| T1
    end

    KV["Azure Key Vault (RBAC)"] -.->|Managed Identity IMDS → tmpfs| PubSubnet
    DB -.->|Daily pg_dump via MI| BLOB["Azure Blob Storage<br/>(pg-backups, 14d)"]
    BE -->|Alerts| TG["Telegram Bot"]
```

*See [ARCHITECTURE.md](ARCHITECTURE.md) for segmented Docker networks, memory budgets, data flow diagrams, and database schema.*

## UI & Grafana Dashboards

### Monitoring Platform Web Application (React + Vite)

| Overview Dashboard | Monitored Targets Management |
| :---: | :---: |
| ![Dashboard Overview](docs/images/screen_dashboard.png) | ![Targets Management](docs/images/screen_targets.png) |
| *Real-time node telemetry, cluster health KPIs, and active incidents stream* | *Target inventory with live scrape status, search/filter, and quick actions* |

| Target Registration Modal | Incident History & Audit |
| :---: | :---: |
| ![Add Target Modal](docs/images/screen_add_target.png) | ![Alerts History](docs/images/screen_alerts.png) |
| *Dynamic discovery target enrollment with IPv4 validation* | *Multi-criteria alert history filterable by status (Firing/Resolved) and severity* |

### Grafana Observability Dashboards

| Fleet Metrics Overview | Node Deep-Dive Telemetry |
| :---: | :---: |
| ![Grafana Main](docs/images/screen_grafana_main.png) | ![Grafana Node Metrics](docs/images/screen_grafana_advanced.png) |
| *Cluster-wide metrics overview and scrape target connectivity* | *Detailed CPU, memory allocation, disk I/O, and network traffic* |

### Real-Time Alert Notifications & API

| Telegram Alerting Bot | Interactive OpenAPI Documentation |
| :---: | :---: |
| ![Telegram Alerts](docs/images/screen_telegram.png) | ![Swagger UI Docs](docs/images/screen_swagger.png) |
| *Instant FIRING and RESOLVED alert notifications dispatched to Telegram* | *Interactive Swagger UI available at `/docs` for direct endpoint exploration* |

### Cloud Infrastructure & CI/CD *(Planned Screenshots)*

<!-- Replace the placeholders below after your first Azure deploy and CI push -->

| Azure VNet & Resource Group Topology | Live HTTPS Grafana Containers Dashboard (cAdvisor) |
| :---: | :---: |
| `<!-- TODO: Add docs/images/screen_azure_topology.png -->`<br/>*Azure Portal topology (`vnet-monitoring`, `snet-public`, `snet-private`, Key Vault, Blob backups)* | `<!-- TODO: Add docs/images/screen_grafana_containers.png -->`<br/>*Provisioned `Cloud-Native Infrastructure & Containers` dashboard over Let's Encrypt HTTPS* |

| Shift-Left Security & OIDC CI/CD Pipeline |
| :---: |
| `<!-- TODO: Add docs/images/screen_ci_security_gates.png -->`<br/>*GitHub Actions run showing Gitleaks, Trivy, OPA/Conftest, Bandit, Hadolint, and GHCR push* |

## Getting Started

### Local Development

**Prerequisites:** Docker & Docker Compose (v2.30+), optional Telegram Bot token (`@BotFather`).

```bash
git clone https://github.com/Yussf101/monitoring-platform.git
cd monitoring-platform
cp .env.example .env
# Edit .env with your local credentials (never commit .env)
docker compose up -d
```

Local services (internal ports bound to `127.0.0.1`):
- **Frontend UI**: http://localhost:3000
- **Backend API Docs**: http://127.0.0.1:8000/docs
- **Prometheus**: http://127.0.0.1:9090
- **Grafana**: http://localhost:3001
- **Alertmanager**: http://127.0.0.1:9093

To provision Node Exporter on external VMs via Ansible:
```bash
docker compose --profile provision run --rm ansible
```

### Local Shift-Left Security Gates

Run the full blocking security suite locally (mirrors `.github/workflows/ci.yml`):

```powershell
# Windows (PowerShell 5.1+)
powershell -ExecutionPolicy Bypass -File .\ops\run-security-gates.ps1 -ScanImages
```

```bash
# Linux / macOS / WSL2
./ops/run-security-gates.sh --scan-images
```

### Azure Production Deployment

Follow the complete 9-step operator guide in [docs/azure-deployment-runbook.md](docs/azure-deployment-runbook.md) covering:
1. Read-only Azure preflight (`ops/azure-preflight.sh` — allowed regions & VM quotas)
2. Persistent bootstrap (`terraform/bootstrap/` — RBAC remote state, OIDC identities, $5/mo budget alert)
3. Disposable workload infra (`terraform/infra/` — VNet, NSGs, Key Vault, Core + Private Target VMs, Azure Monitor)
4. Out-of-band Key Vault secret seeding (`ops/seed-keyvault-secrets.sh`)
5. Live TLS/auth/backup/rollback verification and clean FinOps teardown (`terraform destroy`)

## Environment Variables

| Variable | Required | Description |
|---|---|---|
| `POSTGRES_USER` | Yes | PostgreSQL username |
| `POSTGRES_PASSWORD` | Yes | PostgreSQL password |
| `POSTGRES_DB` | Yes | PostgreSQL database name |
| `DATABASE_URL` | Yes | Async backend DSN (`postgresql+asyncpg://...`) |
| `PIPELINE_DATABASE_URL` | Yes | Sync pipeline DSN (`postgresql://...`) |
| `CORS_ORIGINS` | Yes | Comma-separated allowed frontend origins |
| `GF_SECURITY_ADMIN_USER` | Yes | Grafana administrator username |
| `GF_SECURITY_ADMIN_PASSWORD` | Yes | Grafana administrator password |
| `BACKEND_PORT` | Yes | FastAPI server port (default: `8000`) |
| `KAFKA_BOOTSTRAP_SERVERS` | Yes | Kafka broker address (default: `kafka:9092`) |
| `TELEGRAM_BOT_TOKEN` | No | Telegram Bot API token (empty disables Telegram) |
| `TELEGRAM_CHAT_ID` | No | Telegram chat ID for alert notifications |

*In production, runtime secrets are never stored in `.env` — `ops/fetch-keyvault-secrets.py` renders them from Azure Key Vault into RAM-only `/run/monitoring/secrets.env` (`0600`).*

## Project Structure

```text
monitoring-platform/
├── backend/                     # FastAPI control plane, Alembic migrations & pytest suite
├── frontend/                    # React 19 + Vite dashboard (unprivileged Nginx :8080)
├── pipeline/                    # Kafka producer & consumer for metric persistence
├── caddy/                       # Production Caddyfile (auto-HTTPS, basic_auth, 403 internal guard)
├── prometheus/                  # Scrape config (HTTP SD, cAdvisor, node) & alert rules
├── alertmanager/                # Alertmanager routing & webhook dispatcher
├── grafana/                     # Provisioned datasources & dashboards (fleet, node, containers)
├── terraform/
│   ├── bootstrap/               # Persistent tfstate storage, OIDC SPs & FinOps budget
│   └── infra/                   # Modular Azure VNet, NSGs, Key Vault, VMs & Azure Monitor
├── policy/terraform/            # OPA/Conftest Rego security guardrails & unit tests
├── ops/                         # Key Vault IMDS fetcher, secret seeder, backup, deploy/rollback, gates
├── ansible/                     # Containerized non-root Ansible runner for Node Exporter
├── .github/workflows/           # Blocking CI, keyless OIDC CD & Terraform plan/apply workflows
├── docs/
│   ├── azure-deployment-runbook.md
│   └── images/                  # Dashboard & architecture screenshots
├── docker-compose.yml           # Local development stack (pinned tags, 127.0.0.1 internal ports)
├── docker-compose.prod.yml      # Hardened 12-service production stack (3,072 MB budget)
├── ARCHITECTURE.md              # Cloud & container architecture, network isolation, DB schema
└── API.md                       # Complete REST API reference
```

## API Reference

Interactive OpenAPI docs are served at `/docs` (behind Caddy `basic_auth` in production). See [API.md](API.md) for full request/response schemas.

Main endpoints:
- `GET /api/health` — Liveness probe (`200 OK`)
- `GET /api/targets` / `POST /api/targets` — Target inventory management
- `GET /api/discovery` — Prometheus HTTP SD *(internal only; `403` at Caddy edge)*
- `GET /api/alerts` / `POST /api/alerts/webhook` — Node & container alert history *(webhook `403` at Caddy edge)*
- `GET /api/metrics/latest` / `history` / `summary` — Historical metric queries

## Documentation

- [Architecture & Security Design](ARCHITECTURE.md)
- [REST API Reference](API.md)
- [Azure Deployment Runbook](docs/azure-deployment-runbook.md)

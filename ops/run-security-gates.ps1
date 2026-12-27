[CmdletBinding()]
param(
    [switch]$ScanImages
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$Results = New-Object System.Collections.Generic.List[object]

function Add-GateResult {
    param(
        [Parameter(Mandatory = $true)][string]$Gate,
        [Parameter(Mandatory = $true)][bool]$Passed,
        [string]$Detail = ''
    )

    $status = if ($Passed) { 'PASS' } else { 'FAIL' }
    $Results.Add([pscustomobject]@{
        Gate   = $Gate
        Status = $status
        Detail = $Detail
    }) | Out-Null

    if ($Passed) {
        Write-Host "[PASS] $Gate" -ForegroundColor Green
    } else {
        Write-Host "[FAIL] $Gate - $Detail" -ForegroundColor Red
    }
}

function Invoke-Gate {
    param(
        [Parameter(Mandatory = $true)][string]$Gate,
        [Parameter(Mandatory = $true)][scriptblock]$Command
    )

    Write-Host "`n--- Running gate: $Gate ---" -ForegroundColor Cyan
    $global:LASTEXITCODE = 0
    try {
        & $Command
        $exitCode = $LASTEXITCODE
        if ($exitCode -eq 0) {
            Add-GateResult -Gate $Gate -Passed $true -Detail 'exit 0'
        } else {
            Add-GateResult -Gate $Gate -Passed $false -Detail "exit $exitCode"
        }
    } catch {
        Add-GateResult -Gate $Gate -Passed $false -Detail $_.Exception.Message
    }
}

docker info *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Error 'Docker daemon is not reachable. Start Docker Desktop manually and re-run ops/run-security-gates.ps1.'
    exit 1
}

$RepoMount = "${RepoRoot}:/repo:ro"
$CaddyMount = (Join-Path $RepoRoot 'caddy\Caddyfile') + ':/etc/caddy/Caddyfile:ro'
$PromMount = (Join-Path $RepoRoot 'prometheus') + ':/etc/prometheus:ro'

Invoke-Gate -Gate 'gitleaks (full history)' -Command {
    docker run --rm -v $RepoMount ghcr.io/gitleaks/gitleaks:v8.30.1 `
        detect --source /repo --log-opts='--all' --redact --exit-code 1
}

Invoke-Gate -Gate 'pip-audit (backend)' -Command {
    docker run --rm -v $RepoMount python:3.12.16-slim-trixie `
        sh -c 'pip install --quiet --no-cache-dir pip-audit && pip-audit -r /repo/backend/requirements.txt'
}

Invoke-Gate -Gate 'pip-audit (pipeline)' -Command {
    docker run --rm -v $RepoMount python:3.12.16-slim-trixie `
        sh -c 'pip install --quiet --no-cache-dir pip-audit && pip-audit -r /repo/pipeline/requirements.txt'
}

Invoke-Gate -Gate 'bandit (-ll)' -Command {
    docker run --rm -v $RepoMount -w /repo python:3.12.16-slim-trixie `
        sh -c 'pip install --quiet --no-cache-dir bandit && bandit -ll -r backend/app pipeline ops'
}

Invoke-Gate -Gate 'ruff (backend/pipeline/ops)' -Command {
    docker run --rm -v $RepoMount -w /repo python:3.12.16-slim-trixie `
        sh -c 'pip install --quiet --no-cache-dir ruff && ruff check --no-cache --config backend/pyproject.toml backend/ pipeline/ ops/'
}

Invoke-Gate -Gate 'hadolint (3 Dockerfiles)' -Command {
    $dockerfiles = @('backend/Dockerfile', 'frontend/Dockerfile', 'pipeline/Dockerfile')
    $failed = 0
    foreach ($df in $dockerfiles) {
        Write-Host "Linting $df"
        docker run --rm -v $RepoMount --entrypoint hadolint hadolint/hadolint:v2.14.0-alpine "/repo/$df"
        if ($LASTEXITCODE -ne 0) {
            $failed = $LASTEXITCODE
        }
    }
    $global:LASTEXITCODE = $failed
}

Invoke-Gate -Gate 'shellcheck (entrypoint + ops/*.sh)' -Command {
    $shellScripts = @('backend/entrypoint.sh')
    $opsScripts = Get-ChildItem -Path (Join-Path $RepoRoot 'ops') -Filter '*.sh' -File | Sort-Object Name
    foreach ($script in $opsScripts) {
        $shellScripts += ('ops/' + $script.Name)
    }
    docker run --rm -v $RepoMount -w /repo koalaman/shellcheck:v0.11.0 @shellScripts
}

Invoke-Gate -Gate 'trivy config (HIGH,CRITICAL)' -Command {
    docker run --rm -v $RepoMount -v trivy-cache:/root/.cache `
        aquasec/trivy:0.61.1 config --severity HIGH,CRITICAL --exit-code 1 /repo
}

Invoke-Gate -Gate 'terraform fmt -check' -Command {
    docker run --rm -v $RepoMount --entrypoint terraform hashicorp/terraform:1.10.4 `
        fmt -check -recursive /repo/terraform
}

Invoke-Gate -Gate 'terraform validate (bootstrap)' -Command {
    docker run --rm -v $RepoMount --entrypoint sh hashicorp/terraform:1.10.4 `
        -c 'cp -r /repo/terraform/bootstrap /tmp/tf && terraform -chdir=/tmp/tf init -backend=false -input=false && terraform -chdir=/tmp/tf validate'
}

Invoke-Gate -Gate 'terraform validate (infra)' -Command {
    docker run --rm -v $RepoMount --entrypoint sh hashicorp/terraform:1.10.4 `
        -c 'cp -r /repo/terraform/infra /tmp/tf && terraform -chdir=/tmp/tf init -backend=false -input=false && terraform -chdir=/tmp/tf validate'
}

Invoke-Gate -Gate 'conftest verify (policy/terraform)' -Command {
    docker run --rm -v $RepoMount -w /repo openpolicyagent/conftest:v0.71.1 `
        verify --policy policy/terraform
}

Invoke-Gate -Gate 'conftest test (bootstrap + infra)' -Command {
    docker run --rm -v $RepoMount -w /repo openpolicyagent/conftest:v0.71.1 `
        test --policy policy/terraform terraform/bootstrap terraform/infra
}

Invoke-Gate -Gate 'promtool check config' -Command {
    docker run --rm -v $PromMount --entrypoint promtool prom/prometheus:v2.55.1 `
        check config /etc/prometheus/prometheus.yml
}

Invoke-Gate -Gate 'promtool check rules' -Command {
    docker run --rm -v $PromMount --entrypoint sh prom/prometheus:v2.55.1 `
        -c 'promtool check rules /etc/prometheus/alerts/*.yml'
}

Invoke-Gate -Gate 'caddy validate (2.11.9-alpine)' -Command {
    docker run --rm -v $CaddyMount `
        -e 'SITE_ADDRESS=monitoring.example.com' `
        -e 'EDGE_AUTH_USER=admin' `
        -e 'EDGE_AUTH_PASSWORD_HASH=$2a$14$dummyhashdummyhashdummyhashdummyhashdummyhashdummyhash' `
        caddy:2.11.9-alpine caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
}

Invoke-Gate -Gate 'docker compose config (dev + prod)' -Command {
    $failed = 0
    $tempSecretsFile = $null
    Push-Location $RepoRoot
    $savedEnv = @{
        SECRETS_FILE = $env:SECRETS_FILE
        SITE_ADDRESS = $env:SITE_ADDRESS
        IMAGE_REPO   = $env:IMAGE_REPO
        IMAGE_TAG    = $env:IMAGE_TAG
        DATA_DIR     = $env:DATA_DIR
    }
    try {
        docker compose -f docker-compose.yml config --quiet
        if ($LASTEXITCODE -ne 0) {
            $failed = $LASTEXITCODE
        }

        if (-not (Test-Path -Path 'docker-compose.prod.yml')) {
            Write-Host 'ERROR: docker-compose.prod.yml not found.' -ForegroundColor Red
            $failed = 1
        } else {
            $tempSecretsFile = [System.IO.Path]::GetTempFileName()
            $dummySecrets = @(
                'POSTGRES_USER=monitoring'
                'POSTGRES_PASSWORD=placeholder-password'
                'POSTGRES_DB=monitoring_platform'
                'GF_SECURITY_ADMIN_USER=monitoring_admin'
                'GF_SECURITY_ADMIN_PASSWORD=placeholder-password'
                'EDGE_AUTH_USER=admin'
                'EDGE_AUTH_PASSWORD_HASH=$2a$14$dummyhashdummyhashdummyhashdummyhashdummyhashdummyhash'
                'DATABASE_URL=postgresql+asyncpg://monitoring:placeholder-password@db:5432/monitoring_platform'
                'PIPELINE_DATABASE_URL=postgresql://monitoring:placeholder-password@db:5432/monitoring_platform'
                'TELEGRAM_BOT_TOKEN='
                'TELEGRAM_CHAT_ID='
            ) -join "`n"
            [System.IO.File]::WriteAllText($tempSecretsFile, $dummySecrets + "`n", (New-Object System.Text.UTF8Encoding($false)))

            $env:SECRETS_FILE = $tempSecretsFile
            $env:SITE_ADDRESS = 'monitoring.example.com'
            $env:IMAGE_REPO = 'ghcr.io/example/monitoring-platform-v2'
            $env:IMAGE_TAG = 'latest'
            $env:DATA_DIR = '/srv/monitoring-data'

            docker compose -f docker-compose.prod.yml config --quiet
            if ($LASTEXITCODE -ne 0) {
                $failed = $LASTEXITCODE
            }
        }
    } finally {
        if ($null -ne $tempSecretsFile -and (Test-Path -LiteralPath $tempSecretsFile)) {
            Remove-Item -LiteralPath $tempSecretsFile -Force -ErrorAction SilentlyContinue
        }
        foreach ($key in $savedEnv.Keys) {
            if ($null -eq $savedEnv[$key]) {
                Remove-Item -Path ("Env:" + $key) -ErrorAction SilentlyContinue
            } else {
                Set-Item -Path ("Env:" + $key) -Value $savedEnv[$key]
            }
        }
        Pop-Location
    }
    $global:LASTEXITCODE = $failed
}

if ($ScanImages) {
    $services = @('backend', 'frontend', 'pipeline')
    foreach ($svc in $services) {
        $tag = "monitoring-local/${svc}:scan"
        Invoke-Gate -Gate "docker build + trivy image ($svc)" -Command {
            $contextPath = Join-Path $RepoRoot $svc
            docker build -t $tag $contextPath
            if ($LASTEXITCODE -ne 0) {
                return
            }
            docker run --rm `
                -v /var/run/docker.sock:/var/run/docker.sock `
                -v trivy-cache:/root/.cache `
                aquasec/trivy:0.61.1 `
                image --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 $tag
        }
    }
}

Write-Host "`n================ Security Gate Summary ================" -ForegroundColor Cyan
$Results | Format-Table -AutoSize

$failedCount = @($Results | Where-Object { $_.Status -eq 'FAIL' }).Count
$passedCount = @($Results | Where-Object { $_.Status -eq 'PASS' }).Count
Write-Host ("Total: {0} | Passed: {1} | Failed: {2}" -f $Results.Count, $passedCount, $failedCount)

if ($failedCount -gt 0) {
    exit 1
}
exit 0

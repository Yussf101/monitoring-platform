"""
Integration and unit tests for health check endpoints and CORS configuration.
"""

import pytest
from app.core.config import Settings
from httpx import AsyncClient


@pytest.mark.asyncio
async def test_api_health_endpoint_returns_healthy(async_client: AsyncClient):
    """GET /api/health returns healthy status and GET / remains backward compatible."""
    api_resp = await async_client.get("/api/health")
    assert api_resp.status_code == 200
    assert api_resp.json() == {
        "status": "healthy",
        "service": "Monitoring Platform API",
    }

    root_resp = await async_client.get("/")
    assert root_resp.status_code == 200
    assert root_resp.json() == {
        "status": "healthy",
        "service": "Monitoring Platform API",
    }


def test_cors_origins_parsed_from_csv():
    """Settings.cors_origins_list splits CSV origins and trims whitespace."""
    cfg = Settings(
        DATABASE_URL="sqlite+aiosqlite:///:memory:",
        CORS_ORIGINS="https://app.example.com, http://localhost:3000",
    )
    assert cfg.cors_origins_list == [
        "https://app.example.com",
        "http://localhost:3000",
    ]


@pytest.mark.asyncio
async def test_cors_middleware_disallows_wildcard_origin_by_default(
    async_client: AsyncClient,
):
    """CORS preflight rejects untrusted origins and allows configured localhost origin."""
    disallowed = await async_client.options(
        "/api/health",
        headers={
            "Origin": "https://evil.example",
            "Access-Control-Request-Method": "GET",
        },
    )
    allow_origin = disallowed.headers.get("access-control-allow-origin")
    assert allow_origin not in ("*", "https://evil.example")

    allowed = await async_client.options(
        "/api/health",
        headers={
            "Origin": "http://localhost:3000",
            "Access-Control-Request-Method": "GET",
        },
    )
    assert allowed.status_code == 200
    assert allowed.headers.get("access-control-allow-origin") == "http://localhost:3000"

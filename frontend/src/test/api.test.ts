import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';
import { getHealth, getDiscoveryTargets } from '../lib/api';
import {
  API_BASE_URL,
  GRAFANA_BASE_URL,
  PROMETHEUS_BASE_URL,
  API_DOCS_URL,
  grafanaDashboardUrl,
} from '../lib/config';

describe('config centralization', () => {
  it('defaults to same-origin relative routes when Vite env vars are unset', () => {
    expect(API_BASE_URL).toBe('');
    expect(GRAFANA_BASE_URL).toBe('/grafana');
    expect(PROMETHEUS_BASE_URL).toBe('');
    expect(API_DOCS_URL).toBe('/docs');
  });

  it('builds Grafana dashboard URLs with and without instance parameter', () => {
    expect(grafanaDashboardUrl()).toBe('/grafana/d/Main-Dashboard');
    expect(grafanaDashboardUrl('10.20.2.11:9100')).toBe(
      '/grafana/d/Main-Dashboard?var-instance=10.20.2.11:9100'
    );
  });

  it('strips trailing slashes from Vite env overrides', async () => {
    vi.stubEnv('VITE_API_URL', 'https://api.example.com/');
    vi.stubEnv('VITE_GRAFANA_URL', 'https://grafana.example.com/');
    vi.stubEnv('VITE_PROMETHEUS_URL', 'https://prom.example.com/');
    vi.resetModules();

    try {
      const cfg = await import('../lib/config');
      expect(cfg.API_BASE_URL).toBe('https://api.example.com');
      expect(cfg.GRAFANA_BASE_URL).toBe('https://grafana.example.com');
      expect(cfg.PROMETHEUS_BASE_URL).toBe('https://prom.example.com');
      expect(cfg.API_DOCS_URL).toBe('https://api.example.com/docs');
      expect(cfg.grafanaDashboardUrl('10.0.0.1:9100')).toBe(
        'https://grafana.example.com/d/Main-Dashboard?var-instance=10.0.0.1:9100'
      );
    } finally {
      vi.unstubAllEnvs();
      vi.resetModules();
    }
  });
});

describe('api client same-origin routing', () => {
  const originalFetch = globalThis.fetch;

  beforeEach(() => {
    vi.restoreAllMocks();
  });

  afterEach(() => {
    globalThis.fetch = originalFetch;
  });

  it('getHealth() calls same-origin relative /api/health endpoint', async () => {
    const fetchMock = vi.fn().mockResolvedValue({
      ok: true,
      status: 200,
      json: async () => ({ status: 'ok', service: 'monitoring-platform' }),
    });
    globalThis.fetch = fetchMock as unknown as typeof fetch;

    const result = await getHealth();

    expect(fetchMock).toHaveBeenCalledWith(
      '/api/health',
      expect.objectContaining({
        headers: expect.objectContaining({
          'Content-Type': 'application/json',
        }),
      })
    );
    expect(result).toEqual({ status: 'ok', service: 'monitoring-platform' });
  });

  it('attaches HTTP status code on non-OK responses such as 403', async () => {
    const fetchMock = vi.fn().mockResolvedValue({
      ok: false,
      status: 403,
      statusText: 'Forbidden',
      json: async () => ({ detail: 'Internal network only' }),
    });
    globalThis.fetch = fetchMock as unknown as typeof fetch;

    await expect(getDiscoveryTargets()).rejects.toMatchObject({
      message: 'Internal network only',
      status: 403,
    });
  });
});

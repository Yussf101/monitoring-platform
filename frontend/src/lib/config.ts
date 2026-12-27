export const API_BASE_URL = (import.meta.env.VITE_API_URL || '').replace(/\/$/, '');
export const GRAFANA_BASE_URL = (import.meta.env.VITE_GRAFANA_URL || '/grafana').replace(/\/$/, '');
export const PROMETHEUS_BASE_URL = (import.meta.env.VITE_PROMETHEUS_URL || '').replace(/\/$/, '');
export const API_DOCS_URL = `${API_BASE_URL}/docs`;

/**
 * Builds the Grafana main dashboard URL, optionally scoped to a specific target instance.
 */
export function grafanaDashboardUrl(instance?: string): string {
  const base = `${GRAFANA_BASE_URL}/d/Main-Dashboard`;
  return instance ? `${base}?var-instance=${instance}` : base;
}

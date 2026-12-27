import { describe, it, expect, vi } from 'vitest';
import { render, screen, fireEvent, waitFor } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { AlertsPage } from '../pages/AlertsPage';

vi.mock('../lib/api', () => ({
  getAlerts: vi.fn().mockResolvedValue([
    {
      id: 1,
      target_id: 2,
      alert_name: 'HighMemoryUsage',
      severity: 'warning',
      status: 'firing',
      message: 'Node memory exceeded 85%',
      fired_at: new Date().toISOString(),
      resolved_at: null,
      created_at: new Date().toISOString(),
    },
    {
      id: 2,
      target_id: null,
      source_label: 'container:monitoring-kafka',
      alert_name: 'ContainerHighMemory',
      severity: 'critical',
      status: 'firing',
      message: 'Container memory usage exceeded threshold',
      fired_at: new Date().toISOString(),
      resolved_at: null,
      created_at: new Date().toISOString(),
    },
    {
      id: 3,
      target_id: null,
      source_label: null,
      alert_name: 'PlatformClockSkew',
      severity: 'warning',
      status: 'firing',
      message: 'Clock drift detected across control plane',
      fired_at: new Date().toISOString(),
      resolved_at: null,
      created_at: new Date().toISOString(),
    },
  ]),
}));

describe('AlertsPage Component', () => {
  it('renders Alert History heading and filters', async () => {
    render(
      <MemoryRouter>
        <AlertsPage />
      </MemoryRouter>
    );

    expect(await screen.findByRole('heading', { name: /^alerts$/i })).toBeInTheDocument();
  });

  it('filters nullable infrastructure alerts by source_label without throwing', async () => {
    render(
      <MemoryRouter>
        <AlertsPage />
      </MemoryRouter>
    );

    expect(await screen.findByText('ContainerHighMemory')).toBeInTheDocument();

    const searchInput = screen.getByLabelText(/Search alert incident history/i);
    fireEvent.change(searchInput, { target: { value: 'monitoring-kafka' } });

    expect(screen.getByText('ContainerHighMemory')).toBeInTheDocument();
    expect(screen.getByText('container:monitoring-kafka')).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.queryByText('HighMemoryUsage')).not.toBeInTheDocument();
    });
  });

  it('matches system fallback when searching alerts with null target_id and null source_label', async () => {
    render(
      <MemoryRouter>
        <AlertsPage />
      </MemoryRouter>
    );

    expect(await screen.findByText('PlatformClockSkew')).toBeInTheDocument();

    const searchInput = screen.getByLabelText(/Search alert incident history/i);
    fireEvent.change(searchInput, { target: { value: 'system' } });

    expect(screen.getByText('PlatformClockSkew')).toBeInTheDocument();
    expect(screen.getByText('System')).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.queryByText('HighMemoryUsage')).not.toBeInTheDocument();
    });
  });
});

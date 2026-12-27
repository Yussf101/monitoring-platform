import { describe, it, expect } from 'vitest';
import { render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { RecentAlerts } from '../components/RecentAlerts';
import type { Alert } from '../lib/types';

describe('RecentAlerts Component', () => {
  it('renders empty state when no alerts', () => {
    render(
      <MemoryRouter>
        <RecentAlerts alerts={[]} />
      </MemoryRouter>
    );

    expect(screen.getByText(/No active alerts/i)).toBeInTheDocument();
  });

  it('renders alerts when provided', () => {
    const mockAlerts: Alert[] = [
      {
        id: 1,
        target_id: 10,
        alert_name: 'HighCPUUsage',
        severity: 'critical',
        status: 'firing',
        message: 'CPU exceeded 90%',
        fired_at: new Date().toISOString(),
        resolved_at: null,
        created_at: new Date().toISOString()
      }
    ];

    render(
      <MemoryRouter>
        <RecentAlerts alerts={mockAlerts} />
      </MemoryRouter>
    );

    expect(screen.getByText('HighCPUUsage')).toBeInTheDocument();
    expect(screen.getByText('FIRING')).toBeInTheDocument();
    expect(screen.getByText('critical')).toBeInTheDocument();
  });

  it('renders source_label and System fallback instead of #null for infrastructure alerts', () => {
    const infraAlerts: Alert[] = [
      {
        id: 2,
        target_id: null,
        source_label: 'container:monitoring-kafka',
        alert_name: 'ContainerHighMemory',
        severity: 'critical',
        status: 'firing',
        message: 'Kafka container memory high',
        fired_at: new Date().toISOString(),
        resolved_at: null,
        created_at: new Date().toISOString(),
      },
      {
        id: 3,
        target_id: null,
        source_label: null,
        alert_name: 'ControlPlaneWarning',
        severity: 'warning',
        status: 'firing',
        message: 'Control plane check failed',
        fired_at: new Date().toISOString(),
        resolved_at: null,
        created_at: new Date().toISOString(),
      },
    ];

    render(
      <MemoryRouter>
        <RecentAlerts alerts={infraAlerts} />
      </MemoryRouter>
    );

    expect(screen.getByText('container:monitoring-kafka')).toBeInTheDocument();
    expect(screen.getByText('System')).toBeInTheDocument();
    expect(screen.queryByText(/#null/i)).not.toBeInTheDocument();
  });
});

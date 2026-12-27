import { describe, it, expect } from 'vitest';
import { render, screen, fireEvent } from '@testing-library/react';
import { AlertTable } from '../components/AlertTable';
import type { Alert } from '../lib/types';

describe('AlertTable Component', () => {
  const mockAlerts: Alert[] = [
    {
      id: 1,
      target_id: 1,
      alert_name: 'InstanceDown',
      severity: 'critical',
      status: 'firing',
      message: 'Target has been down for more than 1 minute',
      fired_at: new Date().toISOString(),
      resolved_at: null,
      created_at: new Date().toISOString(),
    }
  ];

  it('renders alerts with alert_name and status', () => {
    render(<AlertTable alerts={mockAlerts} />);

    expect(screen.getByText('InstanceDown')).toBeInTheDocument();
    expect(screen.getByText('FIRING')).toBeInTheDocument();
  });

  it('renders empty state when no alerts match', () => {
    render(<AlertTable alerts={[]} />);

    expect(screen.getByText(/No alert incidents recorded/i)).toBeInTheDocument();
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

    render(<AlertTable alerts={infraAlerts} />);

    expect(screen.getByText('container:monitoring-kafka')).toBeInTheDocument();
    expect(screen.getByText('System')).toBeInTheDocument();
    expect(screen.queryByText(/#null/i)).not.toBeInTheDocument();

    // Expand both rows and verify drawer also avoids #null
    fireEvent.click(screen.getByLabelText(/Toggle details for alert ContainerHighMemory/i));
    expect(screen.getAllByText('container:monitoring-kafka').length).toBeGreaterThanOrEqual(2);
    expect(screen.queryByText(/#null/i)).not.toBeInTheDocument();

    fireEvent.click(screen.getByLabelText(/Toggle details for alert ControlPlaneWarning/i));
    expect(screen.getAllByText('System').length).toBeGreaterThanOrEqual(2);
    expect(screen.queryByText(/#null/i)).not.toBeInTheDocument();
  });
});

import { describe, it, expect, vi } from 'vitest';
import { render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { Sidebar } from '../components/Sidebar';

describe('Sidebar Component', () => {
  it('renders primary navigation links', () => {
    render(
      <MemoryRouter>
        <Sidebar targetCount={5} firingCount={2} />
      </MemoryRouter>
    );

    expect(screen.getByText('Navigation')).toBeInTheDocument();
    expect(screen.getByText('Dashboard')).toBeInTheDocument();
    expect(screen.getByText('Targets')).toBeInTheDocument();
    expect(screen.getByText('Alerts')).toBeInTheDocument();
    expect(screen.getByText('Discovery')).toBeInTheDocument();
  });

  it('displays counts for targets and firing alerts', () => {
    render(
      <MemoryRouter>
        <Sidebar targetCount={8} firingCount={3} />
      </MemoryRouter>
    );

    expect(screen.getByText('8')).toBeInTheDocument();
    expect(screen.getByText('3')).toBeInTheDocument();
  });

  it('uses centralized same-origin URLs and omits Prometheus SD when unset', () => {
    render(
      <MemoryRouter>
        <Sidebar targetCount={1} firingCount={0} />
      </MemoryRouter>
    );

    expect(screen.getByRole('link', { name: /Grafana Metrics/i })).toHaveAttribute(
      'href',
      '/grafana/d/Main-Dashboard'
    );
    expect(screen.getByRole('link', { name: /API Docs/i })).toHaveAttribute('href', '/docs');
    expect(screen.queryByRole('link', { name: /Prometheus SD/i })).not.toBeInTheDocument();
  });

  it('renders Prometheus SD link when VITE_PROMETHEUS_URL is configured', async () => {
    vi.stubEnv('VITE_PROMETHEUS_URL', 'https://prometheus.example.com/');
    vi.resetModules();

    try {
      const { Sidebar: ConfiguredSidebar } = await import('../components/Sidebar');
      render(
        <MemoryRouter>
          <ConfiguredSidebar targetCount={1} firingCount={0} />
        </MemoryRouter>
      );

      expect(screen.getByRole('link', { name: /Prometheus SD/i })).toHaveAttribute(
        'href',
        'https://prometheus.example.com'
      );
    } finally {
      vi.unstubAllEnvs();
      vi.resetModules();
    }
  });
});

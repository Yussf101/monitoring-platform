import { describe, it, expect, vi, beforeEach } from 'vitest';
import { render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { DiscoveryPage } from '../pages/DiscoveryPage';
import { getDiscoveryTargets } from '../lib/api';

vi.mock('../lib/api', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/api')>();
  return {
    ...actual,
    getDiscoveryTargets: vi.fn(),
  };
});

describe('DiscoveryPage Component', () => {
  beforeEach(() => {
    vi.mocked(getDiscoveryTargets).mockReset();
  });

  it('renders Prometheus Service Discovery header without hardcoded localhost URLs or unset Prometheus link', async () => {
    vi.mocked(getDiscoveryTargets).mockResolvedValue([]);

    render(
      <MemoryRouter>
        <DiscoveryPage />
      </MemoryRouter>
    );

    expect(await screen.findByText(/^Service Discovery$/i)).toBeInTheDocument();
    expect(screen.queryByText(/Prometheus Targets/i)).not.toBeInTheDocument();
    expect(screen.getByText(/http:\/\/backend:8000\/api\/discovery/i)).toBeInTheDocument();
    expect(screen.queryByText(/localhost:8000/i)).not.toBeInTheDocument();
  });

  it('shows a clear internal-network restriction note when /api/discovery returns 403', async () => {
    const forbiddenError = Object.assign(new Error('API Error: 403 Forbidden'), { status: 403 });
    vi.mocked(getDiscoveryTargets).mockRejectedValue(forbiddenError);

    render(
      <MemoryRouter>
        <DiscoveryPage />
      </MemoryRouter>
    );

    expect(await screen.findByText(/internal network/i)).toBeInTheDocument();
    expect(screen.queryByText(/\[SD_ERROR\]/i)).not.toBeInTheDocument();
  });
});

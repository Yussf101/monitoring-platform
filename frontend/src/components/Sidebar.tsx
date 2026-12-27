import { NavLink } from 'react-router-dom';
import { AnimatePresence, motion } from 'framer-motion';
import {
  LayoutDashboard,
  Server,
  AlertTriangle,
  Radio,
  ExternalLink,
  FileCode2,
  Cpu,
  BarChart3,
  X
} from 'lucide-react';
import { cn } from '../lib/utils';
import { API_DOCS_URL, PROMETHEUS_BASE_URL, grafanaDashboardUrl } from '../lib/config';
import { PulseLogo } from './PulseLogo';
import { ThemeToggle } from './ThemeToggle';

interface SidebarProps {
  targetCount?: number;
  firingCount?: number;
  isOpen?: boolean;
  onClose?: () => void;
}

const navItems = [
  { name: 'Dashboard', href: '/dashboard', icon: LayoutDashboard },
  { name: 'Targets', href: '/targets', icon: Server, badgeKey: 'targets' },
  { name: 'Alerts', href: '/alerts', icon: AlertTriangle, badgeKey: 'alerts' },
  { name: 'Discovery', href: '/discovery', icon: Radio },
];

const externalLinks = [
  { name: 'Grafana Metrics', href: grafanaDashboardUrl(), icon: BarChart3 },
  ...(PROMETHEUS_BASE_URL
    ? [{ name: 'Prometheus SD', href: PROMETHEUS_BASE_URL, icon: Cpu }]
    : []),
  { name: 'API Docs', href: API_DOCS_URL, icon: FileCode2 },
];

export function Sidebar({
  targetCount = 0,
  firingCount = 0,
  isOpen,
  onClose
}: SidebarProps) {
  // If isOpen is explicitly false, AnimatePresence handles exiting
  const isVisible = isOpen === undefined || isOpen === true;

  return (
    <AnimatePresence>
      {isVisible && (
        <>
          {/* Backdrop for overlay drawer */}
          {isOpen === true && (
            <motion.div
              key="sidebar-backdrop"
              initial={{ opacity: 0 }}
              animate={{ opacity: 1 }}
              exit={{ opacity: 0 }}
              transition={{ duration: 0.2 }}
              onClick={onClose}
              className="fixed inset-0 z-40 bg-black/60 backdrop-blur-xs"
              aria-hidden="true"
            />
          )}

          <motion.aside
            key="sidebar-drawer"
            initial={{ x: '-100%' }}
            animate={{ x: 0 }}
            exit={{ x: '-100%' }}
            transition={{ type: 'spring', damping: 28, stiffness: 280 }}
            className={cn(
              "bg-[#121212] border-r border-border flex flex-col justify-between select-none z-50 text-foreground",
              isOpen ? "fixed left-0 top-0 h-dvh w-72 shadow-[0_8px_24px_rgba(1,4,9,0.8)]" : "fixed left-0 top-0 h-dvh w-64"
            )}
            aria-label="Platform Sidebar Navigation"
          >
            <div>
              {/* Top bar with embedded red PulseLogo (not contoured) */}
              <div className="flex h-14 items-center justify-between px-4 border-b border-border/50">
                <div className="flex items-center gap-2.5">
                  <PulseLogo className="h-8 w-8 text-[#e5484d] shrink-0" />
                  <span className="text-[17px] font-semibold text-foreground tracking-tight">
                    Monitoring Platform
                  </span>
                </div>
                {onClose && (
                  <button
                    type="button"
                    onClick={onClose}
                    aria-label="Close navigation drawer"
                    className="flex h-7 w-7 items-center justify-center rounded-[6px] text-muted-foreground hover:text-foreground hover:bg-muted transition-colors"
                  >
                    <X className="h-4 w-4" aria-hidden="true" />
                  </button>
                )}
              </div>

              {/* Navigation Section */}
              <div className="p-3">
                <div className="px-2 pb-2 text-xs font-semibold uppercase tracking-wider text-muted-foreground">
                  Navigation
                </div>
                <nav className="space-y-0.5" aria-label="Main Navigation">
                  {navItems.map((item) => (
                    <NavLink
                      key={item.href}
                      to={item.href}
                      onClick={onClose}
                      className={({ isActive }) =>
                        cn(
                          "group flex items-center justify-between rounded-[6px] px-3 py-2 text-sm font-medium transition-all duration-150",
                          isActive
                            ? "bg-[#e5484d]/10 text-[#e5484d] dark:text-white font-semibold border-l-2 border-[#e5484d] shadow-[0_0_12px_rgba(229,72,77,0.15)_inset]"
                            : "text-muted-foreground hover:bg-card hover:text-foreground"
                        )
                      }
                    >
                      {({ isActive }) => (
                        <>
                          <div className="flex items-center gap-2.5">
                            <item.icon
                              className={cn("h-4 w-4 shrink-0 transition-colors", isActive ? "text-[#e5484d]" : "text-muted-foreground group-hover:text-foreground")}
                              aria-hidden="true"
                            />
                            <span>{item.name}</span>
                          </div>

                          {item.badgeKey === 'targets' && targetCount > 0 && (
                            <span className="rounded-full bg-border px-2 py-0.5 text-xs font-mono tabular-nums text-foreground">
                              {targetCount}
                            </span>
                          )}

                          {item.badgeKey === 'alerts' && firingCount > 0 && (
                            <span className="rounded-full bg-[#e5484d]/20 px-2 py-0.5 text-xs font-mono tabular-nums font-semibold text-[#e5484d] border border-[#e5484d]/40 shadow-[0_0_8px_rgba(229,72,77,0.3)]">
                              {firingCount}
                            </span>
                          )}
                        </>
                      )}
                    </NavLink>
                  ))}
                </nav>
              </div>

              {/* External Links Section */}
              <div className="px-3 py-2 border-t border-border/50">
                <div className="px-2 pb-2 text-xs font-semibold uppercase tracking-wider text-muted-foreground">
                  External Services
                </div>
                <div className="space-y-0.5">
                  {externalLinks.map((link) => (
                    <a
                      key={link.name}
                      href={link.href}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="group flex items-center justify-between rounded-[6px] px-3 py-2 text-sm text-muted-foreground hover:bg-card hover:text-foreground transition-colors"
                    >
                      <div className="flex items-center gap-2.5">
                        <link.icon className="h-4 w-4 text-muted-foreground group-hover:text-[#4493f8] transition-colors" aria-hidden="true" />
                        <span>{link.name}</span>
                      </div>
                      <ExternalLink className="h-3.5 w-3.5 opacity-40 group-hover:opacity-100 transition-opacity" aria-hidden="true" />
                    </a>
                  ))}
                </div>
              </div>
            </div>

            {/* Status Footer */}
            <div className="p-3 border-t border-border bg-card dark:bg-[#121212]">
              <div className="rounded-[6px] border border-border bg-secondary dark:bg-[#181818] p-2.5 space-y-1.5">
                <div className="flex items-center justify-between text-xs">
                  <span className="text-[10px] uppercase text-muted-foreground font-semibold">Scrape Pipeline</span>
                  <span className="flex items-center gap-1.5 text-[10px] text-[#3fb950] font-medium">
                    <span className="inline-block h-1.5 w-1.5 rounded-full bg-[#3fb950]" />
                    Active
                  </span>
                </div>

                <div className="flex items-center justify-between text-[10px] text-muted-foreground pt-1.5 border-t border-border dark:border-[#21262d]">
                  <span className="uppercase text-[9px]">HTTP SD Poller</span>
                  <span className="text-foreground dark:text-[#e6edf3] font-mono">:8000</span>
                </div>
              </div>

              <div className="pt-2">
                <ThemeToggle compact className="w-full" />
              </div>
            </div>
          </motion.aside>
        </>
      )}
    </AnimatePresence>
  );
}

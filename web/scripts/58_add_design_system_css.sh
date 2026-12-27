#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -d "web/src" ]]; then
  WEB_DIR="web"
elif [[ -d "src" ]]; then
  WEB_DIR="."
else
  echo "Error: Could not find web/src. Run from repo root or web/." >&2
  exit 1
fi

mkdir -p "$WEB_DIR/src/styles"

cat <<'EOF' > "$WEB_DIR/src/styles/netmon.css"
/**
 * @file netmon.css
 * @brief NETMON Cyber-NOC Telemetry System tokens and component styles
 *        derived from netmon_design_system.md and Stitch exports.
 */

:root {
  /* Surfaces & Neutrals */
  --nm-surface: #030712;
  --nm-on-surface: #f1f5f9;
  --nm-on-surface-variant: #94a3b8;
  --nm-surface-low: #050b18;
  --nm-surface-container: #0a0f1c;
  --nm-surface-high: #0f172a;
  --nm-surface-highest: #162033;

  /* Brand & Semantic Accents */
  --nm-primary: #38bdf8;
  --nm-on-primary: #001e2c;
  --nm-primary-container: #00354a;
  --nm-on-primary-container: #c4e7ff;

  --nm-secondary: #a855f7;
  --nm-on-secondary-container: #f0dbff;

  --nm-amber: #fbbf24;
  --nm-on-amber: #261a00;
  --nm-amber-container: #402d00;
  --nm-on-amber-container: #ffdf9f;

  --nm-rose: #f43f5e;
  --nm-rose-container: #40000d;
  --nm-on-rose-container: #ffb2b7;

  --nm-success: #10b981;
  --nm-success-container: #003824;
  --nm-on-success-container: #6ffbbe;

  --nm-warning: #f59e0b;
  --nm-error: #ef4444;

  /* Borders */
  --nm-border-primary: rgba(56, 189, 248, 0.2);
  --nm-border-subtle: rgba(56, 189, 248, 0.14);
  --nm-border-strong: rgba(56, 189, 248, 0.42);
  --nm-outline: #1e293b;
  --nm-outline-variant: #162338;

  /* Typography */
  --nm-font-headline: "Space Grotesk", system-ui, -apple-system, sans-serif;
  --nm-font-body: "Inter", system-ui, -apple-system, sans-serif;
  --nm-font-mono: "JetBrains Mono", ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace;

  /* Spacing (4px base grid) */
  --nm-xs: 4px;
  --nm-sm: 8px;
  --nm-md: 12px;
  --nm-lg: 16px;
  --nm-xl: 24px;

  /* Radii */
  --nm-r-xs: 2px;
  --nm-r-sm: 4px;
  --nm-r-md: 6px;
  --nm-r-full: 9999px;

  /* Motion */
  --nm-ease-state: 100ms ease-out;
  --nm-ease-panel: 200ms cubic-bezier(0.2, 0, 0, 1);
}

html,
body,
#root {
  margin: 0;
  padding: 0;
  width: 100%;
  height: 100%;
  overflow: hidden;
  background-color: var(--nm-surface);
  color: var(--nm-on-surface);
  font-family: var(--nm-font-body);
  -webkit-font-smoothing: antialiased;
}

*,
*::before,
*::after {
  box-sizing: border-box;
}

.nm-shell {
  display: flex;
  flex-direction: column;
  width: 100vw;
  height: 100vh;
  overflow: hidden;
  background-color: var(--nm-surface);
}

.nm-middle-row {
  flex: 1;
  min-height: 0;
  display: flex;
  flex-direction: row;
  overflow: hidden;
  background-color: var(--nm-surface);
}

.nm-globe-pane {
  flex: 1;
  min-width: 0;
  min-height: 0;
  position: relative;
  overflow: hidden;
  background-color: var(--nm-surface);
}

.nm-globe-corner-badge {
  position: absolute;
  top: 12px;
  left: 16px;
  pointer-events: none;
  z-index: 12;
  font-family: var(--nm-font-mono);
  font-size: 11px;
  letter-spacing: 0.04em;
  color: var(--nm-on-surface-variant);
  font-variant-numeric: tabular-nums;
  text-shadow: 0 1px 6px rgba(0, 0, 0, 0.75);
}

.nm-globe-corner-badge--offline {
  color: var(--nm-error);
  font-weight: 600;
}

.nm-tabular {
  font-variant-numeric: tabular-nums;
}

/* Custom Scrollbar */
.nm-scroll::-webkit-scrollbar {
  width: 5px;
  height: 5px;
}

.nm-scroll::-webkit-scrollbar-track {
  background: var(--nm-surface-low);
}

.nm-scroll::-webkit-scrollbar-thumb {
  background: rgba(56, 189, 248, 0.25);
  border-radius: var(--nm-r-full);
}

.nm-scroll::-webkit-scrollbar-thumb:hover {
  background: rgba(56, 189, 248, 0.45);
}

/* Focus ring */
.nm-focus:focus-visible {
  outline: 2px solid var(--nm-primary);
  outline-offset: 1px;
}

/* === HEADER === */
.nm-header {
  flex-shrink: 0;
  width: 100%;
  background-color: var(--nm-surface-container);
  border-bottom: 1px solid var(--nm-border-primary);
  z-index: 20;
}

.nm-toolbar-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-lg);
  padding: 7px var(--nm-lg);
  min-height: 44px;
  border-bottom: 1px solid var(--nm-border-subtle);
  flex-wrap: wrap;
}

.nm-brand-group {
  display: flex;
  align-items: center;
  gap: var(--nm-md);
  min-width: 0;
}

.nm-brand {
  display: flex;
  align-items: center;
  gap: var(--nm-sm);
  flex-shrink: 0;
}

.nm-brand-icon {
  color: var(--nm-primary);
  filter: drop-shadow(0 0 6px rgba(56, 189, 248, 0.75));
  flex-shrink: 0;
}

.nm-brand-icon--offline {
  color: var(--nm-on-surface-variant);
  filter: none;
}

.nm-wordmark {
  font-family: var(--nm-font-headline);
  font-size: 16px;
  font-weight: 600;
  line-height: 22px;
  letter-spacing: 0.06em;
  color: var(--nm-on-surface);
}

.nm-v-divider {
  width: 1px;
  height: 16px;
  background-color: var(--nm-border-primary);
  flex-shrink: 0;
}

.nm-host-meta {
  display: flex;
  align-items: center;
  gap: var(--nm-xs);
  min-width: 0;
}

.nm-host-kicker {
  font-family: var(--nm-font-body);
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.08em;
  color: var(--nm-on-surface-variant);
  text-transform: uppercase;
  flex-shrink: 0;
}

.nm-host-value {
  font-family: var(--nm-font-mono);
  font-size: 12px;
  color: var(--nm-on-surface);
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.nm-host-value--dim {
  color: var(--nm-on-surface-variant);
}

.nm-controls-group {
  display: flex;
  align-items: center;
  gap: var(--nm-sm);
  flex-wrap: wrap;
  flex-shrink: 0;
}

.nm-status-pill {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 10px;
  border-radius: var(--nm-r-full);
  border: 1px solid transparent;
  font-family: var(--nm-font-body);
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.08em;
  text-transform: uppercase;
}

.nm-status-pill--connected {
  background-color: var(--nm-success-container);
  color: var(--nm-on-success-container);
  border-color: rgba(16, 185, 129, 0.35);
}

.nm-status-pill--connecting {
  background-color: var(--nm-amber-container);
  color: var(--nm-on-amber-container);
  border-color: rgba(245, 158, 11, 0.4);
}

.nm-status-pill--disconnected {
  background-color: var(--nm-rose-container);
  color: var(--nm-on-rose-container);
  border-color: rgba(239, 68, 68, 0.48);
}

.nm-status-dot {
  width: 8px;
  height: 8px;
  border-radius: var(--nm-r-full);
  flex-shrink: 0;
}

.nm-status-dot--connected {
  background-color: var(--nm-success);
  box-shadow: 0 0 8px rgba(16, 185, 129, 0.85);
}

.nm-status-dot--connecting {
  background-color: var(--nm-warning);
  box-shadow: 0 0 8px rgba(245, 158, 11, 0.85);
}

.nm-status-dot--disconnected {
  background-color: var(--nm-error);
  box-shadow: 0 0 8px rgba(239, 68, 68, 0.85);
}

.nm-kpi-group {
  display: flex;
  align-items: center;
  gap: var(--nm-xs);
}

.nm-kpi-pill {
  padding: 4px 8px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-subtle);
  font-family: var(--nm-font-mono);
  font-size: 12px;
  color: var(--nm-on-surface);
  font-variant-numeric: tabular-nums;
  white-space: nowrap;
}

.nm-kpi-pill--rate {
  color: var(--nm-primary);
}

.nm-kpi-pill--dim {
  border-color: var(--nm-outline);
  color: var(--nm-on-surface-variant);
}

.nm-segmented {
  display: inline-flex;
  align-items: center;
  padding: 2px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-primary);
}

.nm-segmented--disabled {
  border-color: var(--nm-outline);
  opacity: 0.6;
}

.nm-seg-btn {
  appearance: none;
  border: none;
  background: transparent;
  color: var(--nm-on-surface-variant);
  padding: 3px 8px;
  border-radius: var(--nm-r-xs);
  font-family: var(--nm-font-body);
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  cursor: pointer;
  transition: background-color var(--nm-ease-state), color var(--nm-ease-state);
}

.nm-seg-btn:hover:not(:disabled) {
  color: var(--nm-on-surface);
}

.nm-seg-btn--active {
  background-color: var(--nm-primary-container);
  color: var(--nm-on-primary-container);
}

.nm-seg-btn:disabled {
  cursor: not-allowed;
}

.nm-btn {
  appearance: none;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 5px;
  padding: 4px 10px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-high);
  color: var(--nm-on-surface);
  border: 1px solid var(--nm-border-primary);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  font-weight: 500;
  letter-spacing: 0.04em;
  text-transform: uppercase;
  cursor: pointer;
  transition: background-color var(--nm-ease-state), border-color var(--nm-ease-state), color var(--nm-ease-state);
  white-space: nowrap;
}

.nm-btn:hover:not(:disabled) {
  background-color: var(--nm-surface-highest);
  border-color: var(--nm-border-strong);
}

.nm-btn--primary-text {
  color: var(--nm-primary);
}

.nm-btn--active {
  background-color: var(--nm-primary-container);
  color: var(--nm-on-primary-container);
  border-color: rgba(56, 189, 248, 0.45);
}

.nm-btn--primary-solid {
  background-color: var(--nm-primary);
  color: var(--nm-on-primary);
  border-color: var(--nm-primary);
  font-family: var(--nm-font-body);
  font-weight: 600;
  letter-spacing: 0.06em;
}

.nm-btn--primary-solid:hover:not(:disabled) {
  background-color: var(--nm-on-primary-container);
  border-color: var(--nm-on-primary-container);
}

.nm-btn--amber-solid {
  background-color: var(--nm-amber);
  color: var(--nm-on-amber);
  border-color: var(--nm-amber);
  font-family: var(--nm-font-body);
  font-weight: 600;
  letter-spacing: 0.06em;
}

.nm-btn--amber-solid:hover:not(:disabled) {
  background-color: var(--nm-on-amber-container);
  border-color: var(--nm-on-amber-container);
}

.nm-btn--amber-soft {
  background-color: rgba(64, 45, 0, 0.72);
  color: var(--nm-on-amber-container);
  border-color: rgba(251, 191, 36, 0.45);
}

.nm-btn--amber-soft:hover:not(:disabled) {
  background-color: var(--nm-amber-container);
}

.nm-btn--icon {
  width: 26px;
  height: 26px;
  padding: 0;
  color: var(--nm-on-surface-variant);
}

.nm-btn--icon:hover:not(:disabled) {
  color: var(--nm-on-surface);
}

/* Filter strip */
.nm-filter-strip {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-lg);
  padding: 5px var(--nm-lg);
  background-color: var(--nm-surface-low);
  min-height: 32px;
  flex-wrap: wrap;
}

.nm-filter-group {
  display: flex;
  align-items: center;
  gap: var(--nm-sm);
  flex-wrap: wrap;
  min-width: 0;
}

.nm-filter-kicker {
  font-family: var(--nm-font-body);
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.08em;
  color: var(--nm-on-surface-variant);
  text-transform: uppercase;
}

.nm-chip-list {
  display: flex;
  align-items: center;
  gap: var(--nm-xs);
  flex-wrap: wrap;
}

.nm-solo-all {
  appearance: none;
  padding: 2px 8px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-high);
  color: var(--nm-on-surface-variant);
  border: 1px solid var(--nm-border-subtle);
  font-family: var(--nm-font-mono);
  font-size: 12px;
  cursor: pointer;
  transition: background-color var(--nm-ease-state), color var(--nm-ease-state), border-color var(--nm-ease-state);
}

.nm-solo-all:hover {
  color: var(--nm-on-surface);
  border-color: rgba(56, 189, 248, 0.35);
}

.nm-solo-all--active {
  background-color: var(--nm-primary-container);
  color: var(--nm-on-primary-container);
  border-color: rgba(56, 189, 248, 0.45);
}

.nm-proc-pill {
  display: inline-flex;
  align-items: center;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-high);
  color: var(--nm-on-surface-variant);
  border: 1px solid var(--nm-border-subtle);
  transition: background-color var(--nm-ease-state), color var(--nm-ease-state), border-color var(--nm-ease-state);
}

.nm-proc-pill:hover {
  border-color: rgba(56, 189, 248, 0.35);
}

.nm-proc-pill--solo {
  background-color: var(--nm-primary-container);
  color: var(--nm-on-primary-container);
  border-color: rgba(56, 189, 248, 0.45);
}

.nm-proc-pill--muted {
  background-color: var(--nm-surface-container);
  border-color: var(--nm-outline);
  color: rgba(148, 163, 184, 0.72);
}

.nm-proc-solo-btn {
  appearance: none;
  border: none;
  background: transparent;
  color: inherit;
  font-family: var(--nm-font-mono);
  font-size: 12px;
  padding: 2px 6px 2px 8px;
  cursor: pointer;
}

.nm-proc-pill--muted .nm-proc-solo-btn {
  text-decoration: line-through;
}

.nm-proc-solo-btn:hover {
  color: var(--nm-on-surface);
}

.nm-proc-mute-btn {
  appearance: none;
  border: none;
  background: transparent;
  color: inherit;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  padding: 2px 6px 2px 2px;
  opacity: 0.78;
  cursor: pointer;
}

.nm-proc-mute-btn:hover {
  opacity: 1;
  color: #ffffff;
}

.nm-unmute-link {
  appearance: none;
  border: none;
  background: transparent;
  color: var(--nm-primary);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  cursor: pointer;
  padding: 2px 4px;
}

.nm-unmute-link:hover {
  text-decoration: underline;
}

.nm-legend {
  display: flex;
  align-items: center;
  gap: var(--nm-md);
  flex-shrink: 0;
}

.nm-legend-item {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-family: var(--nm-font-mono);
  font-size: 12px;
  color: var(--nm-on-surface-variant);
  font-variant-numeric: tabular-nums;
}

.nm-legend-dot {
  width: 8px;
  height: 8px;
  border-radius: var(--nm-r-full);
}

/* Reconnect banner */
.nm-reconnect-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-md);
  padding: 6px var(--nm-lg);
  background-color: rgba(64, 45, 0, 0.65);
  border-top: 1px solid rgba(251, 191, 36, 0.35);
}

.nm-reconnect-text {
  display: inline-flex;
  align-items: center;
  gap: var(--nm-sm);
  font-family: var(--nm-font-mono);
  font-size: 12px;
  color: var(--nm-on-amber-container);
  font-variant-numeric: tabular-nums;
}

/* === RIGHT-SIDE TABBED DRAWER === */
.nm-drawer {
  width: 380px;
  max-width: 45vw;
  flex-shrink: 0;
  display: flex;
  flex-direction: column;
  min-height: 0;
  background-color: var(--nm-surface-container);
  border-left: 1px solid var(--nm-border-primary);
  z-index: 15;
}

.nm-drawer-tabs {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  background-color: var(--nm-surface-low);
  border-bottom: 1px solid var(--nm-border-primary);
  flex-shrink: 0;
}

.nm-drawer-tab {
  appearance: none;
  border: none;
  border-bottom: 2px solid transparent;
  background: transparent;
  color: var(--nm-on-surface-variant);
  padding: 9px 12px;
  font-family: var(--nm-font-body);
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  cursor: pointer;
  transition: color var(--nm-ease-state), background-color var(--nm-ease-state), border-color var(--nm-ease-state);
}

.nm-drawer-tab:hover {
  color: var(--nm-on-surface);
}

.nm-drawer-tab--active {
  background-color: var(--nm-surface-container);
  color: var(--nm-primary);
  border-bottom-color: var(--nm-primary);
}

.nm-drawer-head {
  padding: var(--nm-md);
  border-bottom: 1px solid var(--nm-border-primary);
  display: flex;
  flex-direction: column;
  gap: var(--nm-sm);
  flex-shrink: 0;
}

.nm-drawer-title-row {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: var(--nm-sm);
}

.nm-drawer-title-group {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}

.nm-kicker {
  font-family: var(--nm-font-body);
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.08em;
  color: var(--nm-primary);
  text-transform: uppercase;
}

.nm-drawer-title {
  margin: 0;
  font-family: var(--nm-font-headline);
  font-size: 20px;
  font-weight: 600;
  line-height: 26px;
  letter-spacing: -0.02em;
  color: var(--nm-on-surface);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.nm-drawer-coords {
  font-family: var(--nm-font-mono);
  font-size: 12px;
  color: var(--nm-secondary);
  font-variant-numeric: tabular-nums;
}

.nm-drawer-actions {
  display: flex;
  align-items: center;
  gap: var(--nm-xs);
  flex-shrink: 0;
}

.nm-stat-grid {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: var(--nm-xs);
}

.nm-stat-box {
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-subtle);
  border-radius: var(--nm-r-sm);
  padding: 5px 8px;
  display: flex;
  flex-direction: column;
  gap: 2px;
}

.nm-stat-label {
  font-family: var(--nm-font-body);
  font-size: 10px;
  font-weight: 600;
  letter-spacing: 0.08em;
  color: var(--nm-on-surface-variant);
  text-transform: uppercase;
}

.nm-stat-value {
  font-family: var(--nm-font-mono);
  font-size: 13px;
  font-weight: 500;
  color: var(--nm-on-surface);
  font-variant-numeric: tabular-nums;
}

.nm-drawer-banner {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-sm);
  padding: 6px 8px;
  border-radius: var(--nm-r-sm);
  background-color: rgba(0, 53, 74, 0.48);
  border: 1px solid rgba(56, 189, 248, 0.28);
  font-family: var(--nm-font-body);
  font-size: 12px;
  color: var(--nm-on-primary-container);
}

.nm-drawer-body {
  flex: 1;
  min-height: 0;
  overflow-y: auto;
  padding: var(--nm-md);
  display: flex;
  flex-direction: column;
  gap: var(--nm-md);
}

.nm-drawer-empty {
  flex: 1;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  text-align: center;
  gap: var(--nm-sm);
  padding: var(--nm-xl);
  color: var(--nm-on-surface-variant);
  font-family: var(--nm-font-body);
  font-size: 12px;
  line-height: 18px;
}

/* Socket Card */
.nm-socket-card {
  background-color: var(--nm-surface-high);
  border: 1px solid rgba(56, 189, 248, 0.24);
  border-radius: var(--nm-r-md);
  padding: var(--nm-md);
  display: flex;
  flex-direction: column;
  gap: var(--nm-sm);
}

.nm-socket-card--closing {
  background-color: rgba(15, 23, 42, 0.62);
  border-color: var(--nm-outline);
  opacity: 0.8;
}

.nm-socket-card-top {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-sm);
}

.nm-socket-proc {
  font-family: var(--nm-font-mono);
  font-size: 13px;
  font-weight: 500;
  color: var(--nm-on-surface);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}

.nm-state-badge {
  padding: 2px 7px;
  border-radius: var(--nm-r-xs);
  font-family: var(--nm-font-body);
  font-size: 10px;
  font-weight: 600;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  border: 1px solid transparent;
  flex-shrink: 0;
}

.nm-state-badge--active {
  background-color: var(--nm-success-container);
  color: var(--nm-on-success-container);
  border-color: rgba(16, 185, 129, 0.35);
}

.nm-state-badge--closing {
  background-color: var(--nm-rose-container);
  color: var(--nm-on-rose-container);
  border-color: rgba(244, 63, 94, 0.35);
}

.nm-meta-grid {
  display: grid;
  grid-template-columns: 74px minmax(0, 1fr);
  row-gap: 4px;
  column-gap: var(--nm-sm);
  align-items: baseline;
}

.nm-meta-key {
  font-family: var(--nm-font-body);
  font-size: 10px;
  font-weight: 600;
  letter-spacing: 0.08em;
  color: var(--nm-on-surface-variant);
  text-transform: uppercase;
}

.nm-meta-val {
  font-family: var(--nm-font-mono);
  font-size: 12px;
  color: var(--nm-on-surface);
  font-variant-numeric: tabular-nums;
  word-break: break-word;
}

.nm-meta-val--selectable {
  word-break: break-all;
  user-select: text;
}

.nm-meta-val--amber {
  color: var(--nm-amber);
}

.nm-meta-val--muted {
  color: var(--nm-on-surface-variant);
}

.nm-endpoint-wrap {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 5px;
}

.nm-port-badge {
  display: inline-flex;
  align-items: center;
  padding: 1px 5px;
  border-radius: var(--nm-r-xs);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  font-weight: 500;
  line-height: 1.25;
  white-space: nowrap;
}

.nm-port-badge--amber {
  background-color: var(--nm-amber-container);
  color: var(--nm-on-amber-container);
  border: 1px solid rgba(251, 191, 36, 0.42);
}

.nm-port-badge--rose {
  background-color: var(--nm-rose-container);
  color: var(--nm-on-rose-container);
  border: 1px solid rgba(244, 63, 94, 0.42);
}

.nm-cmdline-block {
  display: flex;
  flex-direction: column;
  gap: 4px;
  padding-top: 6px;
  border-top: 1px solid var(--nm-border-subtle);
}

.nm-cmdline-code {
  display: block;
  margin: 0;
  padding: 6px 8px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-low);
  border: 1px solid var(--nm-border-subtle);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  line-height: 1.45;
  color: var(--nm-on-surface-variant);
  word-break: break-all;
  white-space: pre-wrap;
  user-select: text;
}

/* Summary / Top Talkers Cards */
.nm-summary-card {
  background-color: var(--nm-surface-high);
  border: 1px solid var(--nm-border-primary);
  border-radius: var(--nm-r-md);
  padding: var(--nm-md);
  display: flex;
  flex-direction: column;
  gap: var(--nm-sm);
}

.nm-summary-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-sm);
}

.nm-summary-list {
  display: flex;
  flex-direction: column;
  gap: var(--nm-sm);
}

.nm-summary-item {
  display: flex;
  flex-direction: column;
  gap: 4px;
}

.nm-summary-row {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-sm);
  font-family: var(--nm-font-mono);
  font-size: 12px;
}

.nm-summary-name {
  color: var(--nm-on-surface);
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
  min-width: 0;
}

.nm-summary-metric {
  font-variant-numeric: tabular-nums;
  flex-shrink: 0;
}

.nm-bar-track {
  width: 100%;
  height: 6px;
  border-radius: var(--nm-r-full);
  background-color: var(--nm-surface-low);
  overflow: hidden;
}

.nm-bar-fill {
  height: 100%;
  border-radius: var(--nm-r-full);
  transition: width 180ms ease-out;
}

/* === BOTTOM STREAM DOCK === */
.nm-dock {
  flex-shrink: 0;
  width: 100%;
  background-color: var(--nm-surface-container);
  border-top: 1px solid var(--nm-border-primary);
  display: flex;
  flex-direction: column;
  z-index: 20;
}

.nm-dock-bar {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: var(--nm-md);
  padding: 5px var(--nm-lg);
  min-height: 36px;
  background-color: var(--nm-surface-low);
  flex-wrap: wrap;
}

.nm-dock-bar--expanded {
  border-bottom: 1px solid var(--nm-border-subtle);
}

.nm-dock-title-group {
  display: flex;
  align-items: center;
  gap: var(--nm-sm);
  flex-wrap: wrap;
}

.nm-dock-title {
  font-family: var(--nm-font-headline);
  font-size: 13px;
  font-weight: 600;
  letter-spacing: 0.04em;
  color: var(--nm-on-surface);
  text-transform: uppercase;
}

.nm-count-badge {
  padding: 1px 8px;
  border-radius: var(--nm-r-full);
  background-color: var(--nm-surface-high);
  border: 1px solid var(--nm-border-primary);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  color: var(--nm-primary);
  font-variant-numeric: tabular-nums;
}

.nm-count-badge--offline {
  border-color: var(--nm-outline);
  color: var(--nm-on-surface-variant);
}

.nm-filter-badge {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  padding: 2px 6px 2px 8px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-primary-container);
  color: var(--nm-on-primary-container);
  border: 1px solid rgba(56, 189, 248, 0.35);
  font-family: var(--nm-font-mono);
  font-size: 11px;
}

.nm-filter-badge-close {
  appearance: none;
  border: none;
  background: transparent;
  color: inherit;
  display: inline-flex;
  align-items: center;
  padding: 0;
  cursor: pointer;
}

.nm-filter-badge-close:hover {
  color: #ffffff;
}

.nm-dock-controls {
  display: flex;
  align-items: center;
  gap: var(--nm-sm);
  flex-wrap: wrap;
}

.nm-buffered-badge {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 3px 8px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-amber-container);
  color: var(--nm-on-amber-container);
  border: 1px solid rgba(251, 191, 36, 0.42);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  font-variant-numeric: tabular-nums;
}

.nm-buffered-dot {
  width: 6px;
  height: 6px;
  border-radius: var(--nm-r-full);
  background-color: var(--nm-amber);
}

.nm-search-wrap {
  position: relative;
  display: flex;
  align-items: center;
}

.nm-search-icon {
  position: absolute;
  left: 8px;
  color: var(--nm-on-surface-variant);
  pointer-events: none;
  display: inline-flex;
}

.nm-search-input {
  width: 240px;
  padding: 4px 26px 4px 26px;
  border-radius: var(--nm-r-sm);
  background-color: var(--nm-surface-container);
  border: 1px solid var(--nm-border-primary);
  color: var(--nm-on-surface);
  font-family: var(--nm-font-mono);
  font-size: 12px;
  transition: border-color var(--nm-ease-state);
}

.nm-search-input::placeholder {
  color: var(--nm-on-surface-variant);
}

.nm-search-input:focus {
  outline: none;
  border-color: var(--nm-primary);
}

.nm-search-input:disabled {
  opacity: 0.5;
  border-color: var(--nm-outline);
  cursor: not-allowed;
}

.nm-search-clear {
  appearance: none;
  border: none;
  background: transparent;
  position: absolute;
  right: 6px;
  color: var(--nm-on-surface-variant);
  display: inline-flex;
  align-items: center;
  padding: 2px;
  cursor: pointer;
}

.nm-search-clear:hover {
  color: var(--nm-on-surface);
}

.nm-table-wrap {
  width: 100%;
  height: 168px;
  overflow: auto;
  background-color: var(--nm-surface-container);
}

.nm-table {
  width: 100%;
  border-collapse: collapse;
  text-align: left;
}

.nm-table thead {
  position: sticky;
  top: 0;
  z-index: 5;
  background-color: var(--nm-surface-low);
}

.nm-table th {
  padding: 5px 12px;
  border-bottom: 1px solid var(--nm-border-subtle);
  font-family: var(--nm-font-body);
  font-size: 10px;
  font-weight: 600;
  letter-spacing: 0.08em;
  color: var(--nm-on-surface-variant);
  text-transform: uppercase;
  white-space: nowrap;
}

.nm-table th:first-child,
.nm-table td:first-child {
  padding-left: var(--nm-lg);
}

.nm-table th:last-child,
.nm-table td:last-child {
  padding-right: var(--nm-lg);
}

.nm-stream-row {
  cursor: pointer;
  border-bottom: 1px solid var(--nm-outline-variant);
  border-left: 2px solid transparent;
  transition: background-color var(--nm-ease-state);
}

.nm-stream-row:hover {
  background-color: rgba(15, 23, 42, 0.72);
}

.nm-stream-row--selected {
  background-color: rgba(0, 53, 74, 0.42);
  border-left-color: var(--nm-primary);
}

.nm-stream-row--selected:hover {
  background-color: rgba(0, 53, 74, 0.56);
}

.nm-table td {
  padding: 4px 12px;
  font-family: var(--nm-font-mono);
  font-size: 12px;
  white-space: nowrap;
  font-variant-numeric: tabular-nums;
}

.nm-td-time {
  color: var(--nm-on-surface-variant);
  width: 112px;
}

.nm-td-proc {
  color: var(--nm-primary);
  width: 132px;
}

.nm-td-dest {
  color: var(--nm-on-surface);
}

.nm-td-asn {
  color: var(--nm-amber);
  max-width: 340px;
  overflow: hidden;
  text-overflow: ellipsis;
}

.nm-td-loc {
  color: var(--nm-secondary);
  text-align: right;
}

.nm-stream-row--selected .nm-td-loc {
  color: var(--nm-on-secondary-container);
}

.nm-dest-cell {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}

.nm-dock-empty {
  height: 168px;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: var(--nm-sm);
  padding: 0 var(--nm-lg);
  text-align: center;
  background-color: var(--nm-surface-container);
}

.nm-dock-empty-title {
  display: inline-flex;
  align-items: center;
  gap: var(--nm-sm);
  font-family: var(--nm-font-mono);
  font-size: 12px;
  color: var(--nm-on-surface);
}

.nm-dock-empty-sub {
  margin: 0;
  font-family: var(--nm-font-body);
  font-size: 12px;
  color: var(--nm-on-surface-variant);
}

.nm-dock-empty-sub code {
  font-family: var(--nm-font-mono);
  font-size: 11px;
  color: var(--nm-amber);
}

/* === DISPLAY MODE === */
.nm-display-pill-anchor {
  position: absolute;
  bottom: 28px;
  left: 32px;
  z-index: 20;
  pointer-events: none;
}

.nm-display-pill {
  pointer-events: auto;
  display: inline-flex;
  align-items: center;
  gap: var(--nm-md);
  padding: 8px 16px;
  border-radius: var(--nm-r-full);
  background-color: rgba(10, 15, 28, 0.74);
  backdrop-filter: blur(12px);
  -webkit-backdrop-filter: blur(12px);
  border: 1px solid rgba(56, 189, 248, 0.25);
  box-shadow: 0 8px 32px rgba(0, 0, 0, 0.45);
}

.nm-display-brand {
  display: inline-flex;
  align-items: center;
  gap: var(--nm-sm);
}

.nm-display-title {
  font-family: var(--nm-font-headline);
  font-size: 13px;
  font-weight: 600;
  letter-spacing: 0.12em;
  color: var(--nm-on-surface);
}

.nm-display-sep {
  color: rgba(148, 163, 184, 0.45);
  user-select: none;
}

.nm-display-metric {
  font-family: var(--nm-font-mono);
  font-size: 12px;
  letter-spacing: 0.05em;
  color: var(--nm-on-surface);
  font-variant-numeric: tabular-nums;
}

.nm-display-rate {
  font-family: var(--nm-font-mono);
  font-size: 12px;
  letter-spacing: 0.05em;
  color: var(--nm-primary);
  font-variant-numeric: tabular-nums;
}

.nm-display-analyze-btn {
  appearance: none;
  margin-left: 4px;
  padding: 4px 12px;
  border-radius: var(--nm-r-full);
  background-color: rgba(0, 53, 74, 0.85);
  color: var(--nm-on-primary-container);
  border: 1px solid rgba(56, 189, 248, 0.4);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  letter-spacing: 0.06em;
  text-transform: uppercase;
  cursor: pointer;
  transition: background-color var(--nm-ease-state), color var(--nm-ease-state);
}

.nm-display-analyze-btn:hover {
  background-color: var(--nm-primary);
  color: var(--nm-on-primary);
}

.nm-display-top-right {
  position: absolute;
  top: 24px;
  right: 32px;
  z-index: 20;
  display: inline-flex;
  align-items: center;
  gap: var(--nm-md);
}

.nm-display-clock {
  font-family: var(--nm-font-mono);
  font-size: 12px;
  letter-spacing: 0.1em;
  color: rgba(148, 163, 184, 0.88);
  font-variant-numeric: tabular-nums;
  text-shadow: 0 1px 6px rgba(0, 0, 0, 0.8);
}

.nm-display-fs-btn {
  appearance: none;
  display: inline-flex;
  align-items: center;
  gap: 5px;
  padding: 4px 10px;
  border-radius: var(--nm-r-full);
  background-color: rgba(10, 15, 28, 0.62);
  backdrop-filter: blur(10px);
  -webkit-backdrop-filter: blur(10px);
  border: 1px solid rgba(56, 189, 248, 0.22);
  color: var(--nm-on-surface-variant);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  cursor: pointer;
  transition: color var(--nm-ease-state), border-color var(--nm-ease-state);
}

.nm-display-fs-btn:hover {
  color: var(--nm-on-surface);
  border-color: rgba(56, 189, 248, 0.48);
}

/* === GLOBE HOVER TOOLTIP === */
.nm-tooltip {
  position: fixed;
  pointer-events: none;
  z-index: 50;
  max-width: 296px;
  padding: 10px 12px;
  border-radius: var(--nm-r-md);
  background-color: rgba(10, 15, 28, 0.9);
  backdrop-filter: blur(12px);
  -webkit-backdrop-filter: blur(12px);
  border: 1px solid rgba(56, 189, 248, 0.35);
  box-shadow: 0 10px 30px rgba(0, 0, 0, 0.55);
  color: var(--nm-on-surface);
  font-family: var(--nm-font-mono);
  font-size: 11px;
  line-height: 1.5;
  font-variant-numeric: tabular-nums;
}

.nm-tooltip-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  margin-bottom: 3px;
}

.nm-tooltip-title {
  font-family: var(--nm-font-headline);
  font-size: 13px;
  font-weight: 600;
  color: var(--nm-on-surface);
}

.nm-tooltip-dot-wrap {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex-shrink: 0;
}

.nm-tooltip-dot {
  width: 8px;
  height: 8px;
  border-radius: 9999px;
}

.nm-tooltip-dot--risk {
  box-shadow: 0 0 0 2px rgba(251, 191, 36, 0.72);
}

.nm-tooltip-proc {
  color: var(--nm-primary);
}

.nm-tooltip-asn {
  color: var(--nm-amber);
}

.nm-tooltip-metrics {
  margin-top: 5px;
  padding-top: 5px;
  border-top: 1px solid rgba(56, 189, 248, 0.16);
  color: var(--nm-on-surface);
}
EOF

echo "Created $WEB_DIR/src/styles/netmon.css"

# Safely add Google Fonts links to web/index.html if present and not already added
INDEX_HTML="$WEB_DIR/index.html"
if [[ -f "$INDEX_HTML" ]]; then
  if ! grep -q "Space+Grotesk" "$INDEX_HTML"; then
    python3 - "$INDEX_HTML" <<'PY'
import sys
path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    html = f.read()

font_tags = (
    '  <link rel="preconnect" href="https://fonts.googleapis.com" />\n'
    '  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />\n'
    '  <link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600&family=JetBrains+Mono:wght@400;500;600&family=Space+Grotesk:wght@500;600;700&display=swap" rel="stylesheet" />\n'
)

if "</head>" in html:
    html = html.replace("</head>", font_tags + "</head>", 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(html)
    print(f"Added Google Fonts links to {path}")
else:
    print(f"Warning: </head> not found in {path}; skipped font injection.")
PY
  else
    echo "Google Fonts already present in $INDEX_HTML; skipped."
  fi
fi
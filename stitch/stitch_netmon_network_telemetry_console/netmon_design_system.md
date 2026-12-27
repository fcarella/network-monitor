---
name: "NETMON Cyber-NOC Telemetry System"
description: "Dark-mode tactical observability console design system pairing deep obsidian surfaces, crisp cyan hairlines, semantic thermal traffic tiers, and tabular monospace telemetry."
---

## Overview

NETMON is a real-time Linux host outbound network telemetry monitor centered around a 3D interactive WebGL globe. The aesthetic is a refined Cyber-NOC / tactical observability console—crisp, atmospheric, modern, and legible (high-end aerospace and Grafana-meets-Linear dark precision, avoiding cluttered retro hacker tropes).

Every surface steps cleanly from a deep obsidian void (`#030712`) to elevated chrome (`#0a0f1c`) framed by crisp 1px translucent cyan borders (`rgba(56, 189, 248, 0.18)`). Information density is high yet uncrowded, relying on strict tabular monospace alignment for network identifiers and semantic thermal color coding for traffic share.

## Colors

The color system anchors on deep obsidian neutrals paired with electric cyan primary accents, soft violet location markers, and a three-tier thermal scale (`cyan` <5%, `amber` 5–20%, `rose` >20%) plus semantic connection states (`success` emerald, `warning` amber, `error` red).

```yaml
colors:
  surface: "#030712"
  on-surface: "#F1F5F9"
  on-surface-variant: "#94A3B8"
  surface-container-low: "#050b18"
  surface-container: "#0a0f1c"
  surface-container-high: "#0f172a"
  surface-container-highest: "#162033"
  primary: "#38bdf8"
  on-primary: "#001E2C"
  primary-container: "#00354A"
  on-primary-container: "#C4E7FF"
  secondary: "#a855f7"
  on-secondary: "#270047"
  secondary-container: "#490080"
  on-secondary-container: "#F0DBFF"
  amber: "#fbbf24"
  on-amber: "#261A00"
  amber-container: "#402D00"
  on-amber-container: "#FFDF9F"
  rose: "#f43f5e"
  on-rose: "#40000D"
  rose-container: "#40000D"
  on-rose-container: "#FFB2B7"
  success: "#10b981"
  on-success: "#002113"
  success-container: "#003824"
  on-success-container: "#6FFBBE"
  warning: "#f59e0b"
  on-warning: "#2A1700"
  error: "#ef4444"
  on-error: "#410004"
  outline: "#1E293B"
  outline-variant: "#162338"
  white: "#ffffff"
```

## Typography

Clean geometric sans-serif (`Space Grotesk` for headings and brand wordmark, `Inter` for UI labels and metadata) paired with `JetBrains Mono` with `tabular-nums` for IPs, ports, ASNs, byte counts, transfer rates, timestamps, and command lines.

```yaml
typography:
  headline-lg:
    fontFamily: "Space Grotesk"
    fontSize: 20px
    fontWeight: 600
    lineHeight: 26px
    letterSpacing: -0.02em
  headline-md:
    fontFamily: "Space Grotesk"
    fontSize: 16px
    fontWeight: 600
    lineHeight: 22px
    letterSpacing: -0.01em
  headline-sm:
    fontFamily: "Space Grotesk"
    fontSize: 13px
    fontWeight: 600
    lineHeight: 18px
    letterSpacing: 0.04em
  body-md:
    fontFamily: "Inter"
    fontSize: 13px
    fontWeight: 400
    lineHeight: 18px
    letterSpacing: 0px
  body-sm:
    fontFamily: "Inter"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 16px
    letterSpacing: 0px
  label-md:
    fontFamily: "Inter"
    fontSize: 12px
    fontWeight: 500
    lineHeight: 16px
    letterSpacing: 0.02em
  label-sm:
    fontFamily: "Inter"
    fontSize: 12px
    fontWeight: 600
    lineHeight: 14px
    letterSpacing: 0.06em
  label-xs:
    fontFamily: "Inter"
    fontSize: 12px
    fontWeight: 600
    lineHeight: 12px
    letterSpacing: 0.08em
  mono-md:
    fontFamily: "JetBrains Mono"
    fontSize: 13px
    fontWeight: 500
    lineHeight: 18px
    letterSpacing: 0px
  mono-sm:
    fontFamily: "JetBrains Mono"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 16px
    letterSpacing: 0px
  mono-xs:
    fontFamily: "JetBrains Mono"
    fontSize: 12px
    fontWeight: 400
    lineHeight: 14px
    letterSpacing: 0px
```

## Layout & Spacing

A non-overlapping 3-region console shell built for `1440×900` widescreen viewports:
1. Top Header & Filter Strip (full-width docked bar with primary telemetry strip + secondary process filter & thermal legend strip).
2. Middle Workspace Row (`flex-1`, split horizontally between the unoccluded 3D Globe Viewport on the left/center and the docked 380px Right-side Inspector Drawer).
3. Bottom Collapsible Stream Dock (full-width ~200px docked live connection table).

Spacing follows a strict 4px base grid.

```yaml
spacing:
  gutter-xs: 4px
  gutter-sm: 8px
  gutter-md: 12px
  gutter-lg: 16px
  gutter-xl: 24px
```

## Elevation & Depth

Panels use tonal stepping (`#030712` → `#050b18` → `#0a0f1c` → `#0f172a`) combined with crisp 1px translucent cyan borders (`rgba(56, 189, 248, 0.18)`) rather than heavy drop shadows. Only the floating globe hover tooltip uses subtle backdrop blur (`backdrop-blur-md`) and an ambient dark shadow to lift off the 3D WebGL canvas.

## Shapes

Technical, sharp-edged geometry with restrained corner radii. Controls, badges, and socket cards use `4px` to `6px` radii; pills and status dots use `9999px`.

```yaml
rounded:
  xs: 2px
  sm: 4px
  DEFAULT: 6px
  md: 8px
  full: 9999px
```

## Motion & Micro-interaction

Fast, mechanical state transitions (`100ms` ease-out) for filter chips, segmented toggles, and table row selection. Smooth `200ms` deceleration for drawer/dock collapse transitions.

```yaml
motion:
  state-change:
    duration: 100ms
    delay: 0ms
    timingFunction: ease-out
  panel-toggle:
    duration: 200ms
    delay: 0ms
    timingFunction: cubic-bezier(0.2, 0, 0, 1)
```

## Voice & Content Strategy

Concise, technical, uppercase kickers (`DESTINATION INSPECTOR`, `LIVE CONNECTION STREAM`, `CMDLINE`) paired with exact domain telemetry (`AS13335 Cloudflare, Inc.`, `ESTABLISHED`, `CLOSING`, `TRUNK ×6`). All numerical values, timestamps, coordinates, IPv4/IPv6 addresses, and byte rates use `tabular-nums` monospace formatting.

## Components

Component implementations live as individual HTML sticker sheet files in
`components/`. Each file contains the canonical, styled HTML components with
`<!-- COMPONENT: name -->` comment markers. Read each file before use.

- **Button** → `@components/button.html` — `button-primary`, `button-icon`, `button-with-icon`
- **Card** → `@components/card.html` — `card-elevated`, `card-action`, `card-interactive`, `card-interactive-2`
- **Chip** → `@components/chip.html` — `chip-action`, `chip-input`, `chip-with-icon`
- **Table** → `@components/table.html` — `table-standard`, `table-interactive`, `table-selectable`

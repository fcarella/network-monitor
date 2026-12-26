#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEB_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

cat << 'EOF' > "${WEB_DIR}/src/utils/telemetryModel.test.ts"
/**
 * @file telemetryModel.test.ts
 * @brief Vitest unit suite verifying connection lifecycle decay, stale-rate expiration,
 *        thermal traffic weighting, Null Island filtering, and coordinate trunking.
 */
import { describe, expect, it } from 'vitest';
import type { TrackedConnection } from '../types/telemetry';
import {
  FADE_DURATION_MS,
  RATE_STALE_MS,
  advanceConnectionLifecycle,
  computeTrafficShare,
  deriveGlobeTelemetry,
  escapeHtml,
  formatAsnLabel,
  formatByteCount,
  formatByteRate,
  getThermalColor,
  makeCoordKey,
} from './telemetryModel';

function makeConnection(overrides: Partial<TrackedConnection> = {}): TrackedConnection {
  return {
    type: 'connection_open',
    timestamp: '2026-12-26T12:00:00.000Z',
    key: '192.168.1.10:50000->8.8.8.8:443',
    localIp: '192.168.1.10',
    localPort: 50000,
    destIp: '8.8.8.8',
    destPort: 443,
    process: 'firefox',
    pid: 1234,
    state: 'ESTABLISHED',
    latitude: 37.751,
    longitude: -97.822,
    city: 'Wichita',
    country: 'US',
    asn: 15169,
    org: 'GOOGLE',
    status: 'active',
    bytesSent: 500,
    bytesReceived: 1500,
    bytes: 2000,
    bytesPerSec: 1000,
    lastTrafficAt: 10_000,
    trafficShare: 0,
    opacity: 1.0,
    ...overrides,
  };
}

describe('telemetryModel formatting & color helpers', () => {
  it('formats coordinate keys, ASN tags, byte counts, and escapes HTML', () => {
    expect(makeCoordKey(45.42154, -75.69724)).toBe('45.422,-75.697');
    expect(formatAsnLabel(15169, 'GOOGLE')).toBe('AS15169 GOOGLE');
    expect(formatAsnLabel(15169, '')).toBe('AS15169');
    expect(formatAsnLabel(0, 'Cloudflare')).toBe('Cloudflare');
    expect(formatAsnLabel(0, '')).toBe('Unknown ASN');

    expect(formatByteCount(512)).toBe('512 B');
    expect(formatByteCount(2048)).toBe('2.0 KB');
    expect(formatByteCount(5 * 1024 * 1024)).toBe('5.00 MB');
    expect(formatByteRate(1024)).toBe('1.0 KB/s');

    expect(escapeHtml('<script>"x" & \'y\'</script>')).toBe(
      '&lt;script&gt;&quot;x&quot; &amp; &#39;y&#39;&lt;/script&gt;'
    );
  });

  it('assigns cyan, amber, and rose/white thermal tiers with scaled opacity', () => {
    const low = getThermalColor(0.02, 0.5);
    expect(low[0]).toContain('14, 165, 233, 0.275');

    const mid = getThermalColor(0.1, 1.0);
    expect(mid[0]).toContain('245, 158, 11, 0.800');

    const high = getThermalColor(0.4, 1.0);
    expect(high[0]).toContain('244, 63, 94, 0.950');
    expect(high[1]).toContain('255, 255, 255, 1.000');
  });

  it('blends live throughput (80%) and cumulative bytes (20%), with idle fallbacks', () => {
    // Active rates: 80% of (0.5) + 20% of (0.25) = 0.45
    expect(computeTrafficShare(250, 500, 1000, 1000, 4)).toBeCloseTo(0.45, 5);
    // Idle rates: falls back to cumulative bytes share
    expect(computeTrafficShare(250, 0, 1000, 0, 4)).toBeCloseTo(0.25, 5);
    // Zero bytes & zero rate: equal split across sockets
    expect(computeTrafficShare(0, 0, 0, 0, 4)).toBeCloseTo(0.25, 5);
  });
});

describe('advanceConnectionLifecycle', () => {
  it('preserves map reference when idle and no thresholds are crossed', () => {
    const initial = new Map<string, TrackedConnection>([
      ['k1', makeConnection({ bytesPerSec: 0, lastTrafficAt: 1000 })],
    ]);
    const next = advanceConnectionLifecycle(initial, 5000);
    expect(next).toBe(initial);
  });

  it('expires stale instantaneous rate after RATE_STALE_MS', () => {
    const initial = new Map<string, TrackedConnection>([
      ['k1', makeConnection({ bytesPerSec: 4096, lastTrafficAt: 1000 })],
    ]);
    const beforeStale = advanceConnectionLifecycle(initial, 1000 + RATE_STALE_MS - 1);
    expect(beforeStale).toBe(initial);

    const atStale = advanceConnectionLifecycle(initial, 1000 + RATE_STALE_MS);
    expect(atStale.get('k1')?.bytesPerSec).toBe(0);
  });

  it('fades decaying sockets linearly and deletes them after FADE_DURATION_MS', () => {
    const initial = new Map<string, TrackedConnection>([
      ['k1', makeConnection({ status: 'decaying', closedAt: 1000, opacity: 1.0, bytesPerSec: 0 })],
    ]);

    const mid = advanceConnectionLifecycle(initial, 1000 + FADE_DURATION_MS / 2);
    expect(mid.get('k1')?.opacity).toBeCloseTo(0.5, 2);

    const expired = advanceConnectionLifecycle(mid, 1000 + FADE_DURATION_MS);
    expect(expired.size).toBe(0);
  });
});

describe('deriveGlobeTelemetry', () => {
  it('filters Null Island (0, 0) and anchors arcs to dynamic host coordinates', () => {
    const conns = new Map<string, TrackedConnection>([
      ['valid', makeConnection({ key: 'valid', latitude: 51.5074, longitude: -0.1278, city: 'London', country: 'GB' })],
      ['null-island', makeConnection({ key: 'null-island', latitude: 0, longitude: 0, city: '', country: '' })],
    ]);

    const result = deriveGlobeTelemetry({
      connections: conns,
      selectedProcess: null,
      isTrunked: false,
      hostLat: 43.6532,
      hostLng: -79.3832,
    });

    expect(result.liveSocketCount).toBe(2);
    expect(result.arcs).toHaveLength(1);
    expect(result.arcs[0].startLat).toBe(43.6532);
    expect(result.arcs[0].startLng).toBe(-79.3832);
    expect(result.arcs[0].endLat).toBe(51.5074);
  });

  it('aggregates co-located sockets in trunked mode and tracks mixed decay state', () => {
    const conns = new Map<string, TrackedConnection>([
      [
        's1',
        makeConnection({
          key: 's1',
          process: 'firefox',
          latitude: 50.1109,
          longitude: 8.6821,
          city: 'Frankfurt',
          country: 'DE',
          bytes: 1000,
          bytesPerSec: 300,
          status: 'active',
        }),
      ],
      [
        's2',
        makeConnection({
          key: 's2',
          process: '<curl>',
          latitude: 50.11091,
          longitude: 8.68211,
          city: 'Frankfurt',
          country: 'DE',
          asn: 13335,
          org: 'CLOUDFLARENET',
          bytes: 2000,
          bytesPerSec: 0,
          status: 'decaying',
          opacity: 0.4,
        }),
      ],
    ]);

    const trunked = deriveGlobeTelemetry({
      connections: conns,
      selectedProcess: null,
      isTrunked: true,
      hostLat: 45.4215,
      hostLng: -75.6972,
    });

    expect(trunked.arcs).toHaveLength(1);
    expect(trunked.arcs[0].connectionCount).toBe(2);
    expect(trunked.arcs[0].totalBytes).toBe(3000);
    expect(trunked.arcs[0].bytesPerSec).toBe(300);
    expect(trunked.arcs[0].isDecaying).toBe(false);
    expect(trunked.arcs[0].processes).toEqual(['firefox', '<curl>']);
    expect(trunked.arcs[0].orgs).toEqual(['AS15169 GOOGLE', 'AS13335 CLOUDFLARENET']);
    expect(trunked.points[0].label).toContain('&lt;curl&gt;');
  });

  it('retains global traffic-share denominator when filtering by process', () => {
    const conns = new Map<string, TrackedConnection>([
      [
        's1',
        makeConnection({
          key: 's1',
          process: 'firefox',
          bytes: 1000,
          bytesPerSec: 100,
        }),
      ],
      [
        's2',
        makeConnection({
          key: 's2',
          process: 'curl',
          latitude: 48.8566,
          longitude: 2.3522,
          bytes: 9000,
          bytesPerSec: 900,
        }),
      ],
    ]);

    const filtered = deriveGlobeTelemetry({
      connections: conns,
      selectedProcess: 'firefox',
      isTrunked: false,
      hostLat: 45.4215,
      hostLng: -75.6972,
    });

    expect(filtered.liveSocketCount).toBe(2);
    expect(filtered.totalBytesPerSec).toBe(1000);
    expect(filtered.arcs).toHaveLength(1);
    // firefox accounts for 10% of both bytes and rate globally
    expect(filtered.arcs[0].trafficShare).toBeCloseTo(0.1, 5);
  });
});
EOF

echo "Created src/utils/telemetryModel.test.ts"
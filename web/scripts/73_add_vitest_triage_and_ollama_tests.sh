#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -d "web/src/utils" ]]; then
  WEB_DIR="web"
elif [[ -d "src/utils" ]]; then
  WEB_DIR="."
else
  echo "Error: Could not find web/src/utils. Run from repo root or web/." >&2
  exit 1
fi

# 1. Triage, port classification, mute filtering, and Top Talkers tests
cat <<'EOF' > "$WEB_DIR/src/utils/telemetryTriage.test.ts"
import { describe, expect, it } from 'vitest';
import type { ConnectionOpenEvent, TrackedConnection } from '../types/telemetry';
import {
  buildSnapshotPrompt,
  buildSocketExplainPrompt,
  buildTelemetryAiSnapshot,
  classifyPort,
  computeTopTalkers,
  deriveGlobeTelemetry,
  formatSnapshotForClipboard,
} from './telemetryModel';

function makeConn(overrides: Partial<TrackedConnection> = {}): TrackedConnection {
  const key = overrides.key ?? '10.0.0.2:50000->104.21.48.12:443';
  const bytesSent = overrides.bytesSent ?? 1024;
  const bytesReceived = overrides.bytesReceived ?? 4096;
  return {
    type: 'connection_open',
    timestamp: '2026-12-27T14:00:00.000Z',
    key,
    localIp: '10.0.0.2',
    localPort: 50000,
    destIp: '104.21.48.12',
    destPort: 443,
    process: 'firefox',
    pid: 1234,
    state: 'ESTABLISHED',
    latitude: 50.1109,
    longitude: 8.6821,
    city: 'Frankfurt',
    country: 'DE',
    asn: 13335,
    org: 'Cloudflare, Inc.',
    status: 'active',
    bytesSent,
    bytesReceived,
    bytes: overrides.bytes ?? bytesSent + bytesReceived,
    bytesPerSec: 1000,
    lastTrafficAt: 1_000_000,
    trafficShare: 0,
    opacity: 1,
    ...overrides,
  };
}

function makeOpenEvent(overrides: Partial<ConnectionOpenEvent> = {}): ConnectionOpenEvent {
  return {
    type: 'connection_open',
    timestamp: '2026-12-27T14:00:00.000Z',
    key: '10.0.0.2:50000->104.21.48.12:443',
    localIp: '10.0.0.2',
    localPort: 50000,
    destIp: '104.21.48.12',
    destPort: 443,
    process: 'firefox',
    pid: 1234,
    state: 'ESTABLISHED',
    latitude: 50.1109,
    longitude: 8.6821,
    city: 'Frankfurt',
    country: 'DE',
    asn: 13335,
    org: 'Cloudflare, Inc.',
    ...overrides,
  };
}

describe('classifyPort', () => {
  it('returns null for standard ports and invalid port numbers', () => {
    expect(classifyPort(443)).toBeNull();
    expect(classifyPort(80)).toBeNull();
    expect(classifyPort(53)).toBeNull();
    expect(classifyPort(0)).toBeNull();
    expect(classifyPort(-5)).toBeNull();
    expect(classifyPort(Number.NaN)).toBeNull();
  });

  it('classifies notable P2P, remote-access, alt-http, and Tor ports with severity', () => {
    expect(classifyPort(6881)).toEqual({
      port: 6881,
      tag: 'P2P',
      label: ':6881 [P2P]',
      severity: 'amber',
    });
    expect(classifyPort(51413)?.tag).toBe('P2P');
    expect(classifyPort(8080)).toEqual({
      port: 8080,
      tag: 'ALT-HTTP',
      label: ':8080 [ALT-HTTP]',
      severity: 'rose',
    });
    expect(classifyPort(9050)?.severity).toBe('rose');
    expect(classifyPort(22)?.severity).toBe('amber');
  });
});

describe('deriveGlobeTelemetry with mutedProcesses', () => {
  it('excludes muted processes case-insensitively while preserving global denominators', () => {
    const connections = new Map<string, TrackedConnection>([
      [
        'k1',
        makeConn({
          key: 'k1',
          process: 'stremio',
          bytes: 800,
          bytesPerSec: 800,
          latitude: 50.11,
          longitude: 8.68,
        }),
      ],
      [
        'k2',
        makeConn({
          key: 'k2',
          process: 'Firefox',
          bytes: 200,
          bytesPerSec: 200,
          latitude: 39.04,
          longitude: -77.48,
          city: 'Ashburn',
          country: 'US',
        }),
      ],
    ]);

    const result = deriveGlobeTelemetry({
      connections,
      selectedProcess: null,
      mutedProcesses: new Set(['firefox']),
      isTrunked: true,
      hostLat: 43.65,
      hostLng: -79.38,
    });

    expect(result.arcs).toHaveLength(1);
    expect(result.arcs[0].process).toBe('stremio');
    expect(result.arcs[0].trafficShare).toBeCloseTo(0.8, 5);
    expect(result.liveSocketCount).toBe(2);
    expect(result.totalBytesPerSec).toBe(1000);
  });

  it('allows solo selectedProcess to override a muted process entry', () => {
    const connections = new Map<string, TrackedConnection>([
      ['k1', makeConn({ key: 'k1', process: 'firefox' })],
    ]);

    const result = deriveGlobeTelemetry({
      connections,
      selectedProcess: 'firefox',
      mutedProcesses: new Set(['firefox']),
      isTrunked: false,
      hostLat: 43.65,
      hostLng: -79.38,
    });

    expect(result.arcs).toHaveLength(1);
    expect(result.arcs[0].process).toBe('firefox');
  });
});

describe('computeTopTalkers', () => {
  it('ranks processes and ASNs by traffic share and ignores decaying rates', () => {
    const connections = new Map<string, TrackedConnection>([
      [
        's1',
        makeConn({
          key: 's1',
          process: 'stremio',
          asn: 13335,
          org: 'Cloudflare, Inc.',
          bytes: 7000,
          bytesPerSec: 700,
        }),
      ],
      [
        's2',
        makeConn({
          key: 's2',
          process: 'stremio',
          asn: 13335,
          org: 'Cloudflare, Inc.',
          bytes: 1000,
          bytesPerSec: 100,
        }),
      ],
      [
        's3',
        makeConn({
          key: 's3',
          process: 'vite',
          asn: 36459,
          org: 'GitHub, Inc.',
          bytes: 1000,
          bytesPerSec: 200,
        }),
      ],
      [
        's4',
        makeConn({
          key: 's4',
          process: 'curl',
          asn: undefined,
          org: undefined,
          status: 'decaying',
          bytes: 1000,
          bytesPerSec: 9999,
        }),
      ],
    ]);

    const summary = computeTopTalkers(connections, 2);

    expect(summary.totalBytes).toBe(10000);
    expect(summary.totalBytesPerSec).toBe(1000);
    expect(summary.processes).toHaveLength(2);
    expect(summary.processes[0]).toMatchObject({
      label: 'stremio',
      bytesPerSec: 800,
      socketCount: 2,
    });
    expect(summary.processes[0].share).toBeCloseTo(0.8, 5);
    expect(summary.processes[1]).toMatchObject({
      label: 'vite',
      bytesPerSec: 200,
      socketCount: 1,
    });
    expect(summary.asns[0].label).toBe('AS13335 Cloudflare, Inc.');
  });
});

describe('AI snapshot & prompt builders', () => {
  it('flags port, upload-heavy, unattributed PID, and high-share anomalies deterministically', () => {
    const connections = new Map<string, TrackedConnection>([
      [
        'a1',
        makeConn({
          key: 'a1',
          process: 'stremio',
          destPort: 6881,
          bytesSent: 200 * 1024,
          bytesReceived: 10 * 1024,
          bytes: 210 * 1024,
          bytesPerSec: 9000,
          cmdline: '/usr/bin/node ' + 'x'.repeat(150),
        }),
      ],
      [
        'a2',
        makeConn({
          key: 'a2',
          process: 'unknown',
          pid: -1,
          destPort: 443,
          bytesSent: 2048,
          bytesReceived: 4096,
          bytes: 6144,
          bytesPerSec: 100,
        }),
      ],
    ]);

    const recentEvents: ConnectionOpenEvent[] = [
      makeOpenEvent({ key: 'a1', process: 'stremio', destPort: 6881 }),
      makeOpenEvent({ key: 'a1-dup', process: 'stremio', destPort: 6881 }),
    ];

    const snapshot = buildTelemetryAiSnapshot(
      connections,
      { city: 'Toronto', country: 'CA', publicIp: '198.51.100.10' },
      recentEvents
    );

    expect(snapshot.totals.activeSockets).toBe(2);
    expect(snapshot.anomalies.map((a) => a.kind)).toEqual(
      expect.arrayContaining(['port', 'upload-heavy', 'unattributed', 'high-share'])
    );
    expect(snapshot.notableSockets[0].cmdline?.length).toBe(120);
    expect(snapshot.recentDestinations).toHaveLength(1);

    const prompt = buildSnapshotPrompt(snapshot);
    expect(prompt.system).toContain('ONLY facts present');
    expect(prompt.user).toContain('"activeSockets":2');

    const clipboard = formatSnapshotForClipboard(snapshot);
    expect(clipboard).toContain(prompt.system);
    expect(clipboard).toContain(prompt.user);

    const sockPrompt = buildSocketExplainPrompt(connections.get('a1')!);
    expect(sockPrompt.user).toContain(':6881 [P2P]');
  });

  it('does not flag tiny sockets under 64 KB as upload-heavy', () => {
    const connections = new Map<string, TrackedConnection>([
      [
        'tiny',
        makeConn({
          key: 'tiny',
          bytesSent: 1024,
          bytesReceived: 128,
          bytes: 1152,
          bytesPerSec: 0,
        }),
      ],
    ]);

    const snapshot = buildTelemetryAiSnapshot(connections, {}, []);
    expect(snapshot.anomalies.some((a) => a.kind === 'upload-heavy')).toBe(false);
  });
});
EOF

# 2. Ollama streaming client tests
cat <<'EOF' > "$WEB_DIR/src/utils/ollamaClient.test.ts"
import { afterEach, describe, expect, it, vi } from 'vitest';
import {
  DEFAULT_OLLAMA_MODEL,
  OllamaAbortError,
  streamOllamaChat,
} from './ollamaClient';

function makeNdjsonStream(lines: string[]): ReadableStream<Uint8Array> {
  const encoder = new TextEncoder();
  return new ReadableStream({
    start(controller) {
      for (const line of lines) {
        controller.enqueue(encoder.encode(`${line}\n`));
      }
      controller.close();
    },
  });
}

afterEach(() => {
  vi.unstubAllGlobals();
  vi.restoreAllMocks();
});

describe('streamOllamaChat', () => {
  it('streams NDJSON tokens, sends think:false & num_ctx:2048, and computes tok/s', async () => {
    const fetchMock = vi.fn<typeof fetch>().mockResolvedValue(
      new Response(
        makeNdjsonStream([
          JSON.stringify({ message: { role: 'assistant', content: 'Hello ' }, done: false }),
          JSON.stringify({
            message: { role: 'assistant', content: 'NETMON' },
            done: true,
            eval_count: 28,
            eval_duration: 2_000_000_000,
          }),
        ]),
        { status: 200 }
      )
    );
    vi.stubGlobal('fetch', fetchMock);

    const streamed: string[] = [];
    const result = await streamOllamaChat({
      systemPrompt: 'sys',
      userPrompt: 'usr',
      onToken: (text) => streamed.push(text),
    });

    expect(streamed).toEqual(['Hello ', 'Hello NETMON']);
    expect(result.text).toBe('Hello NETMON');
    expect(result.tokensPerSec).toBeCloseTo(14.0, 5);

    const [url, init] = fetchMock.mock.calls[0];
    expect(url).toBe('http://127.0.0.1:11434/api/chat');
    const body = JSON.parse(String(init?.body)) as {
      model: string;
      think: boolean;
      keep_alive: string;
      options: { num_ctx: number };
    };
    expect(body.model).toBe(DEFAULT_OLLAMA_MODEL);
    expect(body.think).toBe(false);
    expect(body.keep_alive).toBe('2m');
    expect(body.options.num_ctx).toBe(2048);
  });

  it('surfaces helpful model-not-found error on HTTP 404', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn<typeof fetch>().mockResolvedValue(
        new Response(JSON.stringify({ error: "model 'qwen3:1.7b' not found" }), { status: 404 })
      )
    );

    await expect(
      streamOllamaChat({
        systemPrompt: 'sys',
        userPrompt: 'usr',
        onToken: () => {},
      })
    ).rejects.toThrow('ollama pull qwen3:1.7b');
  });

  it('surfaces CORS/service hint when fetch fails with a network error', async () => {
    vi.stubGlobal(
      'fetch',
      vi.fn<typeof fetch>().mockRejectedValue(new TypeError('Failed to fetch'))
    );

    await expect(
      streamOllamaChat({
        systemPrompt: 'sys',
        userPrompt: 'usr',
        onToken: () => {},
      })
    ).rejects.toThrow('OLLAMA_ORIGINS');
  });

  it('throws OllamaAbortError when aborted via AbortController', async () => {
    const controller = new AbortController();
    const abortErr = new DOMException('Aborted', 'AbortError');
    vi.stubGlobal('fetch', vi.fn<typeof fetch>().mockRejectedValue(abortErr));
    controller.abort();

    await expect(
      streamOllamaChat({
        systemPrompt: 'sys',
        userPrompt: 'usr',
        signal: controller.signal,
        onToken: () => {},
      })
    ).rejects.toBeInstanceOf(OllamaAbortError);
  });
});
EOF

echo "Created $WEB_DIR/src/utils/telemetryTriage.test.ts and $WEB_DIR/src/utils/ollamaClient.test.ts"
echo ""
echo "=== Running Vitest, oxlint, and TypeScript build in $WEB_DIR ==="
(
  cd "$WEB_DIR"
  npm test -- --run
  npm run lint
  npm run build
)
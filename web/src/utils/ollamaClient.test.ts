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

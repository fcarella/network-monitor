#!/usr/bin/env bash
set -euo pipefail

# Run from repo root or web/
if [[ -d "web/src/utils" ]]; then
  TARGET="web/src/utils/ollamaClient.ts"
elif [[ -d "src/utils" ]]; then
  TARGET="src/utils/ollamaClient.ts"
else
  echo "Error: Could not find src/utils. Run from repo root or web/." >&2
  exit 1
fi

cat <<'EOF' > "$TARGET"
/**
 * @file ollamaClient.ts
 * @brief Lightweight streaming client for a local Ollama daemon (`/api/chat`),
 *        tuned for CPU-only laptops (small context window, thinking disabled, short keep-alive).
 */

export const DEFAULT_OLLAMA_URL = 'http://127.0.0.1:11434';
export const DEFAULT_OLLAMA_MODEL = 'qwen3:1.7b';

export interface OllamaChatRequest {
  baseUrl?: string;
  model?: string;
  systemPrompt: string;
  userPrompt: string;
  numPredict?: number;
  signal?: AbortSignal;
  onToken: (accumulatedText: string) => void;
}

export interface OllamaChatResult {
  text: string;
  tokensPerSec?: number;
}

interface OllamaStreamChunk {
  message?: {
    role?: string;
    content?: string;
  };
  done?: boolean;
  error?: string;
  eval_count?: number;
  eval_duration?: number;
}

/** Error tagged with `isAbort: true` so callers can ignore user-cancelled requests cleanly. */
export class OllamaAbortError extends Error {
  readonly isAbort = true;

  constructor() {
    super('Ollama request aborted');
    this.name = 'OllamaAbortError';
  }
}

/**
 * Streams a chat completion from the local Ollama server using `/api/chat`.
 * Disables chain-of-thought token bloat (`think: false`), caps `num_ctx` at 2048,
 * and sets `keep_alive: "2m"` so RAM is released automatically when idle.
 */
export async function streamOllamaChat({
  baseUrl = DEFAULT_OLLAMA_URL,
  model = DEFAULT_OLLAMA_MODEL,
  systemPrompt,
  userPrompt,
  numPredict = 240,
  signal,
  onToken,
}: OllamaChatRequest): Promise<OllamaChatResult> {
  const cleanUrl = baseUrl.replace(/\/+$/, '');
  const cleanModel = model.trim() || DEFAULT_OLLAMA_MODEL;

  let response: Response;
  try {
    response = await fetch(`${cleanUrl}/api/chat`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      signal,
      body: JSON.stringify({
        model: cleanModel,
        stream: true,
        think: false,
        keep_alive: '2m',
        options: {
          num_ctx: 2048,
          num_predict: numPredict,
          temperature: 0.2,
        },
        messages: [
          { role: 'system', content: systemPrompt },
          { role: 'user', content: userPrompt },
        ],
      }),
    });
  } catch (err) {
    if (signal?.aborted || (err instanceof Error && err.name === 'AbortError')) {
      throw new OllamaAbortError();
    }
    throw new Error(
      `Cannot reach Ollama at ${cleanUrl}. Check "systemctl is-active ollama" and enable CORS (OLLAMA_ORIGINS="http://localhost:5173"), or use COPY PROMPT.`
    );
  }

  if (!response.ok) {
    let detail = '';
    try {
      const errBody = (await response.json()) as { error?: string };
      detail = errBody.error ? ` (${errBody.error})` : '';
    } catch {
      // Ignore non-JSON error body
    }
    if (response.status === 404 || detail.toLowerCase().includes('not found')) {
      throw new Error(`Model "${cleanModel}" not found in Ollama. Run: ollama pull ${cleanModel}`);
    }
    throw new Error(`Ollama returned HTTP ${response.status}${detail}`);
  }

  if (!response.body) {
    throw new Error('Ollama returned an empty response stream.');
  }

  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  let accumulated = '';
  let tokensPerSec: number | undefined;

  const processLine = (line: string) => {
    const trimmed = line.trim();
    if (!trimmed) return;
    const chunk = JSON.parse(trimmed) as OllamaStreamChunk;
    if (chunk.error) {
      throw new Error(chunk.error);
    }
    if (chunk.message?.content) {
      accumulated += chunk.message.content;
      onToken(accumulated);
    }
    if (chunk.done && chunk.eval_count && chunk.eval_duration && chunk.eval_duration > 0) {
      tokensPerSec = chunk.eval_count / (chunk.eval_duration / 1e9);
    }
  };

  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;

      buffer += decoder.decode(value, { stream: true });
      const lines = buffer.split('\n');
      buffer = lines.pop() ?? '';

      for (const line of lines) {
        processLine(line);
      }
    }

    buffer += decoder.decode();
    if (buffer.trim()) {
      processLine(buffer);
    }
  } catch (err) {
    if (signal?.aborted || (err instanceof Error && err.name === 'AbortError')) {
      throw new OllamaAbortError();
    }
    throw err;
  } finally {
    reader.releaseLock();
  }

  return { text: accumulated.trim(), tokensPerSec };
}
EOF

echo "Created $TARGET"
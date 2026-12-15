/**
 * Pure Web-Standard request handler for the `llm-proxy` Supabase Edge Function
 * (Increment I5 — Cloud proxy).
 *
 * Security & architecture guarantees (section 2.3, section 6 I5, section 8):
 * - Upstream LLM provider API keys (`CLOUD_LLM_API_KEY`) live exclusively in
 *   server environment secrets and are never accepted from or leaked to clients.
 * - Rejects any request enabling thinking (`enable_thinking === true`) or
 *   carrying `contains_sensitive_data === true`.
 * - Enforces sliding-window per-client rate limiting and token budget caps.
 * - Reports authoritative `server_duration_ms` so the mobile app separates
 *   cloud compute latency from network round-trip overhead.
 */

export interface ProxyEnv {
  CLOUD_LLM_BASE_URL?: string;
  CLOUD_LLM_API_KEY?: string;
  CLOUD_LLM_MODEL?: string;
  LLM_PROXY_RATE_LIMIT_PER_MIN?: string;
  LLM_PROXY_MAX_TOKENS_CAP?: string;
  LLM_PROXY_UPSTREAM_TIMEOUT_MS?: string;
}

export interface RateLimitResult {
  allowed: boolean;
  remaining: number;
  retryAfterSeconds: number;
}

export interface HandlerDeps {
  env: ProxyEnv;
  fetchFn?: typeof fetch;
  nowMs?: () => number;
  rateLimiter?: SlidingWindowRateLimiter;
}

interface ProxyRequestPayload {
  system_prompt?: unknown;
  user_message?: unknown;
  max_tokens?: unknown;
  context_size?: unknown;
  temperature?: unknown;
  top_p?: unknown;
  stream?: unknown;
  enable_thinking?: unknown;
  contains_sensitive_data?: unknown;
  probe?: unknown;
}

const MAX_BODY_BYTES = 16_384;
const DEFAULT_MODEL = "Qwen3.5-0.8B";
const DEFAULT_RATE_LIMIT_PER_MIN = 30;
const DEFAULT_MAX_TOKENS_CAP = 512;
const DEFAULT_UPSTREAM_TIMEOUT_MS = 20_000;
const RATE_WINDOW_MS = 60_000;

const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

/** In-memory per-client sliding-window rate limiter. */
export class SlidingWindowRateLimiter {
  limitPerWindow: number;
  windowMs: number;
  buckets: Map<string, number[]>;

  constructor(limitPerWindow = DEFAULT_RATE_LIMIT_PER_MIN, windowMs = RATE_WINDOW_MS) {
    this.limitPerWindow = Math.max(1, Math.floor(limitPerWindow));
    this.windowMs = Math.max(1_000, Math.floor(windowMs));
    this.buckets = new Map<string, number[]>();
  }

  check(clientKey: string, nowMs: number): RateLimitResult {
    const cutoff = nowMs - this.windowMs;
    const existing = this.buckets.get(clientKey) ?? [];
    const active = existing.filter((ts) => ts > cutoff);

    if (active.length >= this.limitPerWindow) {
      this.buckets.set(clientKey, active);
      const oldest = active[0] ?? nowMs;
      const retryMs = Math.max(1_000, oldest + this.windowMs - nowMs);
      return {
        allowed: false,
        remaining: 0,
        retryAfterSeconds: Math.ceil(retryMs / 1_000),
      };
    }

    active.push(nowMs);
    this.buckets.set(clientKey, active);
    return {
      allowed: true,
      remaining: Math.max(0, this.limitPerWindow - active.length),
      retryAfterSeconds: 0,
    };
  }
}

function jsonResponse(
  status: number,
  body: Record<string, unknown>,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...CORS_HEADERS,
      "Content-Type": "application/json; charset=utf-8",
      ...extraHeaders,
    },
  });
}

function parsePositiveInt(raw: string | undefined, fallback: number): number {
  if (!raw) return fallback;
  const parsed = Number.parseInt(raw, 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

function extractClientKey(req: Request): string {
  const forwarded = req.headers.get("x-forwarded-for");
  if (forwarded && forwarded.trim().length > 0) {
    return forwarded.split(",")[0].trim();
  }
  const cfIp = req.headers.get("cf-connecting-ip");
  if (cfIp && cfIp.trim().length > 0) return cfIp.trim();
  const realIp = req.headers.get("x-real-ip");
  if (realIp && realIp.trim().length > 0) return realIp.trim();
  return "anonymous";
}

function hasClientAuthHeader(req: Request): boolean {
  const apiKey = req.headers.get("apikey");
  if (apiKey && apiKey.trim().length > 0) return true;
  const auth = req.headers.get("authorization");
  if (auth && auth.toLowerCase().startsWith("bearer ") && auth.slice(7).trim().length > 0) {
    return true;
  }
  return false;
}

function buildUpstreamUrl(baseUrl: string): string {
  const trimmed = baseUrl.trim().replace(/\/+$/, "");
  if (trimmed.endsWith("/chat/completions")) {
    return trimmed;
  }
  return `${trimmed}/chat/completions`;
}

function clampMaxTokens(raw: unknown, cap: number): number {
  if (typeof raw !== "number" || !Number.isFinite(raw)) {
    return Math.min(256, cap);
  }
  return Math.max(1, Math.min(cap, Math.floor(raw)));
}

function extractTimingsMs(obj: Record<string, unknown>): number | null {
  const timings = obj.timings;
  if (!timings || typeof timings !== "object") return null;
  const record = timings as Record<string, unknown>;
  const promptMs = typeof record.prompt_ms === "number" ? record.prompt_ms : 0;
  const predictedMs =
    typeof record.predicted_ms === "number" ? record.predicted_ms : 0;
  if (promptMs <= 0 && predictedMs <= 0) return null;
  return Math.max(0, Math.round(promptMs + predictedMs));
}

function extractDeltaFromChunk(obj: Record<string, unknown>): string {
  const choices = obj.choices;
  if (!Array.isArray(choices) || choices.length === 0) return "";
  const first = choices[0];
  if (!first || typeof first !== "object") return "";
  const firstRec = first as Record<string, unknown>;
  const delta = firstRec.delta;
  if (delta && typeof delta === "object") {
    const content = (delta as Record<string, unknown>).content;
    if (typeof content === "string") return content;
  }
  const message = firstRec.message;
  if (message && typeof message === "object") {
    const content = (message as Record<string, unknown>).content;
    if (typeof content === "string") return content;
  }
  return "";
}

/** Handles one HTTP request to `llm-proxy`. */
export async function handleLlmProxyRequest(
  req: Request,
  deps: HandlerDeps,
): Promise<Response> {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: CORS_HEADERS });
  }
  if (req.method !== "POST") {
    return jsonResponse(405, { error: "method_not_allowed" });
  }

  if (!hasClientAuthHeader(req)) {
    return jsonResponse(401, { error: "missing_client_credentials" });
  }

  const nowMs = deps.nowMs ?? (() => Date.now());
  const rateLimitPerMin = parsePositiveInt(
    deps.env.LLM_PROXY_RATE_LIMIT_PER_MIN,
    DEFAULT_RATE_LIMIT_PER_MIN,
  );
  const limiter = deps.rateLimiter ?? new SlidingWindowRateLimiter(rateLimitPerMin);
  const clientKey = extractClientKey(req);
  const rateResult = limiter.check(clientKey, nowMs());
  if (!rateResult.allowed) {
    return jsonResponse(
      429,
      {
        error: "rate_limit_exceeded",
        retry_after_seconds: rateResult.retryAfterSeconds,
      },
      { "Retry-After": String(rateResult.retryAfterSeconds) },
    );
  }

  let rawBodyText = "";
  try {
    rawBodyText = await req.text();
  } catch {
    return jsonResponse(400, { error: "invalid_request_body" });
  }

  const byteLength = new TextEncoder().encode(rawBodyText).length;
  if (byteLength > MAX_BODY_BYTES) {
    return jsonResponse(413, {
      error: "payload_too_large",
      max_bytes: MAX_BODY_BYTES,
    });
  }

  let payload: ProxyRequestPayload;
  try {
    const decoded = JSON.parse(rawBodyText);
    if (!decoded || typeof decoded !== "object" || Array.isArray(decoded)) {
      return jsonResponse(400, { error: "invalid_json_object" });
    }
    payload = decoded as ProxyRequestPayload;
  } catch {
    return jsonResponse(400, { error: "malformed_json" });
  }

  // Configuration probe: tells the app whether a cloud LLM is configured,
  // without calling the upstream model (no cost, no prompt, no secret).
  if (payload.probe === true) {
    const configured = (deps.env.CLOUD_LLM_BASE_URL?.trim() ?? "").length > 0;
    return jsonResponse(200, { configured });
  }

  if (payload.enable_thinking === true) {
    return jsonResponse(400, {
      error: "thinking_mode_forbidden",
      message: "Architecture rule forbids enable_thinking=true.",
    });
  }

  if (payload.contains_sensitive_data === true) {
    return jsonResponse(400, {
      error: "privacy_policy_violation",
      message: "Sensitive prompts must remain strictly on-device.",
    });
  }

  const userMessage =
    typeof payload.user_message === "string" ? payload.user_message.trim() : "";
  if (!userMessage) {
    return jsonResponse(400, { error: "empty_user_message" });
  }

  const systemPrompt =
    typeof payload.system_prompt === "string" && payload.system_prompt.trim().length > 0
      ? payload.system_prompt.trim()
      : "Tu es un assistant. Réponds en français, de manière claire et concise.";

  const baseUrl = deps.env.CLOUD_LLM_BASE_URL?.trim() ?? "";
  if (!baseUrl) {
    return jsonResponse(503, { error: "cloud_llm_unconfigured" });
  }

  const model = deps.env.CLOUD_LLM_MODEL?.trim() || DEFAULT_MODEL;
  const maxTokensCap = parsePositiveInt(
    deps.env.LLM_PROXY_MAX_TOKENS_CAP,
    DEFAULT_MAX_TOKENS_CAP,
  );
  const timeoutMs = parsePositiveInt(
    deps.env.LLM_PROXY_UPSTREAM_TIMEOUT_MS,
    DEFAULT_UPSTREAM_TIMEOUT_MS,
  );

  const wantStream = payload.stream !== false;
  const maxTokens = clampMaxTokens(payload.max_tokens, maxTokensCap);
  const temperature =
    typeof payload.temperature === "number" && Number.isFinite(payload.temperature)
      ? Math.max(0, Math.min(2, payload.temperature))
      : 0.2;
  const topP =
    typeof payload.top_p === "number" && Number.isFinite(payload.top_p)
      ? Math.max(0.01, Math.min(1, payload.top_p))
      : 0.9;

  const upstreamHeaders: Record<string, string> = {
    "Content-Type": "application/json",
    Accept: wantStream ? "text/event-stream, application/json" : "application/json",
  };
  const apiKey = deps.env.CLOUD_LLM_API_KEY?.trim();
  if (apiKey) {
    upstreamHeaders.Authorization = `Bearer ${apiKey}`;
  }

  const upstreamBody = JSON.stringify({
    model,
    messages: [
      { role: "system", content: systemPrompt },
      { role: "user", content: userMessage },
    ],
    max_tokens: maxTokens,
    temperature,
    top_p: topP,
    stream: wantStream,
    chat_template_kwargs: { enable_thinking: false },
  });

  const controller = new AbortController();
  const timerId = setTimeout(() => controller.abort(), timeoutMs);
  const fetchFn = deps.fetchFn ?? fetch;
  const serverStartMs = nowMs();

  let upstreamRes: Response;
  try {
    upstreamRes = await fetchFn(buildUpstreamUrl(baseUrl), {
      method: "POST",
      headers: upstreamHeaders,
      body: upstreamBody,
      signal: controller.signal,
    });
  } catch (err) {
    clearTimeout(timerId);
    const isTimeout =
      err instanceof Error && err.name === "AbortError";
    return jsonResponse(isTimeout ? 504 : 502, {
      error: isTimeout ? "upstream_timeout" : "upstream_unreachable",
    });
  }

  if (!upstreamRes.ok) {
    clearTimeout(timerId);
    const mappedStatus = upstreamRes.status === 429 ? 429 : 502;
    return jsonResponse(mappedStatus, {
      error: mappedStatus === 429 ? "upstream_rate_limited" : "upstream_error",
      upstream_status: upstreamRes.status,
    });
  }

  const contentType = upstreamRes.headers.get("content-type")?.toLowerCase() ?? "";

  if (!wantStream || !contentType.includes("text/event-stream") || !upstreamRes.body) {
    try {
      const jsonObj = (await upstreamRes.json()) as Record<string, unknown>;
      const fallbackDuration = Math.max(0, Math.round(nowMs() - serverStartMs));
      const serverDurationMs = extractTimingsMs(jsonObj) ?? fallbackDuration;
      const text = extractDeltaFromChunk(jsonObj);

      if (wantStream) {
        const sseChunks = [
          ...(text.length > 0
            ? [`data: ${JSON.stringify({ delta: text, done: false })}\n\n`]
            : []),
          `data: ${JSON.stringify({
            delta: "",
            done: true,
            server_duration_ms: serverDurationMs,
            model,
          })}\n\n`,
        ].join("");
        return new Response(sseChunks, {
          status: 200,
          headers: {
            ...CORS_HEADERS,
            "Content-Type": "text/event-stream; charset=utf-8",
            "Cache-Control": "no-cache",
            "X-Edge-Server-Duration-Ms": String(serverDurationMs),
            "X-RateLimit-Remaining": String(rateResult.remaining),
          },
        });
      }

      return jsonResponse(
        200,
        {
          text,
          server_duration_ms: serverDurationMs,
          model,
        },
        {
          "X-Edge-Server-Duration-Ms": String(serverDurationMs),
          "X-RateLimit-Remaining": String(rateResult.remaining),
        },
      );
    } catch {
      return jsonResponse(502, { error: "invalid_upstream_json" });
    } finally {
      clearTimeout(timerId);
    }
  }

  // Transform OpenAI/llama-server SSE chunks into Edge Assistant SSE events.
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();
  const reader = upstreamRes.body.getReader();

  const stream = new ReadableStream<Uint8Array>({
    async start(streamController) {
      let buffer = "";
      let upstreamTimingsMs: number | null = null;
      let doneEmitted = false;

      const emitLine = (event: Record<string, unknown>) => {
        streamController.enqueue(
          encoder.encode(`data: ${JSON.stringify(event)}\n\n`),
        );
      };

      const processLine = (rawLine: string) => {
        const line = rawLine.trim();
        if (!line || !line.startsWith("data:")) return;
        const dataStr = line.slice(5).trim();
        if (!dataStr) return;

        if (dataStr === "[DONE]") {
          if (!doneEmitted) {
            doneEmitted = true;
            const duration =
              upstreamTimingsMs ?? Math.max(0, Math.round(nowMs() - serverStartMs));
            emitLine({
              delta: "",
              done: true,
              server_duration_ms: duration,
              model,
            });
          }
          return;
        }

        try {
          const parsed = JSON.parse(dataStr) as Record<string, unknown>;
          const timings = extractTimingsMs(parsed);
          if (timings !== null) {
            upstreamTimingsMs = timings;
          }
          const delta = extractDeltaFromChunk(parsed);
          if (delta.length > 0) {
            emitLine({ delta, done: false });
          }
        } catch {
          // Ignore malformed keep-alive fragments.
        }
      };

      try {
        while (true) {
          const { value, done } = await reader.read();
          if (done) break;
          buffer += decoder.decode(value, { stream: true });
          const lines = buffer.split(/\r?\n/);
          buffer = lines.pop() ?? "";
          for (const line of lines) {
            processLine(line);
          }
        }
        buffer += decoder.decode();
        if (buffer.trim().length > 0) {
          processLine(buffer);
        }
        if (!doneEmitted) {
          const duration =
            upstreamTimingsMs ?? Math.max(0, Math.round(nowMs() - serverStartMs));
          emitLine({
            delta: "",
            done: true,
            server_duration_ms: duration,
            model,
          });
        }
        streamController.close();
      } catch {
        streamController.enqueue(
          encoder.encode(
            `event: error\ndata: ${JSON.stringify({ error: "upstream_stream_interrupted" })}\n\n`,
          ),
        );
        streamController.close();
      } finally {
        clearTimeout(timerId);
        reader.releaseLock();
      }
    },
    cancel() {
      clearTimeout(timerId);
      controller.abort();
      void reader.cancel();
    },
  });

  return new Response(stream, {
    status: 200,
    headers: {
      ...CORS_HEADERS,
      "Content-Type": "text/event-stream; charset=utf-8",
      "Cache-Control": "no-cache",
      "X-RateLimit-Remaining": String(rateResult.remaining),
    },
  });
}

import assert from "node:assert/strict";
import test from "node:test";

import {
  handleLlmProxyRequest,
  type ProxyEnv,
  SlidingWindowRateLimiter,
} from "./handler.ts";

const SECRET_ENV: ProxyEnv = {
  CLOUD_LLM_BASE_URL: "https://internal-qwen.example.invalid/v1",
  CLOUD_LLM_API_KEY: "super-secret-provider-key-never-leak",
  CLOUD_LLM_MODEL: "Qwen3.5-0.8B",
  LLM_PROXY_MAX_TOKENS_CAP: "256",
};

function makeReq(
  body: unknown,
  headers: Record<string, string> = {
    apikey: "sb_anon_public_key",
    "content-type": "application/json",
    "x-forwarded-for": "198.51.100.10",
  },
  method = "POST",
): Request {
  return new Request("https://project.supabase.co/functions/v1/llm-proxy", {
    method,
    headers,
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

test("CORS OPTIONS returns 204 and GET returns 405", async () => {
  const optRes = await handleLlmProxyRequest(
    new Request("https://project.supabase.co/functions/v1/llm-proxy", {
      method: "OPTIONS",
    }),
    { env: SECRET_ENV },
  );
  assert.equal(optRes.status, 204);

  const getRes = await handleLlmProxyRequest(
    new Request("https://project.supabase.co/functions/v1/llm-proxy", {
      method: "GET",
    }),
    { env: SECRET_ENV },
  );
  assert.equal(getRes.status, 405);
});

test("rejects missing client auth headers with 401", async () => {
  const res = await handleLlmProxyRequest(
    makeReq({ user_message: "Bonjour" }, { "content-type": "application/json" }),
    { env: SECRET_ENV },
  );
  assert.equal(res.status, 401);
});

test("rejects enable_thinking=true and sensitive payloads with 400", async () => {
  const thinkingRes = await handleLlmProxyRequest(
    makeReq({ user_message: "Test", enable_thinking: true }),
    { env: SECRET_ENV },
  );
  assert.equal(thinkingRes.status, 400);
  const thinkingJson = (await thinkingRes.json()) as { error: string };
  assert.equal(thinkingJson.error, "thinking_mode_forbidden");

  const piiRes = await handleLlmProxyRequest(
    makeReq({ user_message: "Mon mail test@example.com", contains_sensitive_data: true }),
    { env: SECRET_ENV },
  );
  assert.equal(piiRes.status, 400);
  const piiJson = (await piiRes.json()) as { error: string };
  assert.equal(piiJson.error, "privacy_policy_violation");
});

test("rejects oversized body (413) and missing server URL config (503)", async () => {
  const huge = { user_message: "x".repeat(17_000) };
  const hugeRes = await handleLlmProxyRequest(makeReq(huge), { env: SECRET_ENV });
  assert.equal(hugeRes.status, 413);

  const uncfgRes = await handleLlmProxyRequest(
    makeReq({ user_message: "Quel temps fait-il ?" }),
    { env: {} },
  );
  assert.equal(uncfgRes.status, 503);
});

test("enforces sliding-window rate limit with 429 and Retry-After", async () => {
  const limiter = new SlidingWindowRateLimiter(2, 60_000);
  let clock = 1_000_000;
  const okFetch: typeof fetch = async () =>
    new Response(
      JSON.stringify({
        choices: [{ message: { content: "OK" } }],
      }),
      { status: 200, headers: { "content-type": "application/json" } },
    );

  const deps = {
    env: SECRET_ENV,
    rateLimiter: limiter,
    nowMs: () => clock,
    fetchFn: okFetch,
  };

  const r1 = await handleLlmProxyRequest(
    makeReq({ user_message: "Un", stream: false }),
    deps,
  );
  assert.equal(r1.status, 200);

  clock += 1_000;
  const r2 = await handleLlmProxyRequest(
    makeReq({ user_message: "Deux", stream: false }),
    deps,
  );
  assert.equal(r2.status, 200);

  clock += 1_000;
  const r3 = await handleLlmProxyRequest(
    makeReq({ user_message: "Trois", stream: false }),
    deps,
  );
  assert.equal(r3.status, 429);
  assert.ok(r3.headers.get("Retry-After"));

  // Once window expires, client is unblocked cleanly.
  clock += 61_000;
  const r4 = await handleLlmProxyRequest(
    makeReq({ user_message: "Quatre", stream: false }),
    deps,
  );
  assert.equal(r4.status, 200);
});

test("streams OpenAI SSE chunks with server key isolated and server_duration_ms emitted", async () => {
  let capturedAuth = "";
  let capturedBody: Record<string, unknown> = {};
  let clock = 10_000;

  const encoder = new TextEncoder();
  const fakeFetch: typeof fetch = async (_input, init) => {
    const hdrs = (init?.headers ?? {}) as Record<string, string>;
    capturedAuth = hdrs.Authorization ?? "";
    capturedBody = JSON.parse(String(init?.body ?? "{}")) as Record<string, unknown>;

    const body = new ReadableStream<Uint8Array>({
      start(ctrl) {
        clock += 20;
        ctrl.enqueue(
          encoder.encode('data: {"choices":[{"delta":{"content":"Bonjour "}}]}\n\n'),
        );
        clock += 25;
        ctrl.enqueue(
          encoder.encode(
            'data: {"choices":[{"delta":{"content":"monde."}}],"timings":{"prompt_ms":15.2,"predicted_ms":27.8}}\n\n',
          ),
        );
        ctrl.enqueue(encoder.encode("data: [DONE]\n\n"));
        ctrl.close();
      },
    });

    return new Response(body, {
      status: 200,
      headers: { "content-type": "text/event-stream" },
    });
  };

  const res = await handleLlmProxyRequest(
    makeReq({
      system_prompt: "Système concis",
      user_message: "Explique TCP vs UDP",
      max_tokens: 9_999,
      stream: true,
      enable_thinking: false,
    }),
    { env: SECRET_ENV, fetchFn: fakeFetch, nowMs: () => clock },
  );

  assert.equal(res.status, 200);
  assert.equal(capturedAuth, `Bearer ${SECRET_ENV.CLOUD_LLM_API_KEY}`);
  assert.equal(capturedBody.max_tokens, 256); // Clamped to LLM_PROXY_MAX_TOKENS_CAP
  assert.deepEqual(capturedBody.chat_template_kwargs, { enable_thinking: false });

  const rawSse = await res.text();
  assert.ok(rawSse.includes('"delta":"Bonjour "'));
  assert.ok(rawSse.includes('"delta":"monde."'));
  assert.ok(rawSse.includes('"done":true,"server_duration_ms":43'));
  assert.ok(!rawSse.includes(SECRET_ENV.CLOUD_LLM_API_KEY!));
});

test("supports non-streaming JSON upstream and never leaks server secret on upstream error", async () => {
  let clock = 50_000;
  const jsonFetch: typeof fetch = async () => {
    clock += 84;
    return new Response(
      JSON.stringify({
        choices: [{ message: { content: "Réponse serveur F16." } }],
      }),
      { status: 200, headers: { "content-type": "application/json" } },
    );
  };

  const okRes = await handleLlmProxyRequest(
    makeReq({ user_message: "Test JSON", stream: false }),
    { env: SECRET_ENV, fetchFn: jsonFetch, nowMs: () => clock },
  );
  assert.equal(okRes.status, 200);
  assert.equal(okRes.headers.get("X-Edge-Server-Duration-Ms"), "84");
  const okJson = (await okRes.json()) as {
    text: string;
    server_duration_ms: number;
    model: string;
  };
  assert.equal(okJson.text, "Réponse serveur F16.");
  assert.equal(okJson.server_duration_ms, 84);
  assert.equal(okJson.model, "Qwen3.5-0.8B");

  const failingFetch: typeof fetch = async () =>
    new Response(
      `Upstream rejected token ${SECRET_ENV.CLOUD_LLM_API_KEY}`,
      { status: 500 },
    );
  const errRes = await handleLlmProxyRequest(
    makeReq({ user_message: "Test erreur", stream: true }),
    { env: SECRET_ENV, fetchFn: failingFetch },
  );
  assert.equal(errRes.status, 502);
  const errText = await errRes.text();
  assert.ok(!errText.includes(SECRET_ENV.CLOUD_LLM_API_KEY!));
});

test("probe reports configuration without calling the upstream LLM", async () => {
  let upstreamCalls = 0;
  const fetchImpl = (async () => {
    upstreamCalls++;
    return new Response("{}", { status: 200 });
  }) as typeof fetch;

  const configuredRes = await handleLlmProxyRequest(makeReq({ probe: true }), {
    env: SECRET_ENV,
    fetchFn: fetchImpl,
  });
  assert.equal(configuredRes.status, 200);
  assert.deepEqual(await configuredRes.json(), { configured: true });

  const unconfiguredRes = await handleLlmProxyRequest(
    makeReq({ probe: true }),
    { env: {}, fetchFn: fetchImpl },
  );
  assert.equal(unconfiguredRes.status, 200);
  const body = await unconfiguredRes.json();
  assert.deepEqual(body, { configured: false });
  assert.equal(JSON.stringify(body).includes("super-secret"), false);
  assert.equal(upstreamCalls, 0);
});

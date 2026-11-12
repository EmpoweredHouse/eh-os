"""Added latency: the same small chat request straight to the fake vs through LiteLLM (fake answers at once)."""
import os, statistics, time, httpx
MK = {"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"]}
c = httpx.Client(timeout=30)
key = c.post("http://litellm:4000/key/generate", headers=MK, json={"max_budget": 100, "models": ["gpt-4.1-mini", "claude-sonnet-4-5"]}).json()["key"]
body = {"model": "gpt-4.1-mini", "max_tokens": 5, "messages": [{"role": "user", "content": "hi"}]}
abody = {"model": "claude-sonnet-4-5", "max_tokens": 5, "messages": [{"role": "user", "content": "hi"}]}
def run(label, url, headers, b, n=300):
    for _ in range(20): c.post(url, headers=headers, json=b)
    t = []
    for _ in range(n):
        s = time.perf_counter(); r = c.post(url, headers=headers, json=b); t.append((time.perf_counter() - s) * 1000); assert r.status_code == 200, r.text[:200]
    t.sort(); print(f"{label:40} n={n} p50={t[n//2]:.1f}ms p95={t[int(n*.95)]:.1f}ms p99={t[int(n*.99)]:.1f}ms")
    return t[n//2]
d = run("direct to fake /v1/chat/completions", "http://fake:8080/v1/chat/completions", {}, body)
g = run("via LiteLLM /v1/chat/completions", "http://litellm:4000/v1/chat/completions", {"Authorization": "Bearer " + key}, body)
a = run("via LiteLLM /v1/messages (anthropic)", "http://litellm:4000/v1/messages", {"x-api-key": key, "anthropic-version": "2023-06-01"}, abody)
p = run("via LiteLLM /anthropic pass-through", "http://litellm:4000/anthropic/v1/messages", {"x-api-key": key, "anthropic-version": "2023-06-01"}, abody)
print(f"added p50: chat {g-d:.1f}ms, messages {a-d:.1f}ms, pass-through {p-d:.1f}ms")

"""Q4: real provider hosts through Squid with dummy keys; realtime WebSocket; a host off the allow-list."""
import asyncio
import os

import httpx
import websockets

GW = "http://litellm:4000"
MK = {"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"]}
MSG = {"max_tokens": 5, "messages": [{"role": "user", "content": "hi"}]}


def probe(c, label, url, headers, body):
    """One probe; a transport error is printed, and the other probes still run."""
    try:
        r = c.post(url, headers=headers, json=body)
        print(f"{label:20} -> {r.status_code} {r.text[:230]}")
    except httpx.RequestError as e:
        print(f"{label:20} -> {type(e).__name__}: {str(e)[:230]}")


async def ws(key):
    try:
        async with websockets.connect("ws://litellm:4000/v1/realtime?model=gpt-realtime",
                                      additional_headers={"Authorization": "Bearer " + key}) as s:
            await s.send('{"type":"session.update","session":{}}')
            print(f"{'realtime ws':20} -> connected; first message:", (await asyncio.wait_for(s.recv(), 20))[:230])
    except Exception as e:  # noqa: BLE001
        print(f"{'realtime ws':20} ->", type(e).__name__, str(e)[:230])


def main():
    c = httpx.Client(timeout=60)
    key = c.post(f"{GW}/key/generate", headers=MK, json={"max_budget": 1}).json()["key"]
    for model in ["claude-sonnet-4-5", "gpt-4.1-mini", "llama-3.3-70b", "gemini-blocked"]:
        probe(c, model, f"{GW}/v1/chat/completions", {"Authorization": "Bearer " + key}, {"model": model, **MSG})
    probe(c, "/anthropic pass-thru", f"{GW}/anthropic/v1/messages",
          {"x-api-key": key, "anthropic-version": "2023-06-01"}, {"model": "claude-sonnet-4-5", **MSG})
    asyncio.run(ws(key))


main()

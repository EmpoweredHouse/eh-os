"""Q4: real provider hosts through Squid with dummy keys; realtime WebSocket; a host off the allow-list."""
import asyncio, os, httpx, websockets
GW = "http://litellm:4000"; MK = {"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"]}
def main():
    c = httpx.Client(timeout=60)
    key = c.post(f"{GW}/key/generate", headers=MK, json={"max_budget": 1}).json()["key"]
    H = {"Authorization": "Bearer " + key}
    for model in ["claude-sonnet-4-5", "gpt-4.1-mini", "llama-3.3-70b", "gemini-blocked"]:
        r = c.post(f"{GW}/v1/chat/completions", headers=H, json={"model": model, "max_tokens": 5, "messages": [{"role": "user", "content": "hi"}]})
        print(f"{model:18} -> {r.status_code} {r.text[:230]}")
    r = c.post(f"{GW}/anthropic/v1/messages", headers={"x-api-key": key, "anthropic-version": "2023-06-01"},
               json={"model": "claude-sonnet-4-5", "max_tokens": 5, "messages": [{"role": "user", "content": "hi"}]})
    print(f"{'/anthropic pass-thru':18} -> {r.status_code} {r.text[:230]}")
    async def ws():
        try:
            async with websockets.connect("ws://litellm:4000/v1/realtime?model=gpt-realtime",
                                          additional_headers={"Authorization": "Bearer " + key}) as s:
                await s.send('{"type":"session.update","session":{}}')
                print("realtime ws        -> connected; first message:", (await asyncio.wait_for(s.recv(), 20))[:230])
        except Exception as e:
            print("realtime ws        ->", type(e).__name__, str(e)[:230])
    asyncio.run(ws())
main()

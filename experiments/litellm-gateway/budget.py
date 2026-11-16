"""Q1: budget, allowed models, concurrency and streaming overshoot. Runs in the client container."""

import asyncio
import json
import os
import sys

import httpx

GW = "http://litellm:4000"
MK = {"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"]}
# The fake provider's token counts; compose gives the client the same values as the fake.
IN_TOK = int(os.environ.get("IN_TOK", "1000"))
OUT_TOK = int(os.environ.get("OUT_TOK", "1000"))
COST = IN_TOK * 3e-6 + OUT_TOK * 15e-6  # claude-sonnet-4-5 prices


def short(r):
    return f"{r.status_code} {r.text[:300]}"


def new_key(c, budget, alias):
    r = c.post(f"{GW}/key/generate", headers=MK, json={
        "key_alias": alias + "-" + os.urandom(3).hex(), "max_budget": budget, "models": ["claude-sonnet-4-5", "gpt-4.1-mini"],
        "metadata": {"application": "ledger", "environment": alias.split("-")[-1]},
    })
    r.raise_for_status()
    j = r.json()
    print("key/generate ->", r.status_code, json.dumps({k: j.get(k) for k in
          ("key_alias", "max_budget", "models", "metadata", "spend", "token")})[:400].replace(j["token"], j["token"][:10] + "…"))
    return j["key"]


MAXTOK = {"v": 1000}


def chat(key, model="claude-sonnet-4-5", stream=False):
    return {"headers": {"Authorization": "Bearer " + key},
            "json": {"model": model, "stream": stream, "messages": [{"role": "user", "content": "hi"}],
                     **({"max_tokens": MAXTOK["v"]} if MAXTOK["v"] else {})}}


def sequential():
    print("\n== sequential, max_budget 0.05, each call costs", COST)
    with httpx.Client(timeout=30) as c:
        key = new_key(c, 0.05, "q1-seq-production")
        for i in range(1, 7):
            r = c.post(f"{GW}/v1/chat/completions", **chat(key))
            info = c.get(f"{GW}/key/info", headers=MK, params={"key": key}).json()["info"]
            print(f"call {i}: {short(r) if r.status_code != 200 else 200}  spend now {info['spend']:.4f}")
            if r.status_code != 200:
                break
        print("\n== model outside the list (claude-haiku-4-5), new key")
        key2 = new_key(c, 1.0, "q1-models-production")
        r = c.post(f"{GW}/v1/chat/completions", **chat(key2, "claude-haiku-4-5"))
        print("haiku ->", short(r))
        r = c.post(f"{GW}/v1/messages", headers={"x-api-key": key2, "anthropic-version": "2023-06-01"},
                   json={"model": "claude-haiku-4-5", "max_tokens": 10, "messages": [{"role": "user", "content": "hi"}]})
        print("haiku via /v1/messages ->", short(r))


async def burst(n, stream, budget=0.05):
    print(f"\n== {n} concurrent {'streaming' if stream else 'plain'} requests, max_budget {budget}")
    async with httpx.AsyncClient(timeout=60, limits=httpx.Limits(max_connections=200)) as c:
        r = await c.post(f"{GW}/key/generate", headers=MK, json={"max_budget": budget, "models": ["claude-sonnet-4-5"],
                         "metadata": {"application": "ledger", "environment": "burst"}})
        key = r.json()["key"]

        async def one():
            if not stream:
                r = await c.post(f"{GW}/v1/chat/completions", **chat(key))
                if r.status_code != 200 and not seen:
                    seen.append(r.text[:400])
                return r.status_code
            async with c.stream("POST", f"{GW}/v1/chat/completions", **chat(key, stream=True)) as r:
                body = (await r.aread()).decode()
                if r.status_code == 200 and "error" in body and "[DONE]" not in body:
                    return "200-but-error-in-stream"
                return r.status_code

        seen = []
        codes = await asyncio.gather(*[one() for _ in range(n)])
        if seen:
            print("first refusal body:", seen[0])
        ok = sum(1 for x in codes if x == 200)
        print("status counts:", {str(k): codes.count(k) for k in set(codes)})
        await asyncio.sleep(1)
        info = (await c.get(f"{GW}/key/info", headers=MK, params={"key": key})).json()["info"]
        print(f"succeeded {ok}; expected spend {ok * COST:.4f}; /key/info spend {info['spend']:.4f}; "
              f"overshoot {(info['spend'] - budget):.4f} = {(info['spend'] - budget) / budget * 100:.0f}% of budget")
        # Another wave after the first settled: is it refused?
        codes2 = await asyncio.gather(*[one() for _ in range(5)])
        print("next wave of 5 after settling:", codes2)


if __name__ == "__main__":
    what = sys.argv[1:] or ["seq", "burst"]
    if "seq" in what:
        sequential()
    if "burst" in what:
        print(f"max_tokens = {MAXTOK['v']} (the fake answers with {OUT_TOK} output tokens)")
        asyncio.run(burst(30, False))
        asyncio.run(burst(30, True))
        asyncio.run(burst(100, False, 0.05))
    if "nomax" in what:
        MAXTOK["v"] = None
        print("no max_tokens in the request")
        asyncio.run(burst(5, False, 0.5))
        asyncio.run(burst(5, False, 2.0))

"""Closed-loop load test: N concurrent clients for D seconds per step, through one virtual key with a budget.

The fake upstream answers after DELAY_MS, which compose gives the client too, so gateway overhead =
latency - DELAY_MS. A stream counts as a success only when it ends normally and has no error frame.
Usage: python loadtest.py plain|stream|messages-stream CONC[,CONC...] SECONDS
"""

import asyncio
import os
import sys
import time

import httpx

GW = "http://litellm:4000"
MK = {"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"]}
DELAY_MS = int(os.environ["DELAY_MS"])


def stream_outcome(kind, status, body):
    """LiteLLM can end a failed stream with an error frame and HTTP 200; count that as a failure."""
    if status != 200:
        return status
    if '"error"' in body or "event: error" in body:
        return "200-error-frame"
    done = "[DONE]" if kind == "stream" else "message_stop"
    return 200 if done in body else "200-incomplete"


async def step(c, key, kind, conc, secs):
    lat, errs, codes = [], 0, {}
    stop = time.monotonic() + secs

    async def worker():
        nonlocal errs
        while time.monotonic() < stop:
            t = time.perf_counter()
            try:
                if kind == "plain":
                    r = await c.post(f"{GW}/v1/chat/completions", headers={"Authorization": "Bearer " + key},
                                     json={"model": "claude-sonnet-4-5", "max_tokens": 1000,
                                           "messages": [{"role": "user", "content": "hi"}]})
                    code = r.status_code
                else:
                    url, hdr, body = (
                        (f"{GW}/v1/chat/completions", {"Authorization": "Bearer " + key},
                         {"model": "claude-sonnet-4-5", "max_tokens": 1000, "stream": True,
                          "messages": [{"role": "user", "content": "hi"}]})
                        if kind == "stream" else
                        (f"{GW}/v1/messages", {"x-api-key": key, "anthropic-version": "2023-06-01"},
                         {"model": "claude-sonnet-4-5", "max_tokens": 1000, "stream": True,
                          "messages": [{"role": "user", "content": "hi"}]}))
                    async with c.stream("POST", url, headers=hdr, json=body) as r:
                        text = (await r.aread()).decode(errors="replace")
                        code = stream_outcome(kind, r.status_code, text)
            except Exception as e:  # noqa: BLE001
                code = type(e).__name__
            codes[code] = codes.get(code, 0) + 1
            if code == 200:
                lat.append(time.perf_counter() - t)
            else:
                errs += 1

    t0 = time.monotonic()
    await asyncio.gather(*[worker() for _ in range(conc)])
    el = time.monotonic() - t0
    lat.sort()
    n = len(lat)
    q = lambda p: lat[min(n - 1, int(n * p))] * 1000 - DELAY_MS if n else float("nan")  # noqa: E731
    print(f"{kind:15} conc={conc:4} ok={n:6} rps={n / el:7.1f} errors={errs:5} "
          f"overhead p50={q(.5):7.1f}ms p95={q(.95):7.1f}ms p99={q(.99):7.1f}ms codes={codes}", flush=True)


async def main():
    kind, concs, secs = sys.argv[1], [int(x) for x in sys.argv[2].split(",")], int(sys.argv[3])
    async with httpx.AsyncClient(timeout=120, limits=httpx.Limits(max_connections=2000, max_keepalive_connections=2000)) as c:
        key = (await c.post(f"{GW}/key/generate", headers=MK, json={
            "max_budget": 100000, "models": ["claude-sonnet-4-5"],
            "metadata": {"application": "load", "environment": "test"}})).json()["key"]
        for conc in concs:
            await step(c, key, kind, conc, secs)
            await asyncio.sleep(3)


asyncio.run(main())

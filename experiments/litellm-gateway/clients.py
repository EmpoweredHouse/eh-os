"""Q2/Q3: unchanged official SDKs, only base URL and key changed; correlation headers. Prints call ids."""

import json
import os
import sys

import anthropic
import httpx
import openai

GW = "http://litellm:4000"
MK = {"Authorization": "Bearer " + os.environ["LITELLM_MASTER_KEY"]}


def corr(name):
    cid = "corr-" + name
    return cid, {"x-litellm-tags": f"corr:{cid}", "x-litellm-spend-logs-metadata": json.dumps({"correlation_id": cid}),
                 "x-request-id": cid}


def show(label, raw, parsed_text):
    h = raw.headers
    print(f"{label:34} -> {raw.status_code} call_id={h.get('x-litellm-call-id')} cost={h.get('x-litellm-response-cost')} "
          f"text={parsed_text!r}")


def run(c, label, fn):
    try:
        fn()
    except Exception as e:  # noqa: BLE001
        print(f"{label:34} -> FAILED {type(e).__name__}: {str(e)[:300]}")


def main():
    with httpx.Client(timeout=30) as c:
        r = c.post(f"{GW}/key/generate", headers=MK, json={
            "key_alias": "q2-ledger-staging-" + os.urandom(3).hex(), "max_budget": 5,
            "models": ["claude-sonnet-4-5", "gpt-4.1-mini", "gpt-image-1"],
            "metadata": {"application": "ledger", "environment": "staging"}})
        key = r.json()["key"]
        open("/tmp/q2key", "w").write(key)
        print("key token (hash) prefix:", r.json()["token"][:10])

        ant = anthropic.Anthropic(base_url=GW, api_key=key)
        ant_pt = anthropic.Anthropic(base_url=GW + "/anthropic", api_key=key)
        oai = openai.OpenAI(base_url=GW + "/v1", api_key=key)
        msgs = [{"role": "user", "content": "hi"}]

        def a_plain():
            cid, h = corr("anthropic-messages")
            raw = ant.messages.with_raw_response.create(model="claude-sonnet-4-5", max_tokens=100, messages=msgs, extra_headers=h)
            show("anthropic /v1/messages", raw, raw.parse().content[0].text)

        def a_stream():
            cid, h = corr("anthropic-messages-stream")
            with ant.messages.stream(model="claude-sonnet-4-5", max_tokens=100, messages=msgs, extra_headers=h) as s:
                text = "".join(s.text_stream)
                final = s.get_final_message()
            print(f"{'anthropic /v1/messages stream':34} -> text={text!r} usage={final.usage.input_tokens}/{final.usage.output_tokens}")

        def pt_plain(model="claude-sonnet-4-5", label="anthropic pass-through /anthropic"):
            cid, h = corr("anthropic-passthrough-" + model)
            raw = ant_pt.messages.with_raw_response.create(model=model, max_tokens=100, messages=msgs, extra_headers=h)
            show(label, raw, raw.parse().content[0].text)

        def pt_stream():
            cid, h = corr("anthropic-passthrough-stream")
            with ant_pt.messages.stream(model="claude-sonnet-4-5", max_tokens=100, messages=msgs, extra_headers=h) as s:
                text = "".join(s.text_stream)
            print(f"{'anthropic pass-through stream':34} -> text={text!r}")

        def o_chat():
            cid, h = corr("openai-chat")
            raw = oai.chat.completions.with_raw_response.create(model="gpt-4.1-mini", max_tokens=100, messages=msgs, extra_headers=h)
            show("openai chat.completions", raw, raw.parse().choices[0].message.content)

        def o_chat_stream():
            cid, h = corr("openai-chat-stream")
            s = oai.chat.completions.create(model="gpt-4.1-mini", max_tokens=100, messages=msgs, stream=True,
                                            stream_options={"include_usage": True}, extra_headers=h)
            parts, usage = [], None
            for ch in s:
                if ch.choices and ch.choices[0].delta.content:
                    parts.append(ch.choices[0].delta.content)
                usage = ch.usage or usage
            print(f"{'openai chat.completions stream':34} -> text={''.join(parts)!r} usage={usage and (usage.prompt_tokens, usage.completion_tokens)}")

        def o_resp():
            cid, h = corr("openai-responses")
            raw = oai.responses.with_raw_response.create(model="gpt-4.1-mini", input="hi", max_output_tokens=100, extra_headers=h)
            show("openai responses", raw, raw.parse().output_text)

        def o_resp_stream():
            cid, h = corr("openai-responses-stream")
            s = oai.responses.create(model="gpt-4.1-mini", input="hi", max_output_tokens=100, stream=True, extra_headers=h)
            kinds = [ev.type for ev in s]
            print(f"{'openai responses stream':34} -> events={kinds}")

        def o_image():
            cid, h = corr("openai-image")
            raw = oai.images.with_raw_response.generate(model="gpt-image-1", prompt="a cat", extra_headers=h)
            show("openai images.generate", raw, (raw.parse().data[0].b64_json or "")[:12])

        for label, fn in [("a_plain", a_plain), ("a_stream", a_stream), ("pt_plain", pt_plain), ("pt_stream", pt_stream),
                          ("pt_not_allowed", lambda: pt_plain("claude-haiku-4-5", "pass-through, model NOT in key")),
                          ("o_chat", o_chat), ("o_chat_stream", o_chat_stream), ("o_resp", o_resp),
                          ("o_resp_stream", o_resp_stream), ("o_image", o_image)]:
            if len(sys.argv) > 1 and label not in sys.argv[1:]:
                continue
            run(c, label, fn)


if __name__ == "__main__":
    main()

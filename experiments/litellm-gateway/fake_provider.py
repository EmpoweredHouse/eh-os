"""A fake Anthropic + OpenAI upstream for the LiteLLM experiment.

Every call reports a fixed usage (IN_TOK input, OUT_TOK output tokens) so that cost is
predictable, and sleeps DELAY_MS first, so concurrent requests overlap like real ones.
Logs each request's path, model and the headers LiteLLM forwards (auth masked).
"""

import json
import os
import sys
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

IN_TOK = int(os.environ.get("IN_TOK", "1000"))
OUT_TOK = int(os.environ.get("OUT_TOK", "1000"))
DELAY = int(os.environ.get("DELAY_MS", "0")) / 1000


def log(*a):
    print(*a, flush=True, file=sys.stderr)


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def _json(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def _sse_start(self):
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("cache-control", "no-cache")
        self.send_header("connection", "close")
        self.end_headers()
        self.close_connection = True

    def _sse(self, event, data):
        out = (f"event: {event}\n" if event else "") + f"data: {json.dumps(data) if not isinstance(data, str) else data}\n\n"
        self.wfile.write(out.encode())
        self.wfile.flush()

    def do_GET(self):
        log("GET", self.path)
        self._json(200, {"ok": True})

    def do_POST(self):
        n = int(self.headers.get("content-length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            body = json.loads(raw or b"{}")
        except Exception:
            body = {}
        hdrs = {k: (v[:12] + "…" if k.lower() in ("authorization", "x-api-key") else v)
                for k, v in self.headers.items()
                if k.lower() not in ("content-length", "host", "accept-encoding", "connection")}
        log("POST", self.path, "model=", body.get("model"), "stream=", body.get("stream"), "headers=", json.dumps(hdrs))
        if DELAY:
            time.sleep(DELAY)
        p = self.path.split("?")[0]
        if p.endswith("/messages"):
            return self.anthropic(body)
        if p.endswith("/chat/completions"):
            return self.chat(body)
        if p.endswith("/responses"):
            return self.openai_responses(body)
        if p.endswith("/images/generations"):
            return self._json(200, {"created": int(time.time()), "data": [{"b64_json": "iVBORw0KGgo="}],
                                    "usage": {"input_tokens": 50, "output_tokens": 4160, "total_tokens": 4210,
                                              "input_tokens_details": {"text_tokens": 50, "image_tokens": 0}}})
        self._json(404, {"error": "fake: unknown path " + p})

    def anthropic(self, body):
        mid = "msg_" + uuid.uuid4().hex[:12]
        model = body.get("model")
        if not body.get("stream"):
            return self._json(200, {"id": mid, "type": "message", "role": "assistant", "model": model,
                                    "content": [{"type": "text", "text": "fake anthropic reply"}],
                                    "stop_reason": "end_turn", "stop_sequence": None,
                                    "usage": {"input_tokens": IN_TOK, "output_tokens": OUT_TOK}})
        self._sse_start()
        self._sse("message_start", {"type": "message_start", "message": {"id": mid, "type": "message", "role": "assistant",
                  "model": model, "content": [], "stop_reason": None, "stop_sequence": None,
                  "usage": {"input_tokens": IN_TOK, "output_tokens": 1}}})
        self._sse("content_block_start", {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}})
        for w in ["fake ", "anthropic ", "stream"]:
            self._sse("content_block_delta", {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": w}})
        self._sse("content_block_stop", {"type": "content_block_stop", "index": 0})
        self._sse("message_delta", {"type": "message_delta", "delta": {"stop_reason": "end_turn", "stop_sequence": None},
                  "usage": {"output_tokens": OUT_TOK}})
        self._sse("message_stop", {"type": "message_stop"})

    def chat(self, body):
        cid = "chatcmpl-" + uuid.uuid4().hex[:12]
        model = body.get("model")
        usage = {"prompt_tokens": IN_TOK, "completion_tokens": OUT_TOK, "total_tokens": IN_TOK + OUT_TOK}
        if not body.get("stream"):
            return self._json(200, {"id": cid, "object": "chat.completion", "created": int(time.time()), "model": model,
                                    "choices": [{"index": 0, "message": {"role": "assistant", "content": "fake openai reply"},
                                                 "finish_reason": "stop"}], "usage": usage})
        self._sse_start()
        base = {"id": cid, "object": "chat.completion.chunk", "created": int(time.time()), "model": model}
        for w in ["fake ", "openai ", "stream"]:
            self._sse(None, {**base, "choices": [{"index": 0, "delta": {"content": w}, "finish_reason": None}]})
        self._sse(None, {**base, "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}]})
        self._sse(None, {**base, "choices": [], "usage": usage})
        self._sse(None, "[DONE]")

    def openai_responses(self, body):
        rid = "resp_" + uuid.uuid4().hex[:12]
        model = body.get("model")
        resp = {"id": rid, "object": "response", "created_at": int(time.time()), "status": "completed", "model": model,
                "output": [{"type": "message", "id": "msg_" + rid, "status": "completed", "role": "assistant",
                            "content": [{"type": "output_text", "text": "fake responses reply", "annotations": []}]}],
                "usage": {"input_tokens": IN_TOK, "output_tokens": OUT_TOK, "total_tokens": IN_TOK + OUT_TOK,
                          "input_tokens_details": {"cached_tokens": 0}, "output_tokens_details": {"reasoning_tokens": 0}}}
        if not body.get("stream"):
            return self._json(200, resp)
        self._sse_start()
        self._sse("response.created", {"type": "response.created", "sequence_number": 0,
                  "response": {**resp, "status": "in_progress", "output": [], "usage": None}})
        # The SDK's stream accumulator needs the item and its content part before the first delta.
        self._sse("response.output_item.added", {"type": "response.output_item.added", "sequence_number": 1,
                  "output_index": 0, "item": {"type": "message", "id": "msg_" + rid, "status": "in_progress",
                                              "role": "assistant", "content": []}})
        self._sse("response.content_part.added", {"type": "response.content_part.added", "sequence_number": 2,
                  "item_id": "msg_" + rid, "output_index": 0, "content_index": 0,
                  "part": {"type": "output_text", "text": "", "annotations": []}})
        self._sse("response.output_text.delta", {"type": "response.output_text.delta", "sequence_number": 3,
                  "item_id": "msg_" + rid, "output_index": 0, "content_index": 0, "delta": "fake responses stream"})
        self._sse("response.completed", {"type": "response.completed", "sequence_number": 4, "response": resp})


if __name__ == "__main__":
    log("fake provider on :8080")
    ThreadingHTTPServer(("0.0.0.0", 8080), H).serve_forever()

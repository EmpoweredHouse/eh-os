"""A utility service for EHOS's cluster tests: a converter with no Elixir and no library of EHOS.

It answers on two ports, as its ehos.yaml says: 8080, where POST /convert returns the body it was
sent in upper case, and 8081, where GET /ready and GET /live answer 200. It writes one line to its
standard output when it starts and one for each conversion, naming the request's x-request-id,
which EHOS's log collector keeps
under the service's name. It holds nothing between two requests.
"""

import http.server
import re
import sys
import threading


class Converter(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/convert":
            self.send_error(404)
            return

        length = int(self.headers.get("content-length", "0"))
        if length > 1_048_576:
            self.send_error(413)
            return

        converted = self.rfile.read(length).upper()
        # The caller's x-request-id, which a test finds its own line by; never the body.
        request = re.sub(r"[^\x21-\x7e]", "?", self.headers.get("x-request-id", "-"))[:64]
        print(f"converter: converted {len(converted)} bytes for request {request}", flush=True)
        self.send_response(200)
        self.send_header("content-type", "text/plain")
        self.send_header("content-length", str(len(converted)))
        self.end_headers()
        self.wfile.write(converted)

    # One line for each conversion, not for each request.
    def log_message(self, format, *args):
        pass


class Health(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in ("/ready", "/live"):
            self.send_error(404)
            return

        self.send_response(200)
        self.send_header("content-length", "2")
        self.end_headers()
        self.wfile.write(b"ok")

    def log_message(self, format, *args):
        pass


def serve(port, handler):
    http.server.ThreadingHTTPServer(("", port), handler).serve_forever()


if __name__ == "__main__":
    threading.Thread(target=serve, args=(8081, Health), daemon=True).start()
    print("converter: listening on 8080, health on 8081", flush=True)
    try:
        serve(8080, Converter)
    except KeyboardInterrupt:
        sys.exit(0)

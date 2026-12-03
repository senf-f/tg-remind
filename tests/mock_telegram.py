"""Fake api.telegram.org for tests: TLS on 443, token 123:good is valid."""
import json
import ssl
from http.server import BaseHTTPRequestHandler, HTTPServer

GOOD = "123:good"
calls = {"getUpdates": 0}


class H(BaseHTTPRequestHandler):
    def _reply(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _route(self):
        parts = self.path.strip("/").split("/")
        token, method = parts[0][3:], parts[1]
        if token != GOOD:
            return self._reply(401, {"ok": False, "description": "Unauthorized"})
        if method == "getMe":
            return self._reply(200, {"ok": True, "result": {"username": "test_bot"}})
        if method == "getUpdates":
            calls["getUpdates"] += 1  # first poll empty: user hasn't pressed Start yet
            res = [] if calls["getUpdates"] < 2 else [{"message": {"chat": {"id": 42, "type": "private"}}}]
            return self._reply(200, {"ok": True, "result": res})
        if method == "sendMessage":
            data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
            with open("/tmp/sent.log", "a") as fh:
                fh.write(json.dumps(data, ensure_ascii=False) + "\n")
            return self._reply(200, {"ok": True, "result": {}})
        self._reply(404, {"ok": False})

    do_GET = do_POST = _route

    def log_message(self, *a):
        pass


srv = HTTPServer(("0.0.0.0", 443), H)
ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain("/tmp/tg.crt", "/tmp/tg.key")
srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
srv.serve_forever()

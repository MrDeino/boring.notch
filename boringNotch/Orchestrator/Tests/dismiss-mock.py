# Self-exiting mock serve on 47999 for POST /api/deploys/dismiss (ORCH_DISMISS_MOCK). Never the live 4777. Synthetic data only.
import http.server, threading, os, json
class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        ok = self.path == "/api/deploys/dismiss" and self.headers.get("x-orch") == "1"
        code = 400 if not ok else (200 if body.get("project") == "ok" else 500)
        self.send_response(code); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"{}")
threading.Timer(30, os._exit, [0]).start()
http.server.HTTPServer(("127.0.0.1", 47999), H).serve_forever()

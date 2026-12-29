#!/usr/bin/env python3
"""Proxy HTTP registrador para el lab del Directorio (fix D1+D2).

El API de lejianwen no registra los requests HTTP en su log, asi que el
harness interpone este proxy transparente entre el cliente de banco y el
apimain real: el cliente se compila con api-server=http://127.0.0.1:21115
y cada request queda asentado en el log como:

    POST /api/currentUser -> 200 auth=si bytes=123

Sin cuerpos y sin tokens: solo metodo, ruta, estado, presencia del header
Authorization y tamanos. Uso:

    python api-proxy.py <puerto-escucha> <puerto-destino> <archivo-log>
"""
import http.client
import http.server
import sys
import threading

LISTEN = int(sys.argv[1])
TARGET = int(sys.argv[2])
LOG = sys.argv[3]
_lock = threading.Lock()


def log(line):
    with _lock:
        with open(LOG, "a", encoding="utf-8") as f:
            f.write(line + "\n")
    print(line, flush=True)


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _forward(self, method):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else None
        headers = {k: v for k, v in self.headers.items()
                   if k.lower() not in ("host", "content-length", "connection")}
        conn = http.client.HTTPConnection("127.0.0.1", TARGET, timeout=30)
        try:
            conn.request(method, self.path, body=body, headers=headers)
            resp = conn.getresponse()
            data = resp.read()
            status = resp.status
            resp_headers = resp.getheaders()
        finally:
            conn.close()
        auth = "si" if self.headers.get("Authorization") else "no"
        log(f"{method} {self.path} -> {status} auth={auth} bytes={len(data)}")
        self.send_response(status)
        sent_len = False
        for k, v in resp_headers:
            if k.lower() in ("transfer-encoding", "connection"):
                continue
            if k.lower() == "content-length":
                sent_len = True
            self.send_header(k, v)
        if not sent_len:
            self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if method != "HEAD":
            self.wfile.write(data)

    def do_GET(self):
        self._forward("GET")

    def do_POST(self):
        self._forward("POST")

    def do_PUT(self):
        self._forward("PUT")

    def do_DELETE(self):
        self._forward("DELETE")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    log(f"# proxy escuchando en 127.0.0.1:{LISTEN} -> 127.0.0.1:{TARGET}")
    http.server.ThreadingHTTPServer(("127.0.0.1", LISTEN), Handler).serve_forever()

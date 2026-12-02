import http.server
import os
import socketserver
import sys

WEB_DIR = sys.argv[1]
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8088


class SpaHandler(http.server.SimpleHTTPRequestHandler):
    timeout = 15

    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=WEB_DIR, **kwargs)

    def do_GET(self):
        path_only = self.path.split("?", 1)[0]
        full = os.path.join(WEB_DIR, path_only.lstrip("/"))
        if not os.path.exists(full) or os.path.isdir(full):
            if not os.path.exists(os.path.join(full, "index.html")):
                self.path = "/index.html"
        return super().do_GET()

    def end_headers(self):
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def log_message(self, format, *args):
        pass


class ReusableTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == "__main__":
    with ReusableTCPServer(("127.0.0.1", PORT), SpaHandler) as httpd:
        print(f"Yanji Web server listening on http://127.0.0.1:{PORT} -> {WEB_DIR}", flush=True)
        httpd.serve_forever()

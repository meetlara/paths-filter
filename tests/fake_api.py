"""Local stand-in for GET /repos/<repo>/pulls/<n>/files, for the tests.

Usage: fake_api.py <dir>. Writes its port to <dir>/port and serves <dir>/files.json, paginated.
With <dir>/status it answers that HTTP status instead.
"""
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

directory = sys.argv[1]


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlparse(self.path)
        query = {key: int(values[0]) for key, values in parse_qs(url.query).items()}
        status, body, link = 404, {"message": "Not Found"}, None
        if url.path == "/repos/meetlara/some-repo/pulls/7/files" and self.headers["Authorization"]:
            size, page = query.get("per_page", 30), query.get("page", 1)
            with open(os.path.join(directory, "files.json")) as file:
                files = json.load(file)
            status, body = 200, files[size * (page - 1): size * page][:max(0, 3000 - size * (page - 1))]
            if size * page < min(len(files), 3000):
                link = f'<http://{self.headers["Host"]}{url.path}?per_page={size}&page={page + 1}>; rel="next"'
            override = os.path.join(directory, "status")
            if os.path.exists(override):
                with open(override) as file:
                    status = int(file.read())
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        if link:
            self.send_header("Link", link)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(os.path.join(directory, "port.tmp"), "w") as port_file:
    port_file.write(str(server.server_address[1]))
os.replace(os.path.join(directory, "port.tmp"), os.path.join(directory, "port"))
server.serve_forever()

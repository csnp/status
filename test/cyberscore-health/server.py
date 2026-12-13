"""A stand-in for www.cyberscore.org. A case decides every answer by writing a file.

The files are home, version, health and industries, in the folder named on the command line.
The first line is the status code, then the seconds to wait before answering, or the word
"hangup" to close the line without a word, or "cut" to break off in the middle of the body.
Everything after the first line is the body. A file named home.1 is the answer to the first
request only, home.2 to the second, and so on; every other request gets home.

The port is chosen by the system and written to the file "port", so two runs never meet.
"""
import collections
import http.server
import os
import sys
import time

FOLDER = sys.argv[1]
NAMES = {
    "/": "home",
    "/version.json": "version",
    "/api/health": "health",
    "/api/benchmarks?domain=csnp.org": "industries",
}
asked = collections.Counter()


class Site(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        name = NAMES.get(self.path)
        if name is None:
            self.send_error(404)
            return
        asked[name] += 1
        answer = os.path.join(FOLDER, f"{name}.{asked[name]}")
        if not os.path.exists(answer):
            answer = os.path.join(FOLDER, name)
        with open(answer, "rb") as f:
            first, _, body = f.read().partition(b"\n")
        code, _, how = first.decode().partition(" ")
        if how == "hangup":
            return
        if how and how != "cut":
            time.sleep(float(how))
        self.send_response(int(code))
        if code.startswith("3"):
            self.send_header("Location", "/version.json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body[: len(body) // 2] if how == "cut" else body)

    def log_message(self, *args):
        pass


with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site) as httpd:
    with open(os.path.join(FOLDER, "port.new"), "w") as f:
        f.write(str(httpd.server_address[1]))
    os.rename(os.path.join(FOLDER, "port.new"), os.path.join(FOLDER, "port"))
    httpd.serve_forever()

"""Local stand-in for the Better Rail API during simulator upgrade rehearsals (apps/ios/QA/upgrade.md).

Forwards read-only calls (GET, and the POST timetable search under rail-api/) to production and answers every other
request (PUT /device, POST/DELETE /ride, PUT /ride/alarm, ...) with 503 without forwarding it; DELETE /device gets a
404, so "Delete all data" forgets the Keychain identity as after a real delete. Every request is
logged as one JSON line, with the device id and a hash of the bearer secret, so identity reuse can be compared.

    python3 -I apps/ios/scripts/qa-api-guard.py --port 8788 --log .build/qa/upgrade/api-guard.jsonl

Point the app at it from inside the same `slot.sh sim` job that launches it, through the job's own `$SIM_UDID` (never a
simulator name: a parallel job may hold BR-iPhone). The default goes into the app container's plist, since `simctl spawn
defaults` writes a domain the sandboxed app never reads:

    apps/ios/scripts/slot.sh sim -- sh -c '
      data=$(xcrun simctl get_app_container "$SIM_UDID" il.co.better-rail data) &&
      defaults write "$data/Library/Preferences/il.co.better-rail" APIBaseURL http://127.0.0.1:8788/api/v1 &&
      xcrun simctl launch "$SIM_UDID" il.co.better-rail -APIBaseURL http://127.0.0.1:8788/api/v1'
"""

import argparse
import hashlib
import json
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

UPSTREAM = "https://api.better-rail.co.il"
FORWARDED_HEADERS = {"accept", "content-type", "accept-language", "user-agent"}


def is_read_only(method, path):
    return method == "GET" or (method == "POST" and path.startswith("/api/v1/rail-api/"))


class Handler(BaseHTTPRequestHandler):
    log_path = None

    def record(self, entry):
        with open(self.log_path, "a") as f:
            f.write(json.dumps(entry) + "\n")

    def handle_any(self):
        length = int(self.headers.get("Content-Length") or 0)
        body = self.rfile.read(length) if length else b""
        bearer = (self.headers.get("Authorization") or "").removeprefix("Bearer ")
        entry = {
            "time": time.strftime("%Y-%m-%dT%H:%M:%S"),
            "method": self.command,
            "path": self.path,
            "deviceId": self.headers.get("X-Device-Id"),
            "secretSha256": hashlib.sha256(bearer.encode()).hexdigest()[:16] if bearer else None,
        }
        if not is_read_only(self.command, self.path):
            entry["action"] = "blocked"
            entry["body"] = body.decode(errors="replace")[:4000]
            # "The server holds nothing": the app forgets its identity, as after a real delete
            entry["status"] = 404 if (self.command, self.path) == ("DELETE", "/api/v1/device") else 503
            self.record(entry)
            self.reply(entry["status"], b'{"error":"blocked by qa-api-guard"}', "application/json")
            return
        request = urllib.request.Request(UPSTREAM + self.path, data=body or None, method=self.command)
        for name, value in self.headers.items():
            if name.lower() in FORWARDED_HEADERS:
                request.add_header(name, value)
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                status, data, kind = response.status, response.read(), response.headers.get("Content-Type")
        except urllib.error.HTTPError as error:
            status, data, kind = error.code, error.read(), error.headers.get("Content-Type")
        except Exception as error:  # noqa: BLE001
            status, data, kind = 502, str(error).encode(), "text/plain"
        entry["action"] = "forwarded"
        entry["status"] = status
        self.record(entry)
        self.reply(status, data, kind or "application/json")

    def reply(self, status, data, kind):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    do_GET = do_POST = do_PUT = do_DELETE = do_PATCH = handle_any

    def log_message(self, *args):
        pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8788)
    parser.add_argument("--log", required=True)
    args = parser.parse_args()
    Handler.log_path = args.log
    ThreadingHTTPServer(("127.0.0.1", args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()

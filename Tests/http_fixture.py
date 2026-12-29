#!/usr/bin/env python3
"""Local synthetic server; never reads stored credentials or contacts a panel."""
import http.server
import json
import os
import tempfile
import subprocess
import threading
import sys
import time
import urllib.parse

class Handler(http.server.BaseHTTPRequestHandler):
    mode = "success"
    login_count = 0
    def log_message(self, format, *args): pass
    def send(self, status, payload, cookie=None):
        data = payload.encode() if isinstance(payload, str) else json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        if cookie: self.send_header("Set-Cookie", cookie)
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self):
        if self.path.startswith("/private/panel/api/clients/get/"):
            self.handle_write()
        elif self.path == "/private/" and self.mode == "csrf-html":
            self.send(200, "<html></html>")
        elif self.path == "/private/csrf-token" and self.mode == "csrf-html":
            self.send(200, "<html>login</html>")
        elif self.path == "/private/":
            self.send(200, '<meta name="csrf-token" content="fixture-csrf">', 'csrf=fixture; Path=/private/')
        elif self.path == "/private/panel/csrf-token":
            # Post-login mint, as the panel's own SPA does at startup. In
            # csrf-rotate mode the pre-login token stops working for POSTs
            # after login, so only this fresh token is accepted there.
            if "session=authenticated" not in self.headers.get("Cookie", ""):
                self.send(401, {})
            elif self.mode == "csrf-rotate":
                self.send(200, {"success": True, "obj": "fixture-csrf-2"})
            else:
                self.send(200, {"success": True, "obj": "fixture-csrf"})
        elif self.path == "/private/panel/api/inbounds/list":
            if "session=authenticated" not in self.headers.get("Cookie", ""):
                self.send(401, {})
            elif self.mode == "403": self.send(403, "")
            elif self.mode == "invalid": self.send(200, {"success": True, "obj": {"unexpected": []}})
            else:
                stats = {"email": "fixture", "up": 2, "down": 3}
                if self.mode == "onlines-down":
                    stats["lastOnline"] = int(time.time() * 1000)
                self.send(200, {"success": True, "obj": [{"remark": "fixture", "protocol": "vless", "settings": json.dumps({"clients": [{"email": "fixture", "id": "uuid-1", "subId": "sub-fixture", "flow": "xtls-rprx-vision", "enable": True, "totalGB": 0, "expiryTime": 0}]}), "clientStats": [stats]}]})
        else: self.send(404, "")
    def do_POST(self):
        if self.path.startswith("/bwh/"):
            if self.mode.startswith("connect-"):
                Handler.api_requests.append(self.path)
                form = urllib.parse.parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
                if form != {"veid": ["123456"], "api_key": ["fixture-only"]}:
                    self.send(400, {})
                    return
                if self.mode == "connect-redirect":
                    self.send_response(307)
                    self.send_header("Location", f"http://localhost:{self.server.server_port}/bwh/redirect")
                    self.end_headers()
                    return
                self.send(200, {
                    "connect-empty": {},
                    "connect-html": "<html>login</html>",
                    "connect-valid": {"error": 0, "hostname": "fixture.test"},
                    "connect-rejected": {"error": 1, "message": "Do not echo fixture-only"},
                    "connect-malformed": {"error": "unknown", "hostname": "fixture.test"},
                }[self.mode])
            elif self.mode == "partial-history":
                form = urllib.parse.parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
                if form != {"veid": ["123456"], "api_key": ["key+abc&= /中文"]}:
                    self.send(400, {})
                elif self.path == "/bwh/getServiceInfo":
                    self.send(200, {"error": 0, "hostname": "fixture.test", "data_counter": 12,
                                    "plan_monthly_data": 1000, "data_next_reset": int(time.time()) + 86400})
                elif self.path == "/bwh/getRawUsageStats":
                    Handler.history_count += 1
                    self.send(*{
                        1: (200, {"error": 0, "array": [[int(time.time()), 0, 2, 3]]}),
                        2: (503, {}),
                        3: (200, "<html>oops</html>"),
                        4: (200, {"error": 0, "data": [{"bad": 1}]}),
                        5: (200, {"error": 0, "data": [{"timestamp": int(time.time())}]}),
                        6: (200, {"error": 0, "data": [[int(time.time()), 0, "nan", "bad"]]}),
                        7: (200, {"error": 0, "data": []}),
                    }[Handler.history_count])
                else:
                    self.send(200, {"error": 0})
            elif self.mode == "bwh-auth":
                self.send(200, {"error": 1, "message": "Invalid API credentials"})
            else:
                time.sleep(2)
                self.send(500, {})
            return
        if self.path == "/private/login":
            Handler.login_count += 1
            raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
            content_type = self.headers.get("Content-Type", "").lower()
            if content_type.startswith("application/x-www-form-urlencoded"):
                parsed = urllib.parse.parse_qs(raw.decode(), keep_blank_values=True)
                body = {key: values[-1] for key, values in parsed.items()}
            else:
                body = json.loads(raw)
            origin = f"http://127.0.0.1:{self.server.server_port}"
            use_cache = self.mode in ("session-write", "write-error", "test-session")
            valid = (
                self.headers.get("Origin") == origin
                and self.headers.get("Referer") == origin + "/private/"
                and self.headers.get("X-CSRF-Token") == "fixture-csrf"
                and self.headers.get("X-Requested-With") == "XMLHttpRequest"
                and "csrf=fixture" in self.headers.get("Cookie", "")
                and body == {"username": "fixture", "password": "p&+= fixture", "twoFactorCode": "" if use_cache else "123456"}
            )
            if not valid: self.send(403, "")
            elif self.mode == "login-html": self.send(200, "<html>bad</html>")
            elif self.mode == "auth": self.send(200, {"success": False, "msg": "fixture rejected"})
            elif self.mode == "unauthorized": self.send(401, {})
            else: self.send(200, {"success": True}, 'session=authenticated; Path=/private/')
        elif self.path.startswith("/private/panel/api/clients/") and not self.path.endswith("/onlines") \
                or self.path == "/private/panel/api/setting/defaultSettings":
            self.handle_write()
        elif self.path.endswith("/onlines"):
            if self.mode == "onlines-down": self.send(403, "")
            elif self.mode == "csrf-rotate":
                if self.headers.get("X-CSRF-Token") != "fixture-csrf-2": self.send(403, "")
                else: self.send(200, {"success": True, "obj": ["fixture"]})
            elif self.headers.get("X-CSRF-Token") != "fixture-csrf": self.send(403, "")
            else: self.send(200, {"success": True, "obj": ["fixture"]})
        elif self.mode == "403": self.send(403, "")
        else: self.send(404, "")

RECORD = {
    "id": 12, "email": "fixture", "uuid": "uuid-1", "subId": "sub-fixture",
    "password": "", "auth": "", "flow": "xtls-rprx-vision", "security": "auto",
    "reverse": json.dumps({"tag": "r1"}), "privateKey": "", "publicKey": "",
    "allowedIPs": "", "preSharedKey": "", "keepAlive": 0, "forwardedPorts": "",
    "secret": "", "adTag": "", "limitIp": 2, "limitHwid": 1, "totalGB": 0,
    "expiryTime": 0, "enable": True, "tgId": 0, "group": "g", "comment": "c",
    "reset": 0, "resetDay": 0, "resetWeekday": 0, "resetMax": 0,
    "trafficReset": "never", "trafficResetDay": 1, "createdAt": 1, "updatedAt": 2,
}

# What the panel's own ClientRecord.ToClient produces from RECORD, plus the edit.
EXPECTED_UPDATE = {
    "id": "uuid-1", "email": "fixture", "subId": "sub-fixture", "password": "",
    "auth": "", "flow": "xtls-rprx-vision", "security": "auto", "reverse": {"tag": "r1"},
    "privateKey": "", "publicKey": "", "preSharedKey": "", "forwardedPorts": "",
    "secret": "", "adTag": "", "limitIp": 2, "limitHwid": 1,
    "totalGB": 53687091200, "expiryTime": 1893456000000, "enable": True, "tgId": 0,
    "group": "g", "comment": "c", "reset": 0, "resetDay": 0, "resetWeekday": 0,
    "resetMax": 0, "trafficReset": "never", "trafficResetDay": 1,
}

def _write_ok(self):
    return (
        "session=authenticated" in self.headers.get("Cookie", "")
        and self.headers.get("X-CSRF-Token") == "fixture-csrf"
    )

def handle_write(self):
    raw = self.rfile.read(int(self.headers.get("Content-Length", 0) or 0))
    if not self._write_ok():
        self.send(401, {}); return
    path = self.path
    if self.mode in ("session-write", "write-error"):
        Handler.write_attempts.append(path)
        if self.mode == "write-error":
            self.send(500, {}); return
        if Handler.write_attempts.count(path) == 1:
            self.send(401 if "resetTraffic" in path else 403, {}); return
    if self.command == "GET" and path == "/private/panel/api/clients/get/fixture":
        self.send(200, {"success": True, "obj": {"client": RECORD, "inboundIds": [7]}}); return
    if path == "/private/panel/api/setting/defaultSettings":
        self.send(200, {"success": True, "obj": {"subEnable": True, "subURI": "https://sub.example/sub/", "subClashEnable": True, "subClashURI": "https://sub.example/clash/", "subJsonEnable": False, "subJsonURI": ""}}); return
    if path == "/private/panel/api/clients/resetTraffic/fixture":
        self.send(200, {"success": True, "obj": None}); return
    if path in ("/private/panel/api/clients/bulkDisable", "/private/panel/api/clients/bulkEnable"):
        if json.loads(raw or b"{}") != {"emails": ["fixture"]}:
            self.send(200, {"success": False, "msg": "unexpected bulk body"}); return
        if self.mode == "write-reject":
            self.send(200, {"success": True, "obj": {"changed": 0, "skipped": [{"email": "fixture", "reason": "fixture refused"}]}})
        else:
            self.send(200, {"success": True, "obj": {"changed": 1}})
        return
    if path == "/private/panel/api/clients/update/fixture":
        ok = self.headers.get("Content-Type", "").startswith("application/json") and json.loads(raw or b"{}") == EXPECTED_UPDATE
        if ok:
            self.send(200, {"success": True, "obj": None})
        else:
            self.send(200, {"success": False, "msg": "unexpected payload " + raw.decode()})
        return
    self.send(404, "")

Handler._write_ok = _write_ok
Handler.handle_write = handle_write

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    for mode, expected in [
        ("success", "success"),
        ("csrf-rotate", "csrf-rotate"),
        ("onlines-down", "onlines-down"),
        ("403", "403"),
        ("auth", "HTTP 200"),
        ("invalid", "无法识别"),
        ("auth", "routing-auth"),
        ("unauthorized", "routing-401"),
        ("bwh-auth", "bwh-routing"),
        ("connect-empty", "connect-empty"),
        ("connect-html", "connect-html"),
        ("connect-redirect", "connect-redirect"),
        ("partial-history", "partial-history"),
        ("login-html", "login-html"),
        ("csrf-html", "csrf-html"),
        ("test-session", "test-session"),
        ("session-write", "session-write"),
        ("write-error", "write-error"),
        ("connect-valid", "connect-valid"),
        ("connect-rejected", "connect-rejected"),
        ("connect-malformed", "connect-malformed"),
        ("success", "concurrency"),
        ("success", "writes"),
        ("write-reject", "write-reject"),
    ]:
        Handler.mode = mode
        Handler.login_count = 0
        Handler.api_requests = []
        Handler.write_attempts = []
        Handler.history_count = 0
        with tempfile.TemporaryDirectory() as home:
            result = subprocess.run([sys.argv[1], str(server.server_port), expected],
                                    env=dict(os.environ, HOME=home, CFFIXED_USER_HOME=home), timeout=45)
        if expected == "session-write":
            assert len(Handler.write_attempts) == 4 and len(set(Handler.write_attempts)) == 2
        elif expected == "write-error":
            assert len(Handler.write_attempts) == 1
        if result.returncode: sys.exit(result.returncode)
        if mode.startswith("connect-"):
            assert Handler.api_requests == ["/bwh/getServiceInfo"], "login should only load service info"
            assert Handler.login_count == 0
            continue
        expected_login_count = {"partial-history": 0, "test-session": 3, "csrf-html": 0, "session-write": 3, "bwh-routing": 0, "writes": 5, "write-reject": 2}.get(expected, 1)
        assert Handler.login_count == expected_login_count, "duplicate login detected"
    print("PASS exactly one login per refresh (including concurrent callers)")
finally: server.shutdown()

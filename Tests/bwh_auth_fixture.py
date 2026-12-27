#!/usr/bin/env python3
"""Local loopback HTTP fixture exercising BandwagonWebAuthCoordinator's full
Email 2FA + timeout pause/resume + /services + header-mapped CSV export flow."""
import http.server
import subprocess
import sys
import threading
import urllib.parse


class BWHAuthHandler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def _send_html(self, status, body, headers=None):
        encoded = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(encoded)))
        if headers:
            for k, v in headers.items():
                self.send_header(k, v)
        self.end_headers()
        self.wfile.write(encoded)

    def _is_authed(self):
        cookie = self.headers.get("Cookie", "")
        return "bwh_session=authed_ok" in cookie

    def do_GET(self):
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path == "/clientarea.php":
            if self._is_authed():
                self._send_html(
                    200,
                    """<!doctype html><html><body>
                    <a href="/logout.php">Logout</a>
                    <a href="/services">My Services</a>
                    </body></html>""",
                )
                return
            self._send_html(
                200,
                """<!doctype html><html><head><title>Client Area</title></head><body>
                <form method="post" action="/dologin.php">
                  <input type="hidden" name="token" value="csrf123" />
                  <input type="text" name="username" />
                  <input type="password" name="password" />
                  <input type="submit" id="login" value="Login" />
                </form>
                <footer>My Services | Contact Us</footer>
                </body></html>""",
            )
            return

        if parsed.path == "/services":
            if not self._is_authed():
                self._send_html(302, "", {"Location": "/clientarea.php"})
                return
            # Standalone Manage Services UI: NO logout.php link, has Back to Client Area + Export CSV
            self._send_html(
                200,
                """<!doctype html><html><head><title>Manage Services</title></head><body>
                <div>
                  <a href="/clientarea.php">Back to Client Area</a> |
                  <a href="/services/export-keys">Export all services with private API keys</a> |
                  <a href="/clientarea.php?action=products">Old version of this page</a>
                </div>
                <table><tr><td>KVM-20G</td><td>Active</td></tr></table>
                </body></html>""",
            )
            return

        if parsed.path == "/services/export-keys":
            if not self._is_authed():
                self._send_html(403, "Forbidden")
                return
            # Columns deliberately shuffled (API_KEY first, IS_TERMINATED middle, VEID last)
            # + row 1 is TERMINATED (must be ignored!), row 2 is ACTIVE (must be picked!).
            csv_html = """<html><body><pre>API_KEY,HOSTNAME,IS_TERMINATED,PRIMARY_IP,VEID
private_TerminatedKeyShouldNeverBePicked1234,"old-box, archived",1,198.51.100.9,1111111
private_ActiveFixtureKey9876543210abcdef,"us-ca, prod-node",0,203.0.113.88,2468135</pre></body></html>"""
            self._send_html(200, csv_html)
            return

        self._send_html(404, "Not Found")

    def do_POST(self):
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8")
        form = urllib.parse.parse_qs(raw)
        parsed = urllib.parse.urlparse(self.path)

        if parsed.path == "/dologin.php":
            user = form.get("username", [""])[0]
            pwd = form.get("password", [""])[0]
            if user == "tester@example.com" and pwd == "correct-horse-battery":
                # Simulate BandwagonHost Email 2FA page WITH hidden username field!
                self._send_html(
                    200,
                    """<!doctype html><html><head><title>Email Verification</title></head><body>
                    <h3>Verification Code Required</h3>
                    <p>We have sent a verification code to your email address. Please enter the code below.</p>
                    <form id="twofa-form" method="post" action="/verify-email-2fa">
                      <input type="hidden" name="username" value="tester@example.com" />
                      <input type="text" id="email-otp" name="code" value="" />
                      <button type="submit" id="verify-btn">Verify</button>
                    </form>
                    </body></html>""",
                )
            else:
                self._send_html(
                    200,
                    """<!doctype html><html><body>
                    <div class="alert alert-danger">Login Details Incorrect. Please try again.</div>
                    <form method="post" action="/dologin.php">
                      <input type="text" name="username" />
                      <input type="password" name="password" />
                      <input type="submit" value="Login" />
                    </form>
                    </body></html>""",
                )
            return

        if parsed.path == "/verify-email-2fa":
            otp = form.get("code", [""])[0]
            if otp == "654321":
                self._send_html(
                    302,
                    "",
                    {
                        "Set-Cookie": "bwh_session=authed_ok; Path=/; HttpOnly",
                        "Location": "/services",
                    },
                )
            else:
                self._send_html(
                    200,
                    """<!doctype html><html><body>
                    <div class="alert alert-danger">Invalid verification code.</div>
                    <p>We have sent a verification code to your email address.</p>
                    <form id="twofa-form" method="post" action="/verify-email-2fa">
                      <input type="text" id="email-otp" name="code" value="" />
                      <button type="submit" id="verify-btn">Verify</button>
                    </form>
                    </body></html>""",
                )
            return

        self._send_html(404, "Not Found")


def main():
    binary = sys.argv[1]
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), BWHAuthHandler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        proc = subprocess.run([binary, str(port)], check=False)
        sys.exit(proc.returncode)
    finally:
        server.shutdown()


if __name__ == "__main__":
    main()

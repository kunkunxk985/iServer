#!/usr/bin/env python3
"""Loopback-only provider for end-to-end login. Every list request must follow approval."""
from collections import Counter
import http.server
import subprocess
import sys
import threading
import urllib.parse


LOGIN = """
<form method="post" action="/dologin.php">
  <input type="hidden" name="token" value="fixture" />
  <input type="text" name="username" />
  <input type="password" name="password" />
  <button type="submit" id="login">Login</button>
</form>
<footer>My Services | Contact Us</footer>"""
NAV = '<a href="/logout.php">Logout</a><a href="/services">My Services</a>'
CLASSIC_NAV = """<div class="header"><span>Welcome: Test Customer</span>
    <a href="/logout.php">Logout</a> <a href="/networkissues.php">Global status</a></div>
    <div>Client Area</div>
    <div class="navbar">Hello, Test Customer!
        <ul style="display:none"><li><a href="/services">My Services</a></li>
        <li><a href="/clientarea.php?action=invoices">My Invoices</a></li></ul></div>"""
CLASSIC_HOME = CLASSIC_NAV + """<div><strong>Your Details</strong></div>
    <div><a href="/clientarea.php?action=products">1 Services</a></div>
    <div>0 Unpaid Invoices</div><div>Recent Support Tickets</div>"""
CSV = """API_KEY,HOSTNAME,IS_TERMINATED,PRIMARY_IP,VEID
private_TerminatedKeyShouldNeverBePicked1234,"old-box, archived",1,198.51.100.9,1111111
private_ActiveFixtureKey9876543210abcdef,"us-ca, prod-node",0,203.0.113.88,2468135"""
LINK = '<a href="/services/export-keys">Export all services with private API keys</a>'


class BWHAuthHandler(http.server.BaseHTTPRequestHandler):
    def handle(self):
        try:
            super().handle()
        except (ConnectionResetError, BrokenPipeError):
            # Cancelling a WebKit session also closes its idle connections.
            pass

    def log_message(self, fmt, *args):
        pass

    def send_page(self, body, status=200, headers=None):
        data = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(data)

    def cookie(self, name):
        for item in self.headers.get("Cookie", "").split(";"):
            key, _, value = item.strip().partition("=")
            if key == name:
                return value
        return ""

    def challenge(self, invalid=False):
        scenario = self.cookie("scenario")
        nav = "" if scenario == "simple" else NAV
        heading = "Device verification"
        code_field = '<input name="device_challenge" autocomplete="one-time-code" id="email-otp">'
        detail = "Enter the device verification code sent to your email."
        if scenario == "simple":
            heading = "Verification Code Required"
            code_field = '<input type="text" name="code" id="email-otp">'
        if scenario == "totp":
            heading = "Two-Factor Authentication"
            detail = "Enter a code from your authenticator."
            code_field = '<input type="tel" name="totp" id="email-otp">'
        if scenario == "consent":
            code_field += '<input type="checkbox" name="remember">Remember device'
        if scenario == "split":
            code_field = "".join('<input name="digit" type="tel" maxlength="1">' for _ in range(6))
        if scenario == "delayed":
            code_field = """<div id="later"></div>
            <script>setTimeout(() => { document.querySelector('#later').innerHTML =
                '<input name="check" id="email-otp">'; }, 380);</script>"""
        error = '<div class="alert-danger" id="retry">Invalid verification code. Try again.</div>' if invalid else ""
        if scenario == "expired":
            error = '<div class="alert-danger">Your verification code has expired.</div>'
        action = "https://example.invalid/verify" if scenario == "external-code" else "/verify-email-2fa"
        self.send_page(f"""<!doctype html><html><head><title>{heading}</title></head><body>
          {nav}<h1>{heading}</h1>{error}<p>{detail}</p>
          <form id="twofa-form" method="post" action="{action}">
            <input type="hidden" name="username" value="tester@example.test" />
            <div style="display:none"><input name="username"><input type="password"></div>
            {code_field}<button type="submit" id="verify-btn">Verify</button>
          </form></body></html>""", status=422 if invalid else (403 if scenario == "challenge-403" else 200))

    def approve(self, path):
        self.send_page("", 302, {"Set-Cookie": "approved=yes; Path=/; HttpOnly", "Location": path})

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        scenario = self.cookie("scenario")
        if url.path == "/clientarea.php" and "action=products" not in url.query:
            if self.cookie("approved") == "yes":
                if scenario in ("classic", "multiple"):
                    self.send_page(CLASSIC_HOME)
                elif scenario == "classic-header":
                    self.send_page(CLASSIC_NAV + "<div>Dashboard</div>")
                elif scenario == "classic-note":
                    self.send_page(CLASSIC_HOME + """<h3>Two-Factor Authentication</h3>
                        <p>You can manage email verification and security settings in your profile.</p>
                        <form role="search"><input name="q" type="text"></form>""")
                elif scenario == "unrecognized":
                    self.send_page(NAV + "<p>Unknown landing page</p>")
                else:
                    self.send_page(NAV + "<h1>Welcome back</h1>")
                return
            scenario = urllib.parse.parse_qs(url.query).get("scenario", ["simple"])[0]
            page = LOGIN
            if scenario == "named-controls":
                page = page.replace("</form>", '<input type="hidden" name="action" value="login"></form>')
            if scenario in ("captcha", "captcha-403"):
                page += '<div class="g-recaptcha">Human check</div>'
            if scenario == "external":
                page = page.replace("/dologin.php", "https://example.invalid/login")
            if scenario == "entry-403":
                page = "Forbidden"
            status = 403 if scenario in ("entry-403", "login-form-403", "captcha-403") else 200
            self.send_page(page, status, headers={"Set-Cookie": f"scenario={scenario}; Path=/; HttpOnly"})
            return

        if url.path not in ("/services", "/services/export-keys", "/clientarea.php"):
            self.send_page("Not Found", 404)
            return
        if self.cookie("approved") != "yes":
            self.server.early_requests.append(url.path)
            self.send_page("Not verified", 403)
            return
        self.server.requests[(scenario, url.path)] += 1
        if url.path == "/services/export-keys":
            if scenario == "named-controls" and self.command != "POST":
                self.send_page("Expected POST", 405)
                return
            if scenario == "forbidden":
                self.send_page("Unavailable", 403)
                return
            csv = CSV
            if scenario == "multiple":
                csv += '\nprivate_AnotherFixtureKey9876543210abcdef,"another",0,,7654321\n,"manual",0,,7162534'
            if scenario == "malformed":
                csv = "VEID,API_KEY,IS_TERMINATED\n1234567,,unknown"
            self.send_page("<html><body><pre>" + csv + "</pre></body></html>")
            return
        if scenario == "list-403" and url.path == "/services":
            self.send_page("Forbidden", 403)
            return
        if scenario == "legacy" and url.path == "/services":
            self.send_page("Not Found", 404)
            return
        export = LINK
        if scenario == "no-export":
            export = ""
        if scenario == "external-export":
            export = LINK.replace("/services/export-keys", "https://example.invalid/export")
        if scenario == "named-controls":
            export = """<form method="POST" action="/services/export-keys">
                <input type="hidden" name="action" value="export">
                <input type="hidden" name="method" value="csv">
                <button type="submit">Export all services with private API keys</button></form>"""
        if scenario == "form":
            export = """<form action="/services/export-keys"><input type="hidden" name="format" value="csv">
                <button type="submit">Export all services with private API keys</button></form>"""
        self.send_page(f"""<!doctype html><html><head><title>Manage Services</title></head><body>
          <h1>Manage Services</h1><a href="/clientarea.php">Back to Client Area</a>
          {export}<div hidden><input autocomplete="one-time-code"></div>
          <table><tr><td>Example VPS</td><td>Active</td></tr></table>
          </body></html>""")

    def do_POST(self):
        form = urllib.parse.parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
        scenario = self.cookie("scenario")
        if self.path == "/services/export-keys" and scenario == "named-controls":
            if form != {"action": ["export"], "method": ["csv"]}:
                self.send_page("Bad request", 400)
                return
            self.do_GET()
            return
        if self.path == "/dologin.php":
            self.server.logins[(scenario, form.get("password") == ["fixture-password"])] += 1
            if form.get("username") != ["tester@example.test"] or form.get("password") != ["fixture-password"]:
                self.send_page('<div class="alert-danger">Login Details Incorrect</div>' + LOGIN)
            elif scenario == "password-403":
                self.send_page("Forbidden", 403)
            elif scenario in ("simple", "retry", "delayed", "totp", "cancel", "multiple", "split", "expired",
                              "consent", "external-code", "challenge-403", "code-403",
                              "classic", "classic-note", "classic-header", "unrecognized"):
                self.challenge()
            elif scenario == "spa":
                self.send_page(NAV + """
                  <main><h1>Device verification</h1>
                    <form method="post" action="/verify-email-2fa" onsubmit="event.preventDefault(); complete()">
                      <input id="email-otp" autocomplete="one-time-code"><button id="verify-btn">Verify</button>
                    </form>
                  </main>
                  <script>
                    async function complete() {
                        const value = document.getElementById('email-otp').value;
                        document.querySelector('main').innerHTML = 'Verifying…';
                        await new Promise(resolve => setTimeout(resolve, 1700));
                        const response = await fetch('/verify-email-2fa', {method: 'POST', body: 'code=' + value});
                        if (response.ok) document.querySelector('main').innerHTML = '<h1>Welcome back</h1>';
                    }
                  </script>""")
            elif scenario == "classic-wait":
                self.send_page(CLASSIC_NAV + """<main></main><script>
                    history.replaceState({}, "", "/clientarea.php");
                    setTimeout(() => document.querySelector('main').innerHTML =
                        '<h2>Device verification</h2><form method="post" action="/verify-email-2fa">' +
                        '<input name="verification_code" id="email-otp" autocomplete="one-time-code">' +
                        '<button id="verify-btn">Verify</button></form>', 950);
                </script>""")
            elif scenario == "overlay":
                self.send_page(CLASSIC_HOME + """<h1>Welcome back</h1>
                    <form method="post" action="/verify-email-2fa">
                        <h2>Device verification</h2>
                        <input name="code" autocomplete="one-time-code"><button>Verify</button>
                    </form>
                    <script>setTimeout(() => document.querySelector('form').remove(), 700);</script>""")
            elif scenario == "shell":
                self.send_page('<nav>' + NAV + '</nav><script>history.replaceState({}, "", "/clientarea.php");</script>')
            elif scenario == "late":
                self.send_page('<nav>' + NAV + """</nav><main></main>
                    <script>
                        history.replaceState({}, "", "/clientarea.php");
                        setTimeout(() => document.querySelector('main').innerHTML =
                            '<h2>Verify your device</h2><form method="post" action="/verify-email-2fa">' +
                            '<input name="verification_code" id="email-otp" autocomplete="one-time-code">' +
                            '<button id="verify-btn">Verify</button></form>', 850);
                    </script>""")
            elif scenario == "logout-only":
                self.send_page('<a href="/logout.php">Logout</a>')
            else:
                self.approve("/clientarea.php")
            return
        if self.path == "/verify-email-2fa":
            if ["654321"] not in form.values() and form.get("digit") != list("654321"):
                self.challenge(invalid=True)
            elif scenario == "code-403":
                self.send_page("Forbidden", 403)
            elif scenario == "spa":
                self.send_page("OK", headers={"Set-Cookie": "approved=yes; Path=/; HttpOnly"})
            elif scenario == "simple":
                self.approve("/services")
            else:
                self.approve("/clientarea.php")
            return
        self.send_page("Not Found", 404)


def main():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), BWHAuthHandler)
    server.early_requests = []
    server.requests = Counter()
    server.logins = Counter()
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        args = [sys.argv[1], *sys.argv[2:]]
        if len(args) > 1:
            args.append("-IServerFixturePort")
        proc = subprocess.run([*args, str(server.server_port)], check=False, timeout=150)
        if server.early_requests:
            sys.exit("FAIL service requests before verification: " + repr(server.early_requests))
        if proc.returncode:
            sys.exit(proc.returncode)
        if any(scenario == "unrecognized" for scenario, _ in server.requests):
            sys.exit("FAIL guessed authentication on an unrecognized landing page")
        if any(count > 1 for (scenario, path), count in server.requests.items() if path == "/services"):
            sys.exit("FAIL repeated a services request")
        if any(count > 1 for (scenario, path), count in server.requests.items() if path == "/services/export-keys"):
            sys.exit("FAIL repeated a host export")
        if any(scenario in ("entry-403", "login-form-403", "captcha-403") for scenario, _ in server.logins):
            sys.exit("FAIL submitted credentials to a denied page")
        if any(scenario == "list-403" and path != "/services" for scenario, path in server.requests):
            sys.exit("FAIL followed a denied list request")
        if any(count > 1 for count in server.logins.values()):
            sys.exit("FAIL repeated a password submission")
        print("PASS loopback provider observed zero premature service requests, repeated logins or duplicate exports")
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    main()

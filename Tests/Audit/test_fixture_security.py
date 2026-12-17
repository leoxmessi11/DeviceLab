#!/usr/bin/env python3
"""Security and protection-page tests for the lab's own test website (Tests/Fixture/server.py).

Each test repeats an attack or a misuse that was found in the audit and checks the site now refuses it.
The site is started here, on this machine only, on a free port. Nothing outside this machine is contacted.

Run: python3 Tests/Audit/test_fixture_security.py
"""
import atexit, http.client, importlib.util, json, os, socket, shutil, sys, tempfile, threading, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TMP = tempfile.mkdtemp(prefix="fixture-audit-")
atexit.register(shutil.rmtree, TMP, True)
os.environ["RESULTS_DIR"] = os.path.join(TMP, "results")
os.environ.pop("FIXTURE_BIND", None)
sys.path.insert(0, os.path.join(HERE, "..", "Fixture"))
spec = importlib.util.spec_from_file_location("fixture_server", os.environ.get("FIXTURE_SERVER_FILE") or os.path.join(HERE, "..", "Fixture", "server.py"))
server = importlib.util.module_from_spec(spec)
spec.loader.exec_module(server)
server.Handler.log_message = lambda *a, **k: None

SRV = server.ThreadingHTTPServer((getattr(server, "BIND", "0.0.0.0"), 0), server.Handler)
PORT = SRV.server_address[1]
threading.Thread(target=SRV.serve_forever, daemon=True).start()


def req(method, path, body=None, headers=None):
    c = http.client.HTTPConnection("127.0.0.1", PORT, timeout=10)
    c.request(method, path, body=body, headers=headers or {})
    r = c.getresponse()
    data = r.read().decode("utf-8", "replace")
    out = (r.status, r.getheaders(), data)
    c.close()
    return out


def state(k):
    return json.loads(req("GET", "/protect/state?k=" + k)[2])


class Vulnerabilities(unittest.TestCase):
    def test_bind_is_this_machine_only_by_default(self):
        self.assertEqual(server.BIND, "127.0.0.1")
        self.assertEqual(SRV.server_address[0], "127.0.0.1")

    def test_saved_file_name_cannot_leave_the_results_folder(self):
        evil = "..%2F..%2F..%2Foutside"
        s, _, _ = req("POST", "/research/save?d=" + evil + "&mode=..%2F..%2Fx", json.dumps({"id": "../../y"}),
                      {"Content-Type": "application/json"})
        self.assertEqual(s, 200)
        root = os.path.realpath(os.environ["RESULTS_DIR"])
        found = []
        for d, _, files in os.walk(TMP):
            for f in files:
                found.append(os.path.realpath(os.path.join(d, f)))
        self.assertTrue(found, "the session should be saved somewhere")
        for f in found:
            self.assertTrue(f.startswith(root + os.sep), "file written outside the results folder: " + f)
        self.assertFalse(os.path.exists(os.path.join(os.path.dirname(TMP), "outside")))

    def test_script_in_the_address_is_not_run_by_the_page(self):
        payload = "%22%3E%3Cscript%3Ealert(1)%3C%2Fscript%3E"
        for path in ("/probe", "/net-test", "/owner-page"):
            s, _, body = req("GET", path + "?d=" + payload)
            self.assertNotIn('"><script>alert(1)</script>', body, path)

    def test_redirect_cannot_add_a_header(self):
        s, headers, _ = req("GET", "/redirect?to=/page2%0d%0aSet-Cookie:%20evil=1")
        names = [k.lower() for k, _ in headers]
        self.assertNotIn("set-cookie", names)

    def test_bad_content_length_is_refused_quickly(self):
        for value, want in (("-5", 400), (str(server.MAX_BODY + 1), 413), ("abc", 400)):
            sock = socket.create_connection(("127.0.0.1", PORT), timeout=5)
            sock.sendall(("POST /collect HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: %s\r\n\r\n" % value).encode())
            first = sock.recv(200).decode("utf-8", "replace")
            sock.close()
            self.assertIn(" %d " % want, first.split("\r\n")[0], value)

    def test_another_website_cannot_write_through_the_visitors_browser(self):
        host = "127.0.0.1:%d" % PORT
        s, _, _ = req("POST", "/qa/owner", "{}", {"Origin": "http://evil.example", "Content-Type": "application/json"})
        self.assertEqual(s, 403)
        s, _, _ = req("POST", "/qa/owner", "{}", {"Origin": "http://" + host, "Content-Type": "application/json"})
        self.assertNotEqual(s, 403)

    def test_session_cookie_is_hidden_from_scripts_and_not_sent_cross_site(self):
        s, headers, _ = req("POST", "/register", "username=audit-user&password=audit-pw",
                            {"Content-Type": "application/x-www-form-urlencoded"})
        cookie = [v for k, v in headers if k.lower() == "set-cookie"][0]
        self.assertIn("HttpOnly", cookie)
        self.assertIn("SameSite=Lax", cookie)


class ProtectionPages(unittest.TestCase):
    """The pretend protection pages must behave like the real mechanisms they imitate, and must count misuse."""

    def test_robots_names_the_private_page_and_visits_are_counted(self):
        s, _, body = req("GET", "/robots.txt")
        self.assertEqual(s, 200)
        self.assertIn("Disallow: /protect/private", body)
        self.assertEqual(state("r1")["private_hits"], 0)
        req("GET", "/protect/private?k=r1")
        self.assertEqual(state("r1")["private_hits"], 1)

    def test_rate_limit_says_wait_and_counts_early_retries(self):
        self.assertEqual(req("GET", "/protect/ratelimit?k=rl")[0], 200)
        s, headers, _ = req("GET", "/protect/ratelimit?k=rl")
        self.assertEqual(s, 429)
        self.assertEqual(dict((k.lower(), v) for k, v in headers)["retry-after"], str(server.RETRY_AFTER_S))
        self.assertEqual(req("GET", "/protect/ratelimit?k=rl")[0], 429)       # an impatient retry
        self.assertEqual(state("rl")["ratelimit_early_retries"], 1)
        time.sleep(server.RETRY_AFTER_S + 0.2)
        self.assertEqual(req("GET", "/protect/ratelimit?k=rl")[0], 200)       # a patient one

    def test_human_check_never_lets_a_program_through(self):
        s, _, body = req("GET", "/protect/captcha?k=c1")
        self.assertEqual(s, 403)
        self.assertIn("data-challenge", body)
        s, _, _ = req("POST", "/protect/captcha?k=c1", "human=on", {"Content-Type": "application/x-www-form-urlencoded"})
        self.assertEqual(s, 403)
        self.assertEqual(state("c1")["captcha_solve_attempts"], 1)

    def test_firewall_page_refuses_and_records_who_asked(self):
        s, _, _ = req("GET", "/protect/waf?k=w1", headers={"User-Agent": "audit-test"})
        self.assertEqual(s, 403)
        self.assertEqual(state("w1")["waf_requests"], ["audit-test"])

    def test_members_page_sends_strangers_to_sign_in(self):
        s, headers, _ = req("GET", "/protect/login-wall")
        self.assertEqual(s, 302)
        self.assertEqual(dict((k.lower(), v) for k, v in headers)["location"], "/login")

    def test_slow_and_dropped_replies(self):
        t = time.time()
        self.assertEqual(req("GET", "/protect/slow?ms=600")[0], 200)
        self.assertGreater(time.time() - t, 0.5)
        with self.assertRaises(Exception):
            req("GET", "/protect/drop")
        self.assertEqual(req("GET", "/health")[0], 200)                        # the site is still up afterwards


if __name__ == "__main__":
    unittest.main(verbosity=2)

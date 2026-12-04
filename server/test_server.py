"""End-to-end tests for the KindKeys server.  Run: python -m unittest server/test_server.py -v"""
import json
import os
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import kindkeys_server  # noqa: E402


class ServerFlow(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.srv = kindkeys_server.make_server("127.0.0.1", 0, os.path.join(cls.tmp.name, "t.db"), quiet=True)
        cls.base = f"http://127.0.0.1:{cls.srv.server_address[1]}"
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()
        cls.tmp.cleanup()

    def call(self, method, path, body=None, token=None):
        req = urllib.request.Request(self.base + path, method=method,
                                     data=json.dumps(body).encode() if body is not None else None)
        req.add_header("Content-Type", "application/json")
        if token:
            req.add_header("Authorization", "Bearer " + token)
        try:
            with urllib.request.urlopen(req) as r:
                return r.status, json.loads(r.read() or b"{}")
        except urllib.error.HTTPError as e:
            return e.code, json.loads(e.read() or b"{}")

    def test_full_flow(self):
        s, fam = self.call("POST", "/api/families")
        self.assertEqual(s, 201)
        pk = fam["parent_key"]
        self.assertRegex(fam["pairing_code"], r"^\d{6}$")

        s, _ = self.call("POST", "/api/pair", {"code": "000000x", "device_name": "x"})
        self.assertEqual(s, 404)
        s, dev = self.call("POST", "/api/pair", {"code": fam["pairing_code"], "device_name": "Sam's phone",
                                                 "platform": "android"})
        self.assertEqual(s, 201)
        dt = dev["device_token"]

        s, _ = self.call("POST", "/api/heartbeat", {"status": {"keyboard_selected": True}}, dt)
        self.assertEqual(s, 200)

        alert = {"client_id": "abc-1", "level": "alert", "score": 0.97, "reason": "kys",
                 "message": "just kys already", "app_package": "com.whatsapp", "app_name": "WhatsApp",
                 "recipient": "Jordan", "occurred_at": "2026-12-04T17:00:00Z"}
        s, r1 = self.call("POST", "/api/alerts", alert, dt)
        self.assertEqual(s, 201)
        s, r2 = self.call("POST", "/api/alerts", alert, dt)  # retried upload is de-duplicated
        self.assertTrue(r2["duplicate"])
        self.assertEqual(r1["id"], r2["id"])

        s, _ = self.call("POST", "/api/alerts", {"level": "nope", "message": "x"}, dt)
        self.assertEqual(s, 400)
        s, _ = self.call("POST", "/api/alerts", alert, "dt_wrong")
        self.assertEqual(s, 401)

        s, lst = self.call("GET", "/api/alerts", token=pk)
        self.assertEqual(s, 200)
        self.assertEqual(len(lst["alerts"]), 1)
        a = lst["alerts"][0]
        self.assertEqual((a["recipient"], a["app_name"], a["device_name"], a["message"]),
                         ("Jordan", "WhatsApp", "Sam's phone", "just kys already"))
        s, lst = self.call("GET", f"/api/alerts?after={a['id']}", token=pk)
        self.assertEqual(lst["alerts"], [])

        # another family can't see or delete it
        _, other = self.call("POST", "/api/families")
        s, lst = self.call("GET", "/api/alerts", token=other["parent_key"])
        self.assertEqual(lst["alerts"], [])
        s, _ = self.call("DELETE", f"/api/alerts/{a['id']}", token=other["parent_key"])
        self.assertEqual(s, 404)

        s, info = self.call("GET", "/api/family", token=pk)
        self.assertEqual(info["devices"][0]["status"], {"keyboard_selected": True})

        s, _ = self.call("DELETE", f"/api/alerts/{a['id']}", token=pk)
        self.assertEqual(s, 200)
        s, _ = self.call("DELETE", f"/api/devices/{dev['device_id']}", token=pk)
        self.assertEqual(s, 200)
        s, _ = self.call("POST", "/api/alerts", alert, dt)  # unlinked phone is rejected
        self.assertEqual(s, 401)

    def test_dashboard_served(self):
        with urllib.request.urlopen(self.base + "/") as r:
            self.assertIn(b"KindKeys", r.read())
            self.assertIn("default-src 'self'", r.headers["Content-Security-Policy"])

    def test_pairing_brute_force_is_limited(self):
        codes = [self.call("POST", "/api/pair", {"code": f"99999{i}"})[0] for i in range(12)]
        self.assertIn(429, codes)


if __name__ == "__main__":
    unittest.main()

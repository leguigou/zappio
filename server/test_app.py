#!/usr/bin/env python3
"""Essais du dépôt d'APK : `python3 server/test_app.py`."""
import hashlib
import json
import os
import sys
import tempfile
import threading
import unittest
import urllib.error
import urllib.request

DATA = tempfile.TemporaryDirectory()
os.environ.update(DATA_DIR=DATA.name, ADMIN_TOKEN="essai", APK_PUBLIC="1", APK_KEEP="2",
                  BASE_URL="https://zappio.invalid")
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import app  # noqa: E402


class DepotTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        app.Handler.log_message = lambda *args: None
        cls.server = app.ThreadingHTTPServer(("127.0.0.1", 0), app.Handler)
        cls.base = f"http://127.0.0.1:{cls.server.server_port}"
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()

    def ask(self, path, body=None, method=None, **headers):
        request = urllib.request.Request(self.base + path, data=body, method=method, headers={
            key.replace("_", "-"): value for key, value in headers.items()})
        try:
            with urllib.request.urlopen(request) as answer:
                return answer.status, answer.read()
        except urllib.error.HTTPError as error:
            with error:
                return error.code, error.read()

    def send(self, route, name, version, body, token="essai"):
        return self.ask(f"{route}/upload", body, X_Admin_Token=token, X_Filename=name, X_Version=version)[0]

    def age(self, name, date):
        """Fait comme si cet APK télé avait été envoyé il y a longtemps."""
        os.utime(os.path.join(app.TELE_DIR, name), (date, date))
        meta = app.load_index(app.TELE_INDEX)
        meta[name]["uploadedAt"] = f"200{date}-01-01T00:00:00Z"
        app.save_json(app.TELE_INDEX, meta)

    def latest(self, route):
        status, body = self.ask(f"{route}/latest.json")
        return json.loads(body) if status == 200 else status

    def test_tele_et_telephone_restent_separes(self):
        # Un APK copié à la main se télécharge, sans être annoncé.
        os.makedirs(app.TELE_DIR)
        manual = os.path.join(app.TELE_DIR, "a-la-main.apk")
        with open(manual, "wb") as f:
            f.write(b"main")
        os.utime(manual, (1, 1))
        self.assertEqual(self.ask("/tele/latest.apk"), (200, b"main"))
        self.assertEqual(self.latest("/tele"), 404)
        self.assertEqual(self.ask("/tele/latest.json", method="HEAD")[0], 404)

        self.assertEqual(self.send("/apk", "zappio-1.apk", "1.0.0 (10)", b"telephone"), 201)
        self.assertEqual(self.send("/tele", "zappio-tele-1.apk", "1.0.0 (10)", b"tele"), 201)
        tele, phone = self.latest("/tele"), self.latest("/apk")
        self.assertEqual(tele["versionCode"], 10)
        self.assertEqual(tele["versionName"], "1.0.0")
        self.assertEqual(tele["size"], 4)
        self.assertEqual(tele["sha256"], hashlib.sha256(b"tele").hexdigest())
        self.assertEqual(tele["apkUrl"], "https://zappio.invalid/tele/latest.apk")
        self.assertEqual(phone["sha256"], hashlib.sha256(b"telephone").hexdigest())
        self.assertEqual(phone["apkUrl"], "https://zappio.invalid/apk/latest.apk")
        self.assertEqual(self.ask("/tele/latest.apk"), (200, b"tele"))
        self.assertEqual(self.ask("/apk/latest.apk"), (200, b"telephone"))
        self.assertEqual(self.ask("/tele/latest.json", method="HEAD")[0], 200)
        self.assertNotIn(b"tele-1", self.ask("/apk/index.json")[1])

        # Sans le bon jeton, rien n'entre.
        self.assertEqual(self.send("/tele", "faux.apk", "9 (99)", b"faux", token="non"), 403)
        self.assertEqual(self.latest("/tele")["versionCode"], 10)

        # Seuls les deux derniers envois restent, et ce qui a été copié à la main.
        for number in (2, 3):
            self.age(f"zappio-tele-{number - 1}.apk", number)
            self.assertEqual(
                self.send("/tele", f"zappio-tele-{number}.apk", f"1.0.{number} (1{number})", b"x" * number), 201)
        self.assertEqual(self.latest("/tele")["versionCode"], 13)
        self.assertEqual(sorted(os.listdir(app.TELE_DIR)),
                         ["a-la-main.apk", "zappio-tele-2.apk", "zappio-tele-3.apk"])

        # Remplacé à la main sous le même nom : plus d'annonce trompeuse.
        with open(os.path.join(app.TELE_DIR, "zappio-tele-3.apk"), "wb") as f:
            f.write(b"autre chose")
        self.assertEqual(self.latest("/tele"), 404)


    def sync(self, path, body=None, token="", method=None):
        status, answer = self.ask(
            f"/sync/{path}", None if body is None else json.dumps(body).encode(), method, X_Sync_Token=token)
        return status, json.loads(answer)

    def pair(self):
        """Une télé et un téléphone reliés : (lien, jeton télé, jeton téléphone, code)."""
        app.SYNC_TRIES.clear()
        status, tv = self.sync("start", {"key": "k" * 43})
        self.assertEqual(status, 201)
        self.assertRegex(tv["code"], r"^\d{6}$")
        self.assertEqual(self.sync(tv["id"], token=tv["token"])[0], 202)
        status, phone = self.sync("claim", {"code": tv["code"]})
        self.assertEqual((status, phone["id"], phone["key"]), (200, tv["id"], "k" * 43))
        return tv["id"], tv["token"], phone["token"], tv["code"]

    def test_lien_du_code_aux_donnees(self):
        link, tv, phone, code = self.pair()
        # Le code ne sert qu'une fois.
        self.assertEqual(self.sync("claim", {"code": code})[0], 404)
        self.assertEqual(self.sync(link, token=tv), (200, {"version": 0, "data": None, "back": 0}))
        self.assertEqual(self.sync(link, {"data": "secret"}, phone), (200, {"version": 1, "back": 0}))
        self.assertEqual(self.sync(f"{link}?since=0", token=tv)[1], {"version": 1, "data": "secret", "back": 0})
        self.assertEqual(self.sync(f"{link}?since=1", token=tv)[1], {"version": 1, "data": None, "back": 0})
        # Dans l'autre sens, sans toucher à ce que le téléphone a envoyé.
        self.assertEqual(self.sync(link, token=phone), (200, {"version": 0, "data": None}))
        self.assertEqual(self.sync(link, {"data": "retour"}, tv), (200, {"version": 1}))
        self.assertEqual(self.sync(f"{link}?since=0", token=phone)[1], {"version": 1, "data": "retour"})
        self.assertEqual(self.sync(f"{link}?since=1", token=phone)[1], {"version": 1, "data": None})
        self.assertEqual(self.sync(link, token=tv)[1], {"version": 1, "data": "secret", "back": 1})
        # Rien sans jeton.
        for token in ("", "faux"):
            self.assertEqual(self.sync(link, token=token)[0], 404)
            self.assertEqual(self.sync(link, {"data": "x"}, token)[0], 404)
        self.assertEqual(self.sync(link, method="DELETE")[0], 404)
        # Aucun jeton n'est gardé en clair.
        with open(app.sync_path(link), encoding="utf-8") as f:
            stored = f.read()
        self.assertNotIn(tv, stored)
        self.assertNotIn(phone, stored)
        self.assertEqual(self.sync(link, token=phone, method="DELETE")[0], 200)
        self.assertEqual(self.sync(link, token=tv)[0], 404)
        self.assertEqual(self.sync(link, {"data": "x"}, phone)[0], 404)

    def test_lien_limites(self):
        app.SYNC_TRIES.clear()
        for key in (None, "court", "k" * 44, "../" + "k" * 40):
            self.assertEqual(self.sync("start", {"key": key})[0], 400)
        self.assertEqual(self.sync("..%2Fapk", token="x")[0], 404)
        _, tv = self.sync("start", {"key": "k" * 43})
        # Périmé.
        app.SYNC_CODES[tv["code"]]["expires"] = 0
        self.assertEqual(self.sync(tv["id"], token=tv["token"])[0], 404)
        self.assertEqual(self.sync("claim", {"code": tv["code"]})[0], 404)
        # Deviner est vite bloqué, même avec le bon code ensuite.
        _, tv = self.sync("start", {"key": "k" * 43})
        wrong = "000000" if tv["code"] != "000000" else "000001"
        found = [self.sync("claim", {"code": wrong})[0] for _ in range(app.LOGIN_MAX_TRIES)]
        self.assertEqual(found[-1], 429)
        self.assertEqual(self.sync("claim", {"code": tv["code"]})[0], 429)
        # Un lien abandonné est oublié, un lien relevé est gardé.
        link, token, phone, _ = self.pair()
        os.utime(app.sync_path(link), (1, 1))
        self.assertEqual(self.sync(link, token=token)[0], 200)
        with app.LOCK:
            app.sync_expire()
        self.assertTrue(os.path.exists(app.sync_path(link)))
        os.utime(app.sync_path(link), (1, 1))
        with app.LOCK:
            app.sync_expire()
        self.assertFalse(os.path.exists(app.sync_path(link)))

    def test_qr_code(self):
        status, body = self.ask("/connexion")
        self.assertEqual(status, 200)
        self.assertIn(b"zappio://connexion", body)
        target = json.loads(self.ask("/.well-known/assetlinks.json")[1])[0]["target"]
        self.assertEqual(target["package_name"], "fr.zappio.zappio")
        self.assertRegex(target["sha256_cert_fingerprints"][0], r"^([0-9A-F]{2}:){31}[0-9A-F]{2}$")


if __name__ == "__main__":
    unittest.main()

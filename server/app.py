#!/usr/bin/env python3
"""Scolévia — landing page + dépôt d'APK.

Un seul service (une image, un conteneur) qui sert deux choses :

1. La page publique
     GET  /              → site/index.html (statique, depuis l'image)
     GET  /<fichier>     → autres fichiers de site/ (icône, captures, css…)

2. Le dépôt d'APK
     GET  /apk/          → index HTML, du plus récent au plus ancien
     GET  /apk/index.json→ la même liste en JSON
     GET  /apk/<fichier> → téléchargement
     GET  /apk/latest.json → dernière version (PUBLIC, pour l'auto-update)
     GET  /apk/latest.apk  → dernier APK (PUBLIC)
     POST /apk/upload    → dépôt (corps = fichier brut), en-tête X-Admin-Token

3. La version télé, à part (PUBLIC)
     GET  /tele/         → liste HTML
     GET  /tele/latest.json, /tele/latest.apk → pour l'auto-update des télés
     POST /tele/upload   → dépôt, comme /apk/upload

4. Le lien entre un téléphone et une télé
     POST   /sync/start  → la télé reçoit un code à 6 chiffres et un jeton
     POST   /sync/claim  → le téléphone échange le code contre son jeton
     POST   /sync/<id>   → chacun envoie ses données à l'autre, déjà chiffrées
     GET    /sync/<id>   → chacun relève celles de l'autre
     DELETE /sync/<id>   → l'un ou l'autre rompt le lien
     GET    /connexion   → page du QR code, si Zappio ne s'est pas ouvert seul
     GET    /.well-known/assetlinks.json → autorise Zappio à ouvrir ce QR code

Les données sont chiffrées pour la télé : le serveur ne garde que du texte
illisible, et l'empreinte des jetons plutôt que les jetons.

Le dépôt est protégé par un code saisi une fois (cookie signé HMAC, 30 jours).
Sans APK_CODE configuré, le dépôt répond 503 « non configuré » (fail-closed),
sauf si APK_PUBLIC=1 : le dépôt est alors ouvert à tous, sans code.

Seuls les APK_KEEP derniers APK sont conservés (0 = tout garder) ; le fichier
servi par latest.apk n'est jamais supprimé.

Aucune dépendance externe : uniquement la bibliothèque standard.
"""
import hashlib
import hmac
import html
import json
import mimetypes
import os
import re
import secrets
import shutil
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote

APP_NAME = os.environ.get("APP_NAME", "Zappio")
DATA_DIR = os.environ.get("DATA_DIR", "/data")
PORT = int(os.environ.get("PORT", "8080"))
SITE_DIR = os.environ.get("SITE_DIR", "/site")
# Adresse publique : à définir dans l'environnement ; à défaut, déduite de la
# requête reçue (en-têtes du reverse proxy). Aucun domaine réel dans le code.
BASE_URL = os.environ.get("BASE_URL", "").rstrip("/")
ADMIN_TOKEN = os.environ.get("ADMIN_TOKEN", "")
APK_CODE = os.environ.get("APK_CODE", "")
# Dépôt ouvert à tous (pas de code à saisir). À activer explicitement : sans ça,
# l'absence d'APK_CODE laisse le dépôt fermé (fail-closed).
APK_PUBLIC = os.environ.get("APK_PUBLIC", "").strip().lower() in ("1", "true", "yes", "oui")
# Nombre d'APK conservés (0 = pas de limite). Le dernier servi reste toujours.
APK_KEEP = int(os.environ.get("APK_KEEP", "0") or 0)

APK_DIR = os.path.join(DATA_DIR, "apk")
APK_INDEX = os.path.join(DATA_DIR, "apk.json")
APK_BASE_URL = os.environ.get("APK_BASE_URL", "").rstrip("/")
COOKIE_NAME = re.sub(r"[^a-z0-9]", "", os.environ.get("APK_COOKIE", "zappio").lower()) or "apk"
COOKIE_DAYS = 30
# Verrou anti-force brute : sans lui un code court se devine en quelques
# milliers d'essais. Fenêtre glissante par adresse IP réelle.
LOGIN_MAX_TRIES = 10
LOGIN_WINDOW_S = 900
LOGIN_TRIES = {}
MAX_APK_BYTES = 200 * 1024 * 1024

SYNC_DIR = os.path.join(DATA_DIR, "sync")
SYNC_CODE_S = 600
SYNC_MAX_BYTES = 1024 * 1024
SYNC_MAX_LINKS = 500
# Un lien que ni la télé ni le téléphone n'utilisent plus est oublié.
SYNC_KEEP_S = 180 * 86400
# Codes en attente, en mémoire : un redémarrage oblige à en demander un autre.
SYNC_CODES = {}
SYNC_TRIES = {}
SYNC_ID = re.compile(r"[0-9a-f]{32}")
SYNC_KEY = re.compile(r"[A-Za-z0-9_-]{43}")
# Application autorisée à ouvrir /connexion : son nom et sa signature.
ANDROID_PACKAGE = "fr.zappio.zappio"
ANDROID_CERT = "b86a8bb7cb2bcf6cfc657d1f929c2b95b2d67f77211de6fdee821a5d1adef7f1"
# Extensions servies depuis site/ (tout le reste est 404 : pas de .py, .env…).
SITE_TYPES = {
    ".html": "text/html; charset=utf-8",
    ".css": "text/css; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".json": "application/json; charset=utf-8",
    ".txt": "text/plain; charset=utf-8",
    ".xml": "application/xml; charset=utf-8",
    ".svg": "image/svg+xml",
    ".png": "image/png",
    ".jpg": "image/jpeg",
    ".jpeg": "image/jpeg",
    ".webp": "image/webp",
    ".gif": "image/gif",
    ".ico": "image/x-icon",
    ".woff2": "font/woff2",
    ".woff": "font/woff",
    ".ttf": "font/ttf",
    ".otf": "font/otf",
    ".webmanifest": "application/manifest+json",
    ".m3u": "audio/x-mpegurl; charset=utf-8",
    ".m3u8": "application/vnd.apple.mpegurl",
}

# Playlists déposées dans le volume (DATA_DIR/source), servies publiquement
# sous /source/. Uniquement depuis le volume : pas de rebuild pour les
# remplacer, et aucune lecture possible en dehors de ce dossier.
SOURCE_DIR = os.path.join(DATA_DIR, "source")
# Version « télé » (Chromecast / Android TV) : APK 32 bits avec lanceur leanback,
# déposé dans le volume. Servi à part : le dépôt /apk et latest.apk ne
# concernent que l'APK des téléphones.
TELE_DIR = os.path.join(DATA_DIR, "tele")
# Version et empreinte des APK télé reçus par /tele/upload.
TELE_INDEX = os.path.join(DATA_DIR, "tele.json")
SOURCE_TYPES = {
    ".m3u": "audio/x-mpegurl; charset=utf-8",
    ".m3u8": "application/vnd.apple.mpegurl",
    ".txt": "text/plain; charset=utf-8",
    ".json": "application/json; charset=utf-8",
}

LOCK = threading.Lock()


def request_origin(handler):
    """« https://hôte » de la requête, tel que vu par le reverse proxy."""
    proto = (handler.headers.get("X-Forwarded-Proto") or "https").split(",")[0].strip() or "https"
    host = (handler.headers.get("X-Forwarded-Host") or handler.headers.get("Host") or "").split(",")[0].strip()
    return f"{proto}://{host}" if host else ""


def apk_base(handler):
    return APK_BASE_URL or BASE_URL or request_origin(handler)


def now():
    return datetime.now(timezone.utc).replace(microsecond=0)


def iso(dt):
    return dt.strftime("%Y-%m-%dT%H:%M:%SZ")


def save_json(path, data):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)
    os.replace(tmp, path)


# ---------------------------------------------------------------- dépôt d'APK

def load_apks():
    try:
        with open(APK_INDEX, encoding="utf-8") as f:
            meta = json.load(f)
    except (OSError, ValueError):
        meta = {}
    # Le disque fait foi : un fichier déposé à la main apparaît aussi.
    if os.path.isdir(APK_DIR):
        for name in os.listdir(APK_DIR):
            full = os.path.join(APK_DIR, name)
            if not os.path.isfile(full) or name.startswith(".") or name in meta:
                continue
            st = os.stat(full)
            meta[name] = {
                "file": name,
                "project": APP_NAME,
                "version": "",
                "size": st.st_size,
                "uploadedAt": iso(datetime.fromtimestamp(st.st_mtime, timezone.utc)),
                "sha256": "",
                "note": "",
            }
    items = [v for v in meta.values() if os.path.isfile(os.path.join(APK_DIR, v.get("file", "")))]
    items.sort(key=lambda x: (x.get("uploadedAt", ""), x.get("file", "")), reverse=True)
    return items


def human(size):
    value = float(size)
    for unit in ("o", "Ko", "Mo"):
        if value < 1024:
            text = f"{value:.0f} {unit}" if unit == "o" else f"{value:.1f} {unit}"
            return text.replace(".", ",")
        value /= 1024.0
    return f"{value:.1f} Go".replace(".", ",")


MONTHS = ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."]

STYLE = """
*{box-sizing:border-box}
body{margin:0;min-height:100vh;padding:20px;display:flex;align-items:center;justify-content:center;
     background:radial-gradient(1200px 600px at 50% -10%,#182034 0%,#0b0d12 55%);color:#e8ebf2;
     font:15px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif}
.card{width:100%;max-width:560px;background:rgba(20,24,33,.92);border:1px solid #222836;
      border-radius:24px;padding:28px 24px;box-shadow:0 24px 70px rgba(0,0,0,.5)}
.brand{display:inline-flex;align-items:center;gap:8px;font-size:11px;letter-spacing:.1em;
       text-transform:uppercase;color:#8b93a6;margin-bottom:14px}
.dot{width:8px;height:8px;border-radius:50%;background:linear-gradient(135deg,#6d8bff,#9d6bff)}
h1{margin:0 0 6px;font-size:22px;letter-spacing:-.01em}
.sub{margin:0 0 22px;color:#8b93a6;font-size:14px}
input{width:100%;padding:15px 18px;border-radius:16px;border:1px solid #2a3143;background:#0e1219;
      color:#fff;font-size:16px;outline:none;transition:border-color .15s,box-shadow .15s}
input:focus{border-color:#5b7cff;box-shadow:0 0 0 3px rgba(91,124,255,.16)}
.pill{display:inline-flex;align-items:center;justify-content:center;gap:8px;border:0;cursor:pointer;
      border-radius:999px;padding:14px 24px;font-size:15px;font-weight:600;color:#fff;text-decoration:none;
      background:linear-gradient(135deg,#5b7cff,#8a5cff);transition:transform .12s,filter .12s;
      font-family:inherit;white-space:nowrap}
.pill:hover{filter:brightness(1.09)} .pill:active{transform:scale(.98)}
.pill.full{width:100%;margin-top:12px}
.list{margin:0;padding:0;list-style:none}
.item{display:flex;align-items:center;gap:16px;padding:18px 0;border-top:1px solid #1f2532}
.item:first-child{border-top:0;padding-top:4px}
.ver{font-size:21px;font-weight:700;letter-spacing:-.02em;line-height:1.2}
.ver span{font-size:12px;font-weight:500;color:#7c8598;margin-left:8px;letter-spacing:0}
.file{font-size:13px;color:#9aa3b5;word-break:break-all;margin-top:3px}
.meta{font-size:12px;color:#6f7889;margin-top:3px}
.note{font-size:12px;color:#5f6779;margin-top:7px;font-style:italic}
.err{margin:14px 0 0;color:#ff7b8a;font-size:13px;min-height:18px}
.foot{margin-top:22px;padding-top:16px;border-top:1px solid #1f2532;display:flex;justify-content:space-between;
      font-size:12px;color:#5f6779}
.foot a{color:#6f7889;text-decoration:none} .foot a:hover{color:#9aa3b5}
.empty{text-align:center;color:#7c8598;padding:26px 0}
@media(max-width:520px){
  .card{padding:22px 18px;border-radius:20px}
  .item{flex-direction:column;align-items:stretch;gap:12px}
  .dl .pill{width:100%}
}
"""


def page(body, title=None):
    title = title or f"Dépôt d'APK — {APP_NAME}"
    return f"""<!doctype html>
<html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="theme-color" content="#0b0d12">
<meta name="robots" content="noindex">
<title>{html.escape(title)}</title>
<style>{STYLE}</style></head>
<body><div class="card">{body}</div></body></html>"""


def brand():
    return f'<div class="brand"><span class="dot"></span>{html.escape(APP_NAME)}</div>'


def fr_when(iso_str):
    try:
        moment = datetime.strptime(iso_str, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=timezone.utc)
        local = moment.astimezone()
        return f"{local.day} {MONTHS[local.month - 1]} {local.year} à {local:%H:%M}"
    except (TypeError, ValueError):
        return iso_str or ""


def split_version(raw):
    match = re.match(r"\s*([\w.\-+]+)\s*\((\d+)\)", raw or "")
    if match:
        return match.group(1), match.group(2)
    return (raw or "").strip(), ""


def latest_apk():
    """Dernier APK publié : le plus grand versionCode, à égalité le plus récent."""
    best = None
    for item in load_apks():  # déjà trié du plus récent au plus ancien
        name, code = split_version(item.get("version", ""))
        if not code.isdigit():
            continue
        if best is None or int(code) > best[0]:
            best = (int(code), name, item)
    return best


def latest_tele():
    """APK télé le plus récent déposé dans TELE_DIR (sinon chaîne vide)."""
    if not os.path.isdir(TELE_DIR):
        return ""
    files = [f for f in os.listdir(TELE_DIR)
             if f.lower().endswith(".apk") and not f.startswith(".")
             and os.path.isfile(os.path.join(TELE_DIR, f))]
    if not files:
        return ""
    files.sort(key=lambda f: os.stat(os.path.join(TELE_DIR, f)).st_mtime, reverse=True)
    return os.path.join(TELE_DIR, files[0])


def load_index(path):
    try:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def tele_release():
    """(versionCode, version, fiche) de ce que sert /tele/latest.apk, ou None.

    Un APK copié à la main n'a pas de fiche : il se télécharge, mais on ne
    l'annonce pas, faute de connaître sa version et son empreinte.
    """
    full = latest_tele()
    item = load_index(TELE_INDEX).get(os.path.basename(full)) if full else None
    if not item or item.get("size") != os.path.getsize(full):
        return None
    name, code = split_version(item.get("version", ""))
    return (int(code), name, item) if code.isdigit() else None


def prune_tele():
    """Garde les APK_KEEP derniers APK télé envoyés ; ceux copiés à la main restent."""
    if APK_KEEP <= 0:
        return
    with LOCK:
        meta = load_index(TELE_INDEX)
        served = os.path.basename(latest_tele())
        names = sorted(meta, key=lambda n: meta[n].get("uploadedAt", ""), reverse=True)
        for name in names[APK_KEEP:]:
            if name == served:
                continue
            try:
                os.unlink(os.path.join(TELE_DIR, name))
            except FileNotFoundError:
                pass
            except OSError:
                continue
            del meta[name]
        if len(meta) != len(names):
            save_json(TELE_INDEX, meta)


def prune_apks():
    """Ne garde que les APK_KEEP plus récents ; jamais celui de latest.apk."""
    if APK_KEEP <= 0 or not os.path.isdir(APK_DIR):
        return
    items = load_apks()
    if len(items) <= APK_KEEP:
        return
    best = latest_apk()
    protected = best[2].get("file") if best else None
    removed = []
    for it in items[APK_KEEP:]:
        name = it.get("file", "")
        if not name or name == protected:
            continue
        try:
            os.unlink(os.path.join(APK_DIR, name))
            removed.append(name)
        except OSError:
            pass
    if not removed:
        return
    with LOCK:
        try:
            with open(APK_INDEX, encoding="utf-8") as f:
                meta = json.load(f)
        except (OSError, ValueError):
            meta = {}
        for name in removed:
            meta.pop(name, None)
        save_json(APK_INDEX, meta)
    print(f"{len(removed)} ancien(s) APK supprime(s), {APK_KEEP} conserve(s)", flush=True)


def token_hash(token):
    return hashlib.sha256(token.encode()).hexdigest()


def sync_path(link):
    return os.path.join(SYNC_DIR, f"{link}.json")


def sync_allowed(bucket, most):
    """Compte un essai. Faux s'il y en a eu trop dans la fenêtre."""
    with LOCK:
        limit = time.time() - LOGIN_WINDOW_S
        for key in [k for k, dates in SYNC_TRIES.items() if dates[-1] < limit]:
            del SYNC_TRIES[key]
        dates = [d for d in SYNC_TRIES.get(bucket, []) if d >= limit]
        if len(dates) >= most:
            return False
        SYNC_TRIES[bucket] = dates + [time.time()]
        return True


def sync_expire():
    """Oublie les codes périmés et les liens abandonnés. À appeler sous LOCK."""
    for code in [c for c, p in SYNC_CODES.items() if p["expires"] < time.time()]:
        del SYNC_CODES[code]
    links = []
    for name in os.listdir(SYNC_DIR) if os.path.isdir(SYNC_DIR) else []:
        full = os.path.join(SYNC_DIR, name)
        if name.endswith(".json") and time.time() - os.path.getmtime(full) > SYNC_KEEP_S:
            os.unlink(full)
        elif name.endswith(".json"):
            links.append(name)
    return len(links)


def render_connect():
    """Ce que montre le QR code quand Android ouvre le navigateur."""
    return page(f"""<main style="max-width:26rem;margin:12vh auto;padding:0 1.2rem;text-align:center">
<h1>Connecter la télé</h1>
<p>Ouvre {html.escape(APP_NAME)} sur ce téléphone pour terminer.</p>
<p><a id="open" href="zappio://connexion" style="display:inline-block;padding:.9rem 1.4rem;border-radius:1rem;
background:#dafc12;color:#060607;font-weight:700;text-decoration:none">Ouvrir {html.escape(APP_NAME)}</a></p>
<p>Rien ne s'ouvre ? Dans {html.escape(APP_NAME)}, va dans Réglages, puis « Connecter une télé »,
et tape le code affiché par la télé.</p>
<p><a href="/apk/latest.apk">Installer {html.escape(APP_NAME)}</a></p></main>
<script>document.getElementById("open").href = "zappio://connexion" + location.hash;</script>""", "Connecter la télé")


def render_login(error=""):
    return page(f"""{brand()}
<h1>Dépôt d'APK</h1>
<p class="sub">Entre le code d'accès pour voir les versions disponibles.</p>
<form method="post" action="/apk/login">
  <input name="code" type="password" inputmode="text" placeholder="Code d'accès"
         autofocus autocomplete="current-password" autocapitalize="off" spellcheck="false">
  <button class="pill full" type="submit">Entrer</button>
</form>
<p class="err">{html.escape(error)}</p>
<div class="foot"><a href="/">← {html.escape(APP_NAME)}</a><span></span></div>""")


def render_index(items):
    rows = []
    for it in items:
        name = it.get("file", "")
        version, build = split_version(it.get("version"))
        ver_html = f"v{html.escape(version)}" if version else "version inconnue"
        if build:
            ver_html += f"<span>· build {html.escape(build)}</span>"
        note = it.get("note") or ""
        note_html = f'<div class="note">{html.escape(note)}</div>' if note else ""
        rows.append(f"""<li class="item">
      <div style="flex:1;min-width:0">
        <div class="ver">{ver_html}</div>
        <div class="file">{html.escape(name)}</div>
        <div class="meta">{human(it.get("size", 0))} · {html.escape(fr_when(it.get("uploadedAt", "")))}</div>
        {note_html}
      </div>
      <div class="dl"><a class="pill" href="/apk/{html.escape(name)}">Télécharger</a></div>
    </li>""")
    body = rows and f'<ul class="list">{"".join(rows)}</ul>' or '<p class="empty">Aucun APK pour le moment.</p>'
    count = f"{len(items)} version" + ("s" if len(items) > 1 else "")
    exit_link = "" if APK_PUBLIC else '<a href="/apk/logout">Se déconnecter</a>'
    return page(f"""{brand()}
<h1>Dépôt d'APK</h1>
<p class="sub">{count} — la plus récente en premier</p>
{body}
<div class="foot"><a href="/">← {html.escape(APP_NAME)}</a>{exit_link}</div>""")


def safe_name(raw):
    name = unquote(raw or "").strip().replace("\\", "/").split("/")[-1]
    name = re.sub(r"[^A-Za-z0-9._-]", "_", name)
    if not name or name.startswith("."):
        return ""
    return name[:120]


class Handler(BaseHTTPRequestHandler):
    server_version = "ApkHub/1.0"

    def client_ip(self):
        """IP réelle du client derrière Traefik.

        Traefik *ajoute* l'adresse du pair à la fin de X-Forwarded-For. Prendre
        la dernière entrée empêche un client de contourner le verrou anti-force
        brute en envoyant lui-même un en-tête falsifié.
        """
        forwarded = self.headers.get("X-Forwarded-For", "")
        if forwarded:
            return forwarded.split(",")[-1].strip()
        return self.client_address[0]

    def log_message(self, format, *args):
        print(f"{iso(now())} {self.client_ip()} {format % args}", flush=True)

    def reply(self, code, payload, headers=None):
        body = json.dumps(payload, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def reply_html(self, code, text, headers=None):
        body = text.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(body)

    def send_apk(self, full, filename):
        size = os.path.getsize(full)
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.android.package-archive")
        self.send_header("Content-Length", str(size))
        self.send_header("Content-Disposition", f'attachment; filename="{filename}"')
        self.end_headers()
        with open(full, "rb") as f:
            shutil.copyfileobj(f, self.wfile, 64 * 1024)
        self.log_message("apk servi: %s (%d o)", filename, size)

    # ------------------------------------------------------ accès par code
    def make_cookie(self):
        expires = int(time.time()) + COOKIE_DAYS * 86400
        signature = hmac.new(ADMIN_TOKEN.encode(), f"{expires}".encode(), hashlib.sha256).hexdigest()[:32]
        return f"{expires}.{signature}"

    def cookie_valid(self, value):
        try:
            expires, signature = value.split(".", 1)
            if int(expires) < time.time():
                return False
        except (ValueError, AttributeError):
            return False
        expected = hmac.new(ADMIN_TOKEN.encode(), expires.encode(), hashlib.sha256).hexdigest()[:32]
        return hmac.compare_digest(signature, expected)

    def apk_authorized(self):
        # Dépôt public : ouvert sans code (choix explicite via APK_PUBLIC).
        if APK_PUBLIC:
            return True
        # Fail-closed : sans code configuré, rien ne s'ouvre. Sans cette garde,
        # une requête « ?code= » vide validerait une comparaison vide/vide.
        if not APK_CODE:
            return False
        # 1) le code passé en query (pratique pour un script)
        query = parse_qs(self.path.split("?", 1)[1]) if "?" in self.path else {}
        if query.get("code") and hmac.compare_digest(query["code"][0], APK_CODE):
            return True
        # 2) le cookie déposé par la page de connexion
        for part in (self.headers.get("Cookie") or "").split(";"):
            key, _, value = part.strip().partition("=")
            if key == COOKIE_NAME and self.cookie_valid(value):
                return True
        return False

    def require_apk_auth(self):
        if self.apk_authorized():
            return True
        if not APK_CODE:
            self.reply_html(503, render_login("Dépôt non configuré sur le serveur."))
            return False
        self.reply_html(200, render_login(""))
        return False

    # ------------------------------------------------------------ site web
    def serve_site(self, path):
        """Sert un fichier de site/ (index.html par défaut), en restant dedans."""
        rel = unquote(path or "/").lstrip("/")
        if not rel or rel.endswith("/"):
            rel += "index.html"
        if ".." in rel.split("/"):
            self.reply_html(404, PLACEHOLDER)
            return
        ext = os.path.splitext(rel)[1].lower()
        full = os.path.normpath(os.path.join(SITE_DIR, rel))
        root = os.path.normpath(SITE_DIR)
        if not full.startswith(root + os.sep) or ext not in SITE_TYPES or not os.path.isfile(full):
            self.serve_not_found()
            return
        with open(full, "rb") as f:
            body = f.read()
        self.send_response(200)
        self.send_header("Content-Type", SITE_TYPES[ext])
        self.send_header("Content-Length", str(len(body)))
        # Le HTML n'est jamais mis en cache (une correction doit être immédiate) ;
        # les images/fontes oui, longtemps.
        cache = "no-cache" if ext in (".html", ".json", ".webmanifest") else "public, max-age=604800"
        self.send_header("Cache-Control", cache)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def serve_source(self, path):
        """Sert DATA_DIR/source/<fichier> ; /source/ en liste le contenu."""
        rel = unquote(path[len("/source/"):]).strip("/") if path.startswith("/source/") else ""
        if not rel:
            items = []
            if os.path.isdir(SOURCE_DIR):
                for name in sorted(os.listdir(SOURCE_DIR)):
                    full = os.path.join(SOURCE_DIR, name)
                    if (name.startswith(".") or not os.path.isfile(full)
                            or os.path.splitext(name)[1].lower() not in SOURCE_TYPES):
                        continue
                    items.append((name, os.path.getsize(full)))
            rows = "".join(
                f'<li><a href="/source/{html.escape(n)}">{html.escape(n)}</a>'
                f" <small>{human(s)}</small></li>" for n, s in items)
            body = ("<!DOCTYPE html><html lang='fr'><meta charset='utf-8'>"
                    "<title>Sources Zappio</title><h1>Sources Zappio</h1>"
                    f"<ul>{rows or '<li>aucune playlist</li>'}</ul>")
            self.reply_html(200, body)
            return
        if ".." in rel.split("/"):
            self.reply_html(404, PLACEHOLDER)
            return
        ext = os.path.splitext(rel)[1].lower()
        full = os.path.normpath(os.path.join(SOURCE_DIR, rel))
        root = os.path.normpath(SOURCE_DIR)
        if (not full.startswith(root + os.sep) or ext not in SOURCE_TYPES
                or not os.path.isfile(full)):
            self.serve_not_found()
            return
        with open(full, "rb") as f:
            body = f.read()
        self.send_response(200)
        self.send_header("Content-Type", SOURCE_TYPES[ext])
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-cache")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def serve_tele(self, path):
        """APK « télé » : /tele/ (liste) et /tele/<fichier>.apk."""
        rel = unquote(path[len("/tele/"):]).strip("/") if path.startswith("/tele/") else ""
        if not rel:
            items = []
            if os.path.isdir(TELE_DIR):
                for name in sorted(os.listdir(TELE_DIR)):
                    full = os.path.join(TELE_DIR, name)
                    if (name.startswith(".") or not name.lower().endswith(".apk")
                            or not os.path.isfile(full)):
                        continue
                    items.append((name, os.path.getsize(full)))
            rows = "".join(
                f'<li><a href="/tele/{html.escape(n)}">{html.escape(n)}</a>'
                f" <small>{human(s)}</small></li>" for n, s in items)
            body = ("<!DOCTYPE html><html lang='fr'><meta charset='utf-8'>"
                    "<title>Zappio — version télé</title><h1>Zappio — version télé</h1>"
                    "<p>APK 32 bits (armeabi-v7a) avec lanceur Android TV / Chromecast.</p>"
                    "<p><a href=\"/tele/latest.apk\">Télécharger la dernière version</a></p>"
                    f"<ul>{rows or '<li>aucun APK télé</li>'}</ul>")
            self.reply_html(200, body)
            return
        if ".." in rel.split("/") or not rel.lower().endswith(".apk"):
            self.serve_not_found()
            return
        full = os.path.normpath(os.path.join(TELE_DIR, rel))
        root = os.path.normpath(TELE_DIR)
        if not full.startswith(root + os.sep) or not os.path.isfile(full):
            self.serve_not_found()
            return
        self.send_apk(full, os.path.basename(full))

    def serve_not_found(self):
        index = os.path.join(SITE_DIR, "index.html")
        if os.path.isfile(index):
            self.reply_html(404, PLACEHOLDER)
        else:
            self.reply_html(404, PLACEHOLDER)

    # -------------------------------------------------------------------- GET
    def do_GET(self):
        raw_path, _, query = self.path.partition("?")
        path = raw_path.rstrip("/")

        # URL canonique : sans le slash final, les liens relatifs d'un
        # navigateur repartent de la racine du domaine (404 sur l'APK).
        if raw_path == "/apk":
            suffix = f"?{query}" if query else ""
            self.reply_html(308, "", {"Location": f"/apk/{suffix}"})
            return

        if path == "/health":
            self.reply(200, {"status": "ok"})
            return

        if path == "/apk/logout":
            self.reply_html(303, "", {
                "Location": "/apk/",
                "Set-Cookie": f"{COOKIE_NAME}=; Path=/apk; Max-Age=0; HttpOnly; Secure; SameSite=Lax",
            })
            return

        # --- Mise à jour depuis l'appli : PUBLIC (sans code), et uniquement la
        # dernière version. La liste complète et les anciens APK restent protégés.
        if path == "/apk/latest.json":
            best = latest_apk()
            if best is None:
                self.reply(404, {"error": "aucun APK versionne"})
                return
            code, name, item = best
            self.reply(200, {
                "versionCode": code,
                "versionName": name,
                "file": item.get("file"),
                "size": item.get("size"),
                "sha256": item.get("sha256", ""),
                "uploadedAt": item.get("uploadedAt", ""),
                "note": item.get("note", ""),
                "apkUrl": f"{apk_base(self)}/apk/latest.apk",
            })
            return

        if path == "/apk/latest.apk":
            best = latest_apk()
            full = os.path.join(APK_DIR, best[2]["file"]) if best else ""
            if not best or not os.path.isfile(full):
                self.reply(404, {"error": "aucun APK"})
                return
            self.send_apk(full, best[2]["file"])
            return

        if path == "/apk" or path.startswith("/apk/"):
            if not self.require_apk_auth():
                return

            if path == "/apk/index.json":
                self.reply(200, {"items": load_apks()})
                return

            if path == "/apk":
                self.reply_html(200, render_index(load_apks()))
                return

            name = safe_name(path[len("/apk/"):])
            full = os.path.join(APK_DIR, name)
            if not name or not os.path.isfile(full):
                self.reply(404, {"error": "fichier inconnu"})
                return
            self.send_apk(full, name)
            return

        if path.startswith("/sync/"):
            self.sync_pull(path[len("/sync/"):], query)
            return
        if path == "/connexion":
            self.reply_html(200, render_connect())
            return
        if path == "/.well-known/assetlinks.json":
            self.reply(200, [{
                "relation": ["delegate_permission/common.handle_all_urls"],
                "target": {
                    "namespace": "android_app",
                    "package_name": ANDROID_PACKAGE,
                    "sha256_cert_fingerprints": [
                        ":".join(re.findall("..", ANDROID_CERT.upper()))],
                },
            }])
            return

        # Version télé (Chromecast / Android TV) : hors dépôt /apk, pour que
        # latest.apk et latest.json restent ceux des téléphones.
        if path == "/tele/latest.json":
            best = tele_release()
            if best is None:
                self.reply(404, {"error": "aucun APK télé versionné"})
                return
            code, name, item = best
            self.reply(200, {
                "versionCode": code,
                "versionName": name,
                "file": item.get("file"),
                "size": item.get("size"),
                "sha256": item.get("sha256", ""),
                "uploadedAt": item.get("uploadedAt", ""),
                "note": item.get("note", ""),
                "apkUrl": f"{apk_base(self)}/tele/latest.apk",
            })
            return
        if path == "/tele/latest.apk":
            full = latest_tele()
            if not full:
                self.reply(404, {"error": "aucun APK télé"})
                return
            self.send_apk(full, os.path.basename(full))
            return
        if raw_path == "/tele":
            self.reply_html(308, "", {"Location": "/tele/"})
            return
        if raw_path.startswith("/tele/"):
            self.serve_tele(raw_path)
            return

        # Playlists du volume : /source/ (liste) et /source/<fichier>.
        if raw_path == "/source":
            self.reply_html(308, "", {"Location": "/source/"})
            return
        if raw_path.startswith("/source/"):
            self.serve_source(raw_path)
            return

        # Tout le reste = la page publique.
        self.serve_site(raw_path)

    # ------------------------------------------------------------------- HEAD
    def do_HEAD(self):
        raw_path, _, _q = self.path.partition("?")
        path = raw_path.rstrip("/")

        def empty(code, ctype="text/html; charset=utf-8"):
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", "0")
            self.end_headers()

        if path == "/health":
            empty(200, "application/json; charset=utf-8")
            return

        if path == "/apk/latest.json":
            empty(200 if latest_apk() else 404, "application/json; charset=utf-8")
            return

        if path == "/tele/latest.json":
            empty(200 if tele_release() else 404, "application/json; charset=utf-8")
            return

        if raw_path.startswith("/source/"):
            rel = unquote(raw_path[len("/source/"):]).strip("/")
            ext = os.path.splitext(rel)[1].lower()
            full = os.path.normpath(os.path.join(SOURCE_DIR, rel))
            if (rel and ".." not in rel.split("/") and ext in SOURCE_TYPES
                    and os.path.isfile(full)):
                empty(200, SOURCE_TYPES[ext])
            else:
                empty(404)
            return

        if path == "/source":
            empty(200, "text/html; charset=utf-8")
            return

        target = ""
        if path == "/apk/latest.apk":
            best = latest_apk()
            target = os.path.join(APK_DIR, best[2]["file"]) if best else ""
            if not best or not os.path.isfile(target):
                empty(404)
                return
        elif path == "/tele/latest.apk":
            target = latest_tele()
            if not target or not os.path.isfile(target):
                empty(404)
                return
        elif raw_path.startswith("/tele/"):
            name = safe_name(unquote(raw_path[len("/tele/"):]).strip("/"))
            target = os.path.join(TELE_DIR, name) if name and name.lower().endswith(".apk") else ""
            if not target or not os.path.isfile(target):
                empty(404)
                return
        elif path.startswith("/apk/"):
            if not self.apk_authorized():
                empty(401)
                return
            name = safe_name(path[len("/apk/"):])
            target = os.path.join(APK_DIR, name)
            if not name or not os.path.isfile(target):
                empty(404)
                return
        else:
            ext = os.path.splitext(unquote(raw_path))[1].lower()
            full = os.path.normpath(os.path.join(SITE_DIR, unquote(raw_path).lstrip("/") or "index.html"))
            if not (raw_path == "/" or raw_path.endswith(".html")) and ext in SITE_TYPES:
                if os.path.isfile(full):
                    empty(200, SITE_TYPES[ext])
                    return
            empty(200 if raw_path == "/" and os.path.isfile(os.path.join(SITE_DIR, "index.html")) else 404)
            return

        size = os.path.getsize(target)
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.android.package-archive")
        self.send_header("Content-Length", str(size))
        self.send_header("Content-Disposition", f'attachment; filename="{os.path.basename(target)}"')
        self.end_headers()

    # ------------------------------------------------------------------- POST
    def do_POST(self):
        path = self.path.split("?")[0].rstrip("/")

        if path == "/apk/login":
            self.login()
            return

        if path in ("/apk/upload", "/tele/upload"):
            if not ADMIN_TOKEN or self.headers.get("X-Admin-Token") != ADMIN_TOKEN:
                self.log_message("refus depot apk (jeton admin)")
                self.reply(403, {"error": "interdit"})
                return
            if path == "/apk/upload":
                self.upload_apk(APK_DIR, APK_INDEX, "/apk", prune_apks)
                return
            try:
                self.upload_apk(TELE_DIR, TELE_INDEX, "/tele", prune_tele)
            except PermissionError:
                # Dossier créé à la main par root : le service ne peut y écrire.
                self.log_message("refus depot tele (droits sur %s)", TELE_DIR)
                self.close_connection = True
                self.reply(500, {"error": f"le service ne peut pas écrire dans {TELE_DIR}"})
            return

        if path == "/sync/start":
            self.sync_start()
            return
        if path == "/sync/claim":
            self.sync_claim()
            return
        if path.startswith("/sync/"):
            self.sync_push(path[len("/sync/"):])
            return

        self.reply(404, {"error": "route inconnue"})

    # ----------------------------------------------------------------- DELETE
    def do_DELETE(self):
        path = self.path.split("?")[0].rstrip("/")
        link = path[len("/sync/"):] if path.startswith("/sync/") else ""
        with LOCK:
            found = self.sync_link(link, "tv", "phone")
            if found:
                os.unlink(sync_path(link))
        self.reply(200 if found else 404, {"ok": bool(found)})

    # --------------------------------------------------- Lien téléphone / télé
    def read_json(self):
        """Corps de la requête, ou None après avoir répondu à l'erreur."""
        try:
            length = int(self.headers.get("Content-Length", 0))
        except ValueError:
            length = 0
        if not 0 < length <= SYNC_MAX_BYTES:
            self.close_connection = True
            self.reply(413 if length > 0 else 400, {"error": "taille refusée"})
            return None
        try:
            body = json.loads(self.rfile.read(length))
        except ValueError:
            body = None
        if not isinstance(body, dict):
            self.reply(400, {"error": "demande illisible"})
            return None
        return body

    def sync_link(self, link, *roles):
        """Le lien [link], si le jeton reçu est celui d'un de ces [roles]."""
        if not SYNC_ID.fullmatch(link):
            return None
        found = load_index(sync_path(link))
        sent = token_hash(self.headers.get("X-Sync-Token", ""))
        return found if any(hmac.compare_digest(sent, found.get(r, "")) for r in roles) else None

    def sync_start(self):
        body = self.read_json()
        if body is None:
            return
        key = body.get("key")
        if not isinstance(key, str) or not SYNC_KEY.fullmatch(key):
            self.reply(400, {"error": "clé invalide"})
            return
        if not sync_allowed(("start", self.client_ip()), 30):
            self.reply(429, {"error": "trop de demandes"})
            return
        token = secrets.token_urlsafe(32)
        with LOCK:
            if sync_expire() >= SYNC_MAX_LINKS or len(SYNC_CODES) >= SYNC_MAX_LINKS:
                self.reply(503, {"error": "trop de télés connectées"})
                return
            code = f"{secrets.randbelow(10 ** 6):06d}"
            while code in SYNC_CODES:
                code = f"{secrets.randbelow(10 ** 6):06d}"
            link = secrets.token_hex(16)
            SYNC_CODES[code] = {"id": link, "key": key, "tv": token_hash(token),
                                "expires": time.time() + SYNC_CODE_S}
        self.reply(201, {"id": link, "code": code, "token": token, "expiresIn": SYNC_CODE_S})

    def sync_claim(self):
        body = self.read_json()
        if body is None:
            return
        # Un code à 6 chiffres se devine : peu d'essais par adresse, et une
        # limite commune contre ceux qui en changent.
        if not (sync_allowed(("claim", self.client_ip()), LOGIN_MAX_TRIES) and sync_allowed(("claim",), 300)):
            self.log_message("connexion d'une tele bloquee (trop d'essais)")
            self.reply(429, {"error": "trop d'essais"})
            return
        token = secrets.token_urlsafe(32)
        with LOCK:
            sync_expire()
            # Retiré aussitôt : un code ne sert qu'une fois.
            pending = SYNC_CODES.pop(str(body.get("code")), None)
            if pending:
                os.makedirs(SYNC_DIR, exist_ok=True)
                save_json(sync_path(pending["id"]), {
                    "key": pending["key"], "tv": pending["tv"], "phone": token_hash(token),
                    "version": 0, "data": None})
        if not pending:
            self.reply(404, {"error": "code inconnu ou périmé"})
            return
        self.reply(200, {"id": pending["id"], "key": pending["key"], "token": token})

    def sync_push(self, link):
        body = self.read_json()
        if body is None:
            return
        data = body.get("data")
        if not isinstance(data, str) or not data:
            self.reply(400, {"error": "données absentes"})
            return
        with LOCK:
            found = self.sync_link(link, "phone")
            if found:
                found.update(version=found["version"] + 1, data=data)
                answer = {"version": found["version"], "back": found.get("back", 0)}
            else:
                found = self.sync_link(link, "tv")
                if found:
                    found.update(back=found.get("back", 0) + 1, backData=data)
                    answer = {"version": found["back"]}
            if found:
                save_json(sync_path(link), found)
        if not found:
            self.reply(404, {"error": "lien rompu"})
            return
        self.reply(200, answer)

    def sync_pull(self, link, query):
        with LOCK:
            found = self.sync_link(link, "tv")
            if found:
                # « back » dit aux applications que ce serveur sait renvoyer
                # au téléphone ce que fait la télé.
                answer = {"version": found["version"], "data": found["data"], "back": found.get("back", 0)}
            else:
                found = self.sync_link(link, "phone")
                if found:
                    answer = {"version": found.get("back", 0), "data": found.get("backData")}
            if found:
                # Encore utilisé : à garder.
                os.utime(sync_path(link))
            sent = token_hash(self.headers.get("X-Sync-Token", ""))
            waiting = any(p["id"] == link and hmac.compare_digest(sent, p["tv"]) and p["expires"] > time.time()
                          for p in SYNC_CODES.values())
        if waiting:
            self.reply(202, {"version": 0})
        elif not found:
            self.reply(404, {"error": "lien rompu"})
        else:
            since = (parse_qs(query).get("since") or ["0"])[0]
            if str(answer["version"]) == since:
                answer["data"] = None
            self.reply(200, answer)

    def login(self):
        ip = self.client_ip()
        if APK_PUBLIC:
            # Dépôt ouvert : la page de connexion n'a plus de sens.
            self.reply_html(303, "", {"Location": "/apk/"})
            return
        if not APK_CODE:
            self.log_message("depot apk non configure (APK_CODE absent)")
            self.reply_html(200, render_login("Dépôt non configuré sur le serveur."))
            return

        with LOCK:
            record = LOGIN_TRIES.get(ip)
            if record and time.time() - record[1] > LOGIN_WINDOW_S:
                LOGIN_TRIES.pop(ip, None)
                record = None
            if record and record[0] >= LOGIN_MAX_TRIES:
                minutes = int(LOGIN_WINDOW_S / 60)
                self.log_message("code d'acces bloque (trop d'essais)")
                self.reply_html(429, render_login(f"Trop d'essais. Réessaie dans {minutes} minutes."))
                return

        try:
            length = int(self.headers.get("Content-Length", 0))
            form = parse_qs(self.rfile.read(length).decode("utf-8", "replace"))
        except ValueError:
            form = {}
        code = (form.get("code") or [""])[0].strip()

        if not code or not hmac.compare_digest(code, APK_CODE):
            with LOCK:
                record = LOGIN_TRIES.get(ip)
                if record:
                    record[0] += 1
                else:
                    LOGIN_TRIES[ip] = [1, time.time()]
                reste = LOGIN_MAX_TRIES - LOGIN_TRIES[ip][0]
            self.log_message(f"code d'acces refuse (reste {max(reste, 0)} essais)")
            message = "Code incorrect, réessaie."
            if reste <= 3:
                message = f"Code incorrect. Encore {max(reste, 0)} essai(s) avant blocage."
            self.reply_html(200, render_login(message))
            return

        with LOCK:
            LOGIN_TRIES.pop(ip, None)
        self.log_message("depot apk deverrouille")
        self.reply_html(303, "", {
            "Location": "/apk/",
            "Set-Cookie": f"{COOKIE_NAME}={self.make_cookie()}; Path=/apk; "
                          f"Max-Age={COOKIE_DAYS * 86400}; HttpOnly; Secure; SameSite=Lax",
        })

    def header_utf8(self, name, default=""):
        """Les en-têtes HTTP sont décodés en latin-1 : on récupère l'UTF-8 réel.

        Sans ça, un « · » envoyé par curl arrive sous forme de « Â· ».
        """
        raw = self.headers.get(name, default) or default
        try:
            return raw.encode("latin-1").decode("utf-8")
        except (UnicodeDecodeError, UnicodeEncodeError):
            return raw

    def upload_apk(self, folder, index, route, prune):
        name = safe_name(self.headers.get("X-Filename", ""))
        if not name or not name.lower().endswith(".apk"):
            self.reply(400, {"error": "en-tete X-Filename requis, extension .apk"})
            return
        try:
            length = int(self.headers.get("Content-Length", 0))
        except ValueError:
            length = 0
        if length <= 0 or length > MAX_APK_BYTES:
            self.reply(400, {"error": f"taille invalide (max {MAX_APK_BYTES // 1024 // 1024} Mo)"})
            return

        os.makedirs(folder, exist_ok=True)
        target = os.path.join(folder, name)
        tmp = target + ".part"
        digest = hashlib.sha256()
        remaining = length
        with open(tmp, "wb") as f:
            while remaining > 0:
                chunk = self.rfile.read(min(256 * 1024, remaining))
                if not chunk:
                    break
                f.write(chunk)
                digest.update(chunk)
                remaining -= len(chunk)
        if remaining > 0:
            os.unlink(tmp)
            self.reply(400, {"error": "envoi incomplet"})
            return
        os.replace(tmp, target)

        entry = {
            "file": name,
            "project": self.header_utf8("X-Project", APP_NAME)[:40],
            "version": self.header_utf8("X-Version")[:40],
            "size": length,
            "uploadedAt": iso(now()),
            "sha256": digest.hexdigest(),
            "note": self.header_utf8("X-Note")[:200],
        }
        with LOCK:
            meta = load_index(index)
            meta[name] = entry
            save_json(index, meta)

        self.log_message(f"apk depose: {name} ({length} o)")
        prune()
        self.reply(201, {"ok": True, "file": name, "url": f"{apk_base(self)}{route}/{name}", "sha256": entry["sha256"]})


PLACEHOLDER = f"""<!doctype html>
<html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Page introuvable — {html.escape(APP_NAME)}</title>
<style>body{{margin:0;min-height:100vh;display:grid;place-items:center;background:#0b0d12;color:#e8ebf2;
font:15px/1.5 -apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;text-align:center;padding:24px}}
a{{color:#8fa5ff;text-decoration:none}} a:hover{{text-decoration:underline}} h1{{font-size:20px;margin:0 0 8px}}
p{{color:#8b93a6;margin:0 0 18px}}</style></head>
<body><div><h1>Cette page n'existe pas</h1><p>Retour à l'accueil de {html.escape(APP_NAME)}.</p>
<a href="/">← Accueil</a></div></body></html>"""


def preflight():
    """État des variables critiques au démarrage (jamais de valeur affichée)."""
    checks = [
        ("ADMIN_TOKEN", ADMIN_TOKEN, "depot d'APK desactive, uploads refuses"),
    ]
    for name, value, impact in checks:
        mark = "OK     " if value else "MANQUE "
        print(f"  {mark} {name:<14} {'' if value else '-> ' + impact}", flush=True)
    if APK_PUBLIC:
        print("  OK      acces          public (APK_PUBLIC), aucun code demande", flush=True)
    else:
        mark = "OK     " if APK_CODE else "MANQUE "
        impact = "" if APK_CODE else "-> depot d'APK ferme, aucun code ne peut ouvrir"
        print(f"  {mark} APK_CODE       {impact}", flush=True)
    print(f"  rétention={APK_KEEP or 'illimitée'}", flush=True)
    print(f"  site={SITE_DIR} index={'oui' if os.path.isfile(os.path.join(SITE_DIR, 'index.html')) else 'NON'}",
          flush=True)


if __name__ == "__main__":
    print(f"{APP_NAME} sur :{PORT} | base={BASE_URL or '(déduite des requêtes)'} | data={DATA_DIR}", flush=True)
    preflight()
    os.makedirs(APK_DIR, exist_ok=True)
    prune_apks()
    with LOCK:
        sync_expire()
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()

#!/usr/bin/env python3
"""
JUNE - Local voice/chat controller for Ryvo Room 1.

Runs on the PC, opened from a phone on the LAN.
- Talks to ESPHome web_server (port 80) using HTTP Basic Auth from
  firmware/nodes/secrets.yaml (web_username, web_password).
- Requires session login (JUNE_USERNAME / JUNE_PASSWORD env vars, optional
  june_username / june_password in secrets.yaml, otherwise web_username /
  web_password).
- Asks for explicit confirmation (button or "yes"/"confirm") before turning
  all relays ON. Confirmation is enforced server-side.
- Supports optional --https with an auto-generated self-signed certificate
  for phone browser microphone access (Web Speech API). Falls back cleanly
  to mobile keyboard voice typing on plain HTTP.
"""

from __future__ import annotations

import argparse
import base64
import datetime
import hashlib
import hmac
import ipaddress
import json
import os
import pathlib
import re
import secrets
import socket
import threading
import time
from typing import Any
from urllib.parse import quote, urlparse

import anyio
import requests
import uvicorn
import yaml
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID
from starlette.applications import Starlette
from starlette.requests import Request
from starlette.responses import HTMLResponse, JSONResponse, RedirectResponse, Response
from starlette.routing import Route

# ---------------------------------------------------------------------------
# Paths & Entity Definitions
# ---------------------------------------------------------------------------
REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_SECRETS_PATH = REPO_ROOT / "firmware" / "nodes" / "secrets.yaml"
DEFAULT_CERTS_DIR = pathlib.Path(__file__).resolve().parent / ".certs"
DEFAULT_NODE_URL = "http://192.168.0.225"

RELAYS: list[dict[str, str]] = [
    {"id": "relay_1", "name": "Relay 1", "label": "Relay 1 (Light)"},
    {"id": "relay_2", "name": "Relay 2", "label": "Relay 2 (Fan)"},
    {"id": "relay_3", "name": "Relay 3", "label": "Relay 3"},
    {"id": "relay_4", "name": "Relay 4", "label": "Relay 4"},
    {"id": "relay_5", "name": "Relay 5", "label": "Relay 5"},
    {"id": "relay_6", "name": "Relay 6", "label": "Relay 6"},
    {"id": "relay_7", "name": "Relay 7", "label": "Relay 7"},
    {"id": "relay_8", "name": "Relay 8", "label": "Relay 8"},
]
RELAY_BY_ID = {r["id"]: r for r in RELAYS}
AUTO_MODE_NAME = "Auto Mode"

SENSORS: dict[str, tuple[str, str]] = {
    "temperature": ("sensor", "Room Temperature"),
    "humidity": ("sensor", "Room Humidity"),
    "pressure": ("sensor", "Room Pressure"),
    "mq2_voltage": ("sensor", "MQ-2 Voltage"),
    "wifi_signal": ("sensor", "WiFi Signal"),
    "motion": ("binary_sensor", "Motion"),
    "bme280_connected": ("binary_sensor", "BME280 Connected"),
    "mcp23017_connected": ("binary_sensor", "MCP23017 Connected"),
}

SESSION_COOKIE = "june_session"
SESSION_TTL_SECONDS = 12 * 3600
CONFIRM_TTL_SECONDS = 60
MAX_FAILED_LOGINS = 5
LOCKOUT_SECONDS = 30

NUMBER_WORDS = {
    "one": 1, "first": 1, "1st": 1,
    "two": 2, "second": 2, "2nd": 2, "to": 2,
    "three": 3, "third": 3, "3rd": 3,
    "four": 4, "fourth": 4, "4th": 4, "for": 4,
    "five": 5, "fifth": 5, "5th": 5,
    "six": 6, "sixth": 6, "6th": 6,
    "seven": 7, "seventh": 7, "7th": 7,
    "eight": 8, "eighth": 8, "8th": 8,
}


# ---------------------------------------------------------------------------
# Secrets & TLS Certificate Helpers
# ---------------------------------------------------------------------------
def load_credentials(secrets_path: pathlib.Path) -> dict[str, str]:
    data: dict[str, Any] = {}
    if secrets_path.exists():
        loaded = yaml.safe_load(secrets_path.read_text(encoding="utf-8"))
        if isinstance(loaded, dict):
            data = loaded

    node_user = str(os.environ.get("RYVO_WEB_USERNAME") or data.get("web_username") or "")
    node_pass = str(os.environ.get("RYVO_WEB_PASSWORD") or data.get("web_password") or "")
    june_user = str(
        os.environ.get("JUNE_USERNAME")
        or data.get("june_username")
        or node_user
    )
    june_pass = str(
        os.environ.get("JUNE_PASSWORD")
        or data.get("june_password")
        or node_pass
    )
    if not node_user or not node_pass:
        raise RuntimeError(
            f"Missing web_username/web_password in {secrets_path} "
            "(or RYVO_WEB_USERNAME/RYVO_WEB_PASSWORD env vars)."
        )
    if not june_user or not june_pass:
        raise RuntimeError(
            "Missing JUNE login credentials. Set JUNE_USERNAME/JUNE_PASSWORD "
            "or define web_username/web_password in secrets.yaml."
        )
    return {
        "node_user": node_user,
        "node_pass": node_pass,
        "june_user": june_user,
        "june_pass": june_pass,
    }


def detect_lan_ips() -> list[str]:
    ips: set[str] = {"127.0.0.1"}
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("192.168.0.1", 80))
            ips.add(sock.getsockname()[0])
    except OSError:
        pass
    try:
        hostname = socket.gethostname()
        for info in socket.getaddrinfo(hostname, None, socket.AF_INET):
            addr = info[4][0]
            if not addr.startswith("169.254."):
                ips.add(addr)
    except OSError:
        pass
    return sorted(ips)


def ensure_self_signed_cert(certs_dir: pathlib.Path, extra_ips: list[str] | None = None) -> tuple[pathlib.Path, pathlib.Path]:
    certs_dir.mkdir(parents=True, exist_ok=True)
    cert_path = certs_dir / "june-cert.pem"
    key_path = certs_dir / "june-key.pem"
    lan_ips = sorted(set(detect_lan_ips() + (extra_ips or [])))

    if cert_path.exists() and key_path.exists():
        try:
            existing = x509.load_pem_x509_certificate(cert_path.read_bytes())
            now = datetime.datetime.now(datetime.timezone.utc)
            san = existing.extensions.get_extension_for_class(x509.SubjectAlternativeName).value
            cert_ips = {str(ip) for ip in san.get_values_for_type(x509.IPAddress)}
            if existing.not_valid_after_utc > now + datetime.timedelta(days=7) and set(lan_ips).issubset(cert_ips):
                return cert_path, key_path
        except Exception:
            pass

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    hostname = socket.gethostname()
    subject = issuer = x509.Name([
        x509.NameAttribute(NameOID.COMMON_NAME, "JUNE Ryvo Local"),
        x509.NameAttribute(NameOID.ORGANIZATION_NAME, "Ryvo Local"),
    ])
    san_entries: list[x509.GeneralName] = [
        x509.DNSName("localhost"),
    ]
    if hostname and hostname.lower() != "localhost":
        san_entries.append(x509.DNSName(hostname))
    for ip_str in lan_ips:
        try:
            san_entries.append(x509.IPAddress(ipaddress.ip_address(ip_str)))
        except ValueError:
            pass

    now = datetime.datetime.now(datetime.timezone.utc)
    cert = (
        x509.CertificateBuilder()
        .subject_name(subject)
        .issuer_name(issuer)
        .public_key(key.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(now - datetime.timedelta(hours=1))
        .not_valid_after(now + datetime.timedelta(days=365))
        .add_extension(x509.SubjectAlternativeName(san_entries), critical=False)
        .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
        .sign(key, hashes.SHA256())
    )
    key_path.write_bytes(
        key.private_bytes(
            encoding=serialization.Encoding.PEM,
            format=serialization.PrivateFormat.TraditionalOpenSSL,
            encryption_algorithm=serialization.NoEncryption(),
        )
    )
    cert_path.write_bytes(cert.public_bytes(serialization.Encoding.PEM))
    return cert_path, key_path


# ---------------------------------------------------------------------------
# ESPHome REST Client
# ---------------------------------------------------------------------------
class RyvoClient:
    def __init__(self, base_url: str, username: str, password: str, timeout: tuple[float, float] = (1.5, 3.5)):
        self.base_url = base_url.rstrip("/")
        self.auth = (username, password)
        self.timeout = timeout

    def _url(self, domain: str, name: str, action: str | None = None) -> str:
        encoded = quote(name, safe="")
        if action:
            return f"{self.base_url}/{domain}/{encoded}/{action}"
        return f"{self.base_url}/{domain}/{encoded}"

    def get_entity(self, domain: str, name: str) -> dict[str, Any]:
        resp = requests.get(
            self._url(domain, name),
            auth=self.auth,
            timeout=self.timeout,
        )
        resp.raise_for_status()
        return resp.json()

    def switch_action(self, name: str, action: str) -> None:
        if action not in ("turn_on", "turn_off", "toggle"):
            raise ValueError(f"Unsupported switch action: {action}")
        resp = requests.post(
            self._url("switch", name, action),
            data=b"",
            auth=self.auth,
            timeout=self.timeout,
        )
        resp.raise_for_status()

    def get_status(self) -> dict[str, Any]:
        relays: dict[str, dict[str, Any]] = {}
        sensors: dict[str, Any] = {}
        errors: list[str] = []
        offline = False

        for r in RELAYS:
            if offline:
                relays[r["id"]] = {
                    "id": r["id"],
                    "name": r["name"],
                    "label": r["label"],
                    "on": None,
                    "state": "UNAVAILABLE",
                }
                continue
            try:
                data = self.get_entity("switch", r["name"])
                relays[r["id"]] = {
                    "id": r["id"],
                    "name": r["name"],
                    "label": r["label"],
                    "on": bool(data.get("value", str(data.get("state", "")).upper() == "ON")),
                    "state": data.get("state", "UNKNOWN"),
                }
            except (requests.exceptions.ConnectTimeout, requests.exceptions.ConnectionError) as exc:
                offline = True
                errors.append(f"{r['id']}: {exc}")
                relays[r["id"]] = {
                    "id": r["id"],
                    "name": r["name"],
                    "label": r["label"],
                    "on": None,
                    "state": "UNAVAILABLE",
                }
            except Exception as exc:
                errors.append(f"{r['id']}: {exc}")
                relays[r["id"]] = {
                    "id": r["id"],
                    "name": r["name"],
                    "label": r["label"],
                    "on": None,
                    "state": "UNAVAILABLE",
                }

        auto_mode: bool | None = None
        if not offline:
            try:
                am = self.get_entity("switch", AUTO_MODE_NAME)
                auto_mode = bool(am.get("value", str(am.get("state", "")).upper() == "ON"))
            except Exception as exc:
                errors.append(f"auto_mode: {exc}")

        for key, (domain, entity_name) in SENSORS.items():
            if offline:
                sensors[key] = {"state": "UNAVAILABLE", "value": None}
                continue
            try:
                data = self.get_entity(domain, entity_name)
                sensors[key] = {
                    "state": data.get("state"),
                    "value": data.get("value"),
                }
            except Exception as exc:
                errors.append(f"{key}: {exc}")
                sensors[key] = {"state": "UNAVAILABLE", "value": None}

        reachable = not offline and len(errors) < (len(RELAYS) + len(SENSORS) + 1)
        return {
            "reachable": reachable,
            "node_url": self.base_url,
            "relays": relays,
            "auto_mode": auto_mode,
            "sensors": sensors,
            "errors": errors,
        }


# ---------------------------------------------------------------------------
# Natural Language Command Parser (pure, easily unit-testable)
# ---------------------------------------------------------------------------
def _normalize_text(text: str) -> str:
    t = text.lower().strip()
    t = re.sub(r"[?!.,;:\"'`()\[\]{}]+", " ", t)
    t = re.sub(r"\s+", " ", t).strip()
    return t


def _detect_action(text: str) -> str | None:
    if re.search(r"\b(toggle|flip|switch over)\b", text):
        return "toggle"
    off_match = re.search(r"\b(turn off|switch off|shut off|shut down|power off|disable|stop|off)\b", text)
    on_match = re.search(r"\b(turn on|switch on|power on|enable|start|on)\b", text)
    if off_match and not on_match:
        return "turn_off"
    if on_match and not off_match:
        return "turn_on"
    if off_match and on_match:
        return "turn_off" if off_match.start() < on_match.start() else "turn_on"
    return None


def _extract_relay_ids(text: str) -> list[str]:
    found: list[str] = []

    def add(rid: str) -> None:
        if rid not in found:
            found.append(rid)

    if re.search(r"\b(light|lights|lamp|lamps|bulb|bulbs)\b", text):
        add("relay_1")
    if re.search(r"\b(fan|fans|ceiling fan)\b", text):
        add("relay_2")

    # Explicit "relay 1, 2 and 3" / "switch 4" / "r5" / "channel two"
    for m in re.finditer(r"\b(?:relay|relays|switch|switches|channel|channels|socket|sockets)\s+([0-9a-z ,and&]+)", text):
        chunk = m.group(1)
        for token in re.split(r"[\s,&]+|\band\b", chunk):
            token = token.strip()
            if not token:
                continue
            if token in ("1", "2", "3", "4", "5", "6", "7", "8"):
                add(f"relay_{token}")
            elif token in NUMBER_WORDS and token not in ("to", "for"):
                add(f"relay_{NUMBER_WORDS[token]}")
            elif token in ("on", "off", "toggle", "flip", "please", "now", "the", "my", "is", "are", "status"):
                break
            else:
                break

    for m in re.finditer(r"\br([1-8])\b", text):
        add(f"relay_{m.group(1)}")

    # Handle bare "relay two" edge cases if "to"/"for" followed immediately after keyword
    for m in re.finditer(r"\b(?:relay|switch|channel|socket)\s+(to|for)\b", text):
        add("relay_2" if m.group(1) == "to" else "relay_4")

    return found


def parse_intent(raw_text: str, has_pending_confirm: bool = False) -> dict[str, Any]:
    text = _normalize_text(raw_text)
    if not text:
        return {"intent": "empty"}

    # Confirmation follow-ups while a pending "turn all on" exists
    if has_pending_confirm:
        if re.fullmatch(r"(yes|yeah|yep|yup|sure|ok|okay|confirm|confirmed|do it|proceed|go ahead|yes please|turn all on|turn everything on|affirmative)", text):
            return {"intent": "confirm_yes"}
        if re.fullmatch(r"(no|nope|nah|cancel|stop|abort|never mind|nevermind|dont|don t|no thanks|no thank you)", text):
            return {"intent": "confirm_no"}

    # Explicit "all on" / "everything on" / "all off" / "everything off"
    mentions_all = bool(re.search(r"\b(everything|all|all relays|all switches|all channels|all eight|all 8|every relay|every switch|every light)\b", text))
    action = _detect_action(text)

    if mentions_all and action == "turn_on" and "auto" not in text:
        return {"intent": "all_on"}
    if mentions_all and action == "turn_off" and "auto" not in text:
        return {"intent": "all_off"}
    if re.search(r"\b(turn everything on|everything on|all on|lights and everything on)\b", text):
        return {"intent": "all_on"}
    if re.search(r"\b(turn everything off|everything off|all off|shut everything down|kill all)\b", text):
        return {"intent": "all_off"}

    is_question = (
        "?" in raw_text
        or bool(re.search(r"^(is|are|check|what|which|show|tell)\b", text))
        or bool(re.search(r"\b(status|state)\b", text))
    )
    has_command_verb = bool(
        re.search(r"\b(turn on|turn off|switch on|switch off|enable|disable|toggle|flip|start|stop|activate|deactivate|kill)\b", text)
    )

    # Auto mode commands
    if re.search(r"\b(auto mode|auto|automatic mode|automatic)\b", text):
        if is_question and not has_command_verb:
            return {"intent": "auto_status"}
        if action in ("turn_on", "turn_off", "toggle"):
            return {"intent": "auto_control", "action": action}
        return {"intent": "auto_status"}
    if re.search(r"\bmanual mode\b", text):
        return {"intent": "auto_control", "action": "turn_off"}

    # Relay controls
    relay_ids = _extract_relay_ids(text)
    if relay_ids and action in ("turn_on", "turn_off", "toggle") and not (is_question and not has_command_verb):
        if action == "turn_on" and set(relay_ids) == {r["id"] for r in RELAYS}:
            return {"intent": "all_on"}
        return {"intent": "relay_control", "relays": relay_ids, "action": action}

    # Sensor / status queries
    if re.search(r"\b(temp|temperature|how hot|how warm|how cold|degrees)\b", text):
        return {"intent": "sensor_query", "sensor": "temperature"}
    if re.search(r"\b(humidity|humid|moisture)\b", text):
        return {"intent": "sensor_query", "sensor": "humidity"}
    if re.search(r"\b(pressure|barometer|barometric|hpa)\b", text):
        return {"intent": "sensor_query", "sensor": "pressure"}
    if re.search(r"\b(mq2|mq 2|gas|smoke|air quality)\b", text):
        return {"intent": "sensor_query", "sensor": "mq2"}
    if re.search(r"\b(motion|movement|pir|anyone|somebody)\b", text):
        return {"intent": "sensor_query", "sensor": "motion"}
    if re.search(r"\b(diagnostic|diagnostics|health|connected|mcp|bme|sensor|sensors|wifi|rssi|signal)\b", text):
        return {"intent": "diagnostics"}
    if re.search(r"\b(status|report|state|what s on|whats on|which relays|which switches|overview|check)\b", text) or (relay_ids and (not action or (is_question and not has_command_verb))):
        return {"intent": "status"}

    # Greetings / help
    if re.search(r"\b(help|commands|what can you do)\b", text):
        return {"intent": "help"}
    if re.fullmatch(r"(hi|hello|hey|hey june|hi june|hello june|good morning|good afternoon|good evening)", text):
        return {"intent": "greeting"}

    return {"intent": "unknown", "raw": raw_text}


# ---------------------------------------------------------------------------
# Session & Confirmation State
# ---------------------------------------------------------------------------
class AuthManager:
    def __init__(self, username: str, password: str, secret_key: bytes | None = None):
        self.username = username
        self.password = password
        self.secret_key = secret_key or os.environ.get("JUNE_SESSION_SECRET", "").encode("utf-8") or secrets.token_bytes(32)
        self._lock = threading.Lock()
        self._failures: dict[str, list[float]] = {}
        self._pending_confirm: dict[str, dict[str, Any]] = {}

    def _sign(self, payload_b64: str) -> str:
        return hmac.new(self.secret_key, payload_b64.encode("ascii"), hashlib.sha256).hexdigest()

    def is_locked_out(self, client_ip: str) -> int:
        now = time.time()
        with self._lock:
            attempts = [t for t in self._failures.get(client_ip, []) if now - t < LOCKOUT_SECONDS]
            self._failures[client_ip] = attempts
            if len(attempts) >= MAX_FAILED_LOGINS:
                return max(1, int(LOCKOUT_SECONDS - (now - attempts[0])))
        return 0

    def record_failure(self, client_ip: str) -> None:
        now = time.time()
        with self._lock:
            attempts = [t for t in self._failures.get(client_ip, []) if now - t < LOCKOUT_SECONDS]
            attempts.append(now)
            self._failures[client_ip] = attempts

    def clear_failures(self, client_ip: str) -> None:
        with self._lock:
            self._failures.pop(client_ip, None)

    def verify_credentials(self, username: str, password: str) -> bool:
        user_ok = hmac.compare_digest(username.encode("utf-8"), self.username.encode("utf-8"))
        pass_ok = hmac.compare_digest(password.encode("utf-8"), self.password.encode("utf-8"))
        return user_ok and pass_ok

    def create_session_token(self) -> tuple[str, str]:
        sid = secrets.token_urlsafe(16)
        payload = json.dumps({"u": self.username, "sid": sid, "exp": int(time.time()) + SESSION_TTL_SECONDS})
        payload_b64 = base64.urlsafe_b64encode(payload.encode("utf-8")).decode("ascii")
        token = f"{payload_b64}.{self._sign(payload_b64)}"
        return token, sid

    def verify_session_token(self, token: str | None) -> str | None:
        if not token or "." not in token:
            return None
        payload_b64, sig = token.split(".", 1)
        expected = self._sign(payload_b64)
        if not hmac.compare_digest(sig, expected):
            return None
        try:
            data = json.loads(base64.urlsafe_b64decode(payload_b64.encode("ascii")).decode("utf-8"))
        except Exception:
            return None
        if int(data.get("exp", 0)) < int(time.time()):
            return None
        if not hmac.compare_digest(str(data.get("u", "")), self.username):
            return None
        return str(data.get("sid", ""))

    def create_confirmation(self, sid: str, action: str = "all_on") -> str:
        token = secrets.token_urlsafe(16)
        with self._lock:
            self._pending_confirm[sid] = {
                "token": token,
                "action": action,
                "exp": time.time() + CONFIRM_TTL_SECONDS,
            }
        return token

    def get_confirmation(self, sid: str) -> dict[str, Any] | None:
        with self._lock:
            item = self._pending_confirm.get(sid)
            if not item:
                return None
            if time.time() > item["exp"]:
                self._pending_confirm.pop(sid, None)
                return None
            return item

    def pop_confirmation(self, sid: str, token: str | None = None) -> dict[str, Any] | None:
        with self._lock:
            item = self._pending_confirm.get(sid)
            if not item:
                return None
            if time.time() > item["exp"]:
                self._pending_confirm.pop(sid, None)
                return None
            if token is not None and not hmac.compare_digest(token, item["token"]):
                return None
            return self._pending_confirm.pop(sid, None)


# ---------------------------------------------------------------------------
# Command Execution
# ---------------------------------------------------------------------------
def _fmt_sensor_state(status: dict[str, Any], key: str, fallback: str = "unavailable") -> str:
    val = status.get("sensors", {}).get(key, {}).get("state")
    if not val or val in ("NA", "NaN", "nan", "None", "UNAVAILABLE"):
        return fallback
    return str(val)


def _execute_all_relays(client: RyvoClient, action: str) -> tuple[str, dict[str, Any]]:
    verb = "on" if action == "turn_on" else "off"
    succeeded: list[str] = []
    failed: list[str] = []
    for r in RELAYS:
        try:
            client.switch_action(r["name"], action)
            succeeded.append(r["label"])
        except Exception:
            failed.append(r["label"])
    if failed and not succeeded:
        reply = f"I couldn't reach Ryvo Room 1 to turn all relays {verb}."
    elif failed:
        reply = f"Turned {verb} {len(succeeded)} of 8 relays. Failed: {', '.join(failed)}."
    else:
        reply = f"Turned {verb} all 8 relays."
    return reply, {"succeeded": succeeded, "failed": failed}


def handle_chat_command(
    raw_text: str,
    sid: str,
    client: RyvoClient,
    auth_mgr: AuthManager,
) -> dict[str, Any]:
    pending = auth_mgr.get_confirmation(sid)
    intent_info = parse_intent(raw_text, has_pending_confirm=pending is not None)
    intent = intent_info["intent"]

    if intent == "empty":
        return {"reply": "Say or type a command, like 'turn on the light' or 'status'."}

    if intent == "confirm_yes":
        popped = auth_mgr.pop_confirmation(sid)
        if not popped:
            return {"reply": "That confirmation expired. Ask again if you want to turn everything on."}
        reply, details = _execute_all_relays(client, "turn_on")
        return {"reply": reply, "executed": "all_on", "details": details}

    if intent == "confirm_no":
        auth_mgr.pop_confirmation(sid)
        return {"reply": "Cancelled. I did not turn everything on."}

    # Any unrelated command clears any stale confirmation prompt
    if pending is not None and intent != "all_on":
        auth_mgr.pop_confirmation(sid)

    if intent == "all_on":
        token = auth_mgr.create_confirmation(sid, action="all_on")
        return {
            "reply": "Are you sure you want to turn on all 8 relays? Confirm below or say yes to continue.",
            "needs_confirmation": True,
            "confirmation_token": token,
            "confirmation_action": "all_on",
            "expires_in": CONFIRM_TTL_SECONDS,
        }

    if intent == "all_off":
        reply, details = _execute_all_relays(client, "turn_off")
        return {"reply": reply, "executed": "all_off", "details": details}

    if intent == "relay_control":
        action = intent_info["action"]
        rids = intent_info["relays"]
        verb = {"turn_on": "Turned on", "turn_off": "Turned off", "toggle": "Toggled"}[action]
        done: list[str] = []
        failed: list[str] = []
        for rid in rids:
            relay = RELAY_BY_ID[rid]
            try:
                client.switch_action(relay["name"], action)
                done.append(relay["label"])
            except Exception:
                failed.append(relay["label"])
        if done and not failed:
            return {"reply": f"{verb} {', '.join(done)}."}
        if done and failed:
            return {"reply": f"{verb} {', '.join(done)}. Failed: {', '.join(failed)}."}
        return {"reply": f"I couldn't reach Ryvo Room 1 to control {', '.join(failed)}."}

    if intent == "auto_control":
        action = intent_info["action"]
        try:
            client.switch_action(AUTO_MODE_NAME, action)
            label = {"turn_on": "enabled", "turn_off": "disabled", "toggle": "toggled"}[action]
            return {"reply": f"Auto mode {label}. Motion controls the light and temperature controls the fan. MQ-2 controls nothing."}
        except Exception:
            return {"reply": "I couldn't reach Ryvo Room 1 to change auto mode."}

    if intent == "auto_status":
        status = client.get_status()
        if status["auto_mode"] is None:
            return {"reply": "Auto mode state is unavailable right now."}
        state_str = "ON" if status["auto_mode"] else "OFF"
        return {"reply": f"Auto mode is {state_str}."}

    if intent == "sensor_query":
        status = client.get_status()
        if not status["reachable"]:
            return {"reply": f"I couldn't reach Ryvo Room 1 at {client.base_url}."}
        sensor_key = intent_info["sensor"]
        if sensor_key == "temperature":
            val = _fmt_sensor_state(status, "temperature")
            return {"reply": f"Room temperature is {val}." if val != "unavailable" else "Temperature is unavailable — check if the BME280 is connected."}
        if sensor_key == "humidity":
            val = _fmt_sensor_state(status, "humidity")
            return {"reply": f"Room humidity is {val}." if val != "unavailable" else "Humidity is unavailable — check if the BME280 is connected."}
        if sensor_key == "pressure":
            val = _fmt_sensor_state(status, "pressure")
            return {"reply": f"Room pressure is {val}." if val != "unavailable" else "Pressure is unavailable — check if the BME280 is connected."}
        if sensor_key == "mq2":
            val = _fmt_sensor_state(status, "mq2_voltage")
            return {"reply": f"MQ-2 divider voltage is {val}. Note: indicator only, uncalibrated, and controls nothing."}
        if sensor_key == "motion":
            val = _fmt_sensor_state(status, "motion")
            if val == "ON":
                return {"reply": "Motion is currently detected."}
            if val == "OFF":
                return {"reply": "No motion is detected right now."}
            return {"reply": "Motion sensor state is unavailable."}

    if intent == "diagnostics":
        status = client.get_status()
        if not status["reachable"]:
            return {"reply": f"Ryvo Room 1 at {client.base_url} is unreachable."}
        bme = _fmt_sensor_state(status, "bme280_connected")
        mcp = _fmt_sensor_state(status, "mcp23017_connected")
        rssi = _fmt_sensor_state(status, "wifi_signal")
        bme_txt = "connected" if bme == "ON" else "disconnected"
        mcp_txt = "connected" if mcp == "ON" else "disconnected"
        return {"reply": f"BME280: {bme_txt}. MCP23017: {mcp_txt}. Wi-Fi signal: {rssi}."}

    if intent == "status":
        status = client.get_status()
        if not status["reachable"]:
            return {"reply": f"I couldn't reach Ryvo Room 1 at {client.base_url}."}
        on_relays = [r["label"] for r in status["relays"].values() if r["on"] is True]
        on_txt = ", ".join(on_relays) if on_relays else "none"
        am_txt = "ON" if status["auto_mode"] is True else ("OFF" if status["auto_mode"] is False else "unknown")
        temp = _fmt_sensor_state(status, "temperature")
        hum = _fmt_sensor_state(status, "humidity")
        mot = _fmt_sensor_state(status, "motion")
        mq2 = _fmt_sensor_state(status, "mq2_voltage")
        return {
            "reply": (
                f"Relays ON: {on_txt}. Auto mode: {am_txt}. "
                f"Temp: {temp}, Humidity: {hum}, Motion: {mot}, MQ-2: {mq2} (indicator only)."
            )
        }

    if intent == "greeting":
        return {"reply": "Hi! I'm JUNE. Tell me which switch to toggle, ask for room status, or turn auto mode on or off."}

    if intent == "help":
        return {
            "reply": (
                "Try: 'turn on the light', 'turn off the fan', 'toggle relay 3', "
                "'turn off everything', 'turn on everything' (I'll ask first), "
                "'auto mode on', 'temperature', 'motion', 'mq2', or 'status'."
            )
        }

    return {
        "reply": (
            f"I didn't understand '{raw_text}'. Try 'turn on the light', 'fan off', "
            "'relay 3 toggle', 'all off', 'auto mode on', or 'status'."
        )
    }


# ---------------------------------------------------------------------------
# HTML Templates (Mobile-First, Dark Theme, Web Speech + Keyboard Voice)
# ---------------------------------------------------------------------------
LOGIN_HTML = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
  <meta name="theme-color" content="#0b1220">
  <title>JUNE Login · Ryvo</title>
  <style>
    :root {
      color-scheme: dark;
      --bg: #0b1220;
      --card: #111b2e;
      --border: #24324d;
      --text: #e6edf7;
      --muted: #93a4be;
      --accent: #38bdf8;
      --danger: #f87171;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      min-height: 100dvh;
      display: grid;
      place-items: center;
      background: radial-gradient(circle at top, #162440 0%, var(--bg) 55%);
      color: var(--text);
      font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif;
      padding: 16px;
    }
    .card {
      width: 100%;
      max-width: 380px;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 18px;
      padding: 24px;
      box-shadow: 0 20px 50px rgba(0,0,0,0.4);
    }
    h1 { margin: 0 0 6px; font-size: 1.6rem; letter-spacing: 0.04em; }
    p.sub { margin: 0 0 20px; color: var(--muted); font-size: 0.92rem; }
    label { display: block; font-size: 0.82rem; color: var(--muted); margin: 12px 0 6px; }
    input {
      width: 100%;
      padding: 12px 14px;
      border-radius: 10px;
      border: 1px solid var(--border);
      background: #0d1626;
      color: var(--text);
      font-size: 1rem;
    }
    input:focus { outline: 2px solid var(--accent); border-color: transparent; }
    button {
      margin-top: 18px;
      width: 100%;
      padding: 13px;
      border: 0;
      border-radius: 12px;
      background: var(--accent);
      color: #061322;
      font-weight: 700;
      font-size: 1rem;
      cursor: pointer;
    }
    button:disabled { opacity: 0.6; }
    .err {
      margin-top: 12px;
      color: var(--danger);
      font-size: 0.9rem;
      min-height: 1.2em;
    }
  </style>
</head>
<body>
  <form class="card" id="loginForm">
    <h1>JUNE</h1>
    <p class="sub">Ryvo Room 1 voice &amp; chat control. Sign in with your Ryvo credentials.</p>
    <label for="username">Username</label>
    <input id="username" name="username" autocomplete="username" autocapitalize="none" required>
    <label for="password">Password</label>
    <input id="password" name="password" type="password" autocomplete="current-password" required>
    <button id="submitBtn" type="submit">Sign In</button>
    <div class="err" id="err"></div>
  </form>
  <script>
    const form = document.getElementById('loginForm');
    const err = document.getElementById('err');
    const btn = document.getElementById('submitBtn');
    form.addEventListener('submit', async (e) => {
      e.preventDefault();
      err.textContent = '';
      btn.disabled = true;
      try {
        const res = await fetch('/api/login', {
          method: 'POST',
          headers: {'Content-Type': 'application/json'},
          body: JSON.stringify({
            username: document.getElementById('username').value.trim(),
            password: document.getElementById('password').value,
          }),
        });
        const data = await res.json().catch(() => ({}));
        if (!res.ok) {
          err.textContent = data.error || 'Login failed.';
        } else {
          window.location.href = '/';
        }
      } catch {
        err.textContent = 'Could not reach JUNE server.';
      } finally {
        btn.disabled = false;
      }
    });
  </script>
</body>
</html>
"""


APP_HTML = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
  <meta name="theme-color" content="#0b1220">
  <title>JUNE · Ryvo Room 1</title>
  <style>
    :root {
      color-scheme: dark;
      --bg: #0b1220;
      --panel: #111b2e;
      --panel2: #16233b;
      --border: #24324d;
      --text: #e6edf7;
      --muted: #93a4be;
      --accent: #38bdf8;
      --ok: #34d399;
      --warn: #fbbf24;
      --danger: #f87171;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      height: 100dvh;
      display: flex;
      flex-direction: column;
      background: var(--bg);
      color: var(--text);
      font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif;
    }
    header {
      display: flex;
      align-items: center;
      justify-content: space-between;
      padding: 10px 14px;
      padding-top: max(10px, env(safe-area-inset-top));
      background: var(--panel);
      border-bottom: 1px solid var(--border);
      gap: 8px;
    }
    .brand { display: flex; align-items: center; gap: 10px; }
    .dot { width: 10px; height: 10px; border-radius: 50%; background: var(--muted); }
    .dot.ok { background: var(--ok); box-shadow: 0 0 8px var(--ok); }
    .dot.bad { background: var(--danger); }
    .title { font-weight: 700; letter-spacing: 0.04em; }
    .subtitle { font-size: 0.72rem; color: var(--muted); }
    .hdr-actions { display: flex; gap: 6px; }
    .icon-btn {
      background: var(--panel2);
      color: var(--text);
      border: 1px solid var(--border);
      border-radius: 10px;
      padding: 7px 10px;
      font-size: 0.78rem;
      cursor: pointer;
    }
    .icon-btn.active { border-color: var(--accent); color: var(--accent); }
    .status-strip {
      display: flex;
      gap: 6px;
      overflow-x: auto;
      padding: 8px 12px;
      background: #0d1626;
      border-bottom: 1px solid var(--border);
      scrollbar-width: none;
    }
    .status-strip::-webkit-scrollbar { display: none; }
    .pill {
      flex: 0 0 auto;
      padding: 5px 10px;
      border-radius: 999px;
      background: var(--panel);
      border: 1px solid var(--border);
      font-size: 0.75rem;
      color: var(--muted);
      white-space: nowrap;
    }
    .pill.on { border-color: var(--ok); color: var(--ok); }
    .pill.warn { border-color: var(--warn); color: var(--warn); }
    main {
      flex: 1;
      overflow-y: auto;
      padding: 12px;
      display: flex;
      flex-direction: column;
      gap: 10px;
    }
    .msg {
      max-width: 86%;
      padding: 10px 14px;
      border-radius: 16px;
      line-height: 1.4;
      font-size: 0.95rem;
      word-wrap: break-word;
    }
    .msg.user {
      align-self: flex-end;
      background: #1d4ed8;
      color: #fff;
      border-bottom-right-radius: 4px;
    }
    .msg.bot {
      align-self: flex-start;
      background: var(--panel);
      border: 1px solid var(--border);
      border-bottom-left-radius: 4px;
    }
    .confirm-row {
      display: flex;
      gap: 8px;
      margin-top: 10px;
    }
    .btn-confirm, .btn-cancel {
      padding: 9px 14px;
      border-radius: 10px;
      border: 0;
      font-weight: 600;
      cursor: pointer;
      font-size: 0.88rem;
    }
    .btn-confirm { background: var(--warn); color: #1b1300; }
    .btn-cancel { background: #26344f; color: var(--text); }
    .chips {
      display: flex;
      gap: 6px;
      overflow-x: auto;
      padding: 6px 12px 2px;
      scrollbar-width: none;
    }
    .chips::-webkit-scrollbar { display: none; }
    .chip {
      flex: 0 0 auto;
      padding: 7px 11px;
      border-radius: 999px;
      border: 1px solid var(--border);
      background: var(--panel2);
      color: var(--text);
      font-size: 0.78rem;
      cursor: pointer;
    }
    .hint {
      padding: 4px 14px 0;
      font-size: 0.72rem;
      color: var(--muted);
    }
    footer {
      display: flex;
      gap: 8px;
      padding: 8px 12px;
      padding-bottom: max(10px, env(safe-area-inset-bottom));
      background: var(--panel);
      border-top: 1px solid var(--border);
    }
    #msgInput {
      flex: 1;
      padding: 11px 14px;
      border-radius: 12px;
      border: 1px solid var(--border);
      background: #0d1626;
      color: var(--text);
      font-size: 1rem;
    }
    #msgInput:focus { outline: 2px solid var(--accent); border-color: transparent; }
    .send-btn, .mic-btn {
      padding: 0 14px;
      border: 0;
      border-radius: 12px;
      font-weight: 700;
      cursor: pointer;
      font-size: 0.92rem;
    }
    .mic-btn { background: var(--panel2); color: var(--text); border: 1px solid var(--border); }
    .mic-btn.listening { background: var(--danger); color: #fff; border-color: var(--danger); }
    .mic-btn:disabled { opacity: 0.45; cursor: not-allowed; }
    .send-btn { background: var(--accent); color: #061322; }
  </style>
</head>
<body>
  <header>
    <div class="brand">
      <div class="dot" id="connDot"></div>
      <div>
        <div class="title">JUNE</div>
        <div class="subtitle" id="connText">Connecting to Ryvo Room 1…</div>
      </div>
    </div>
    <div class="hdr-actions">
      <button class="icon-btn" id="ttsBtn" title="Toggle spoken replies">Voice: ON</button>
      <button class="icon-btn" id="refreshBtn" title="Refresh status">Refresh</button>
      <button class="icon-btn" id="logoutBtn" title="Sign out">Logout</button>
    </div>
  </header>

  <div class="status-strip" id="statusStrip">
    <span class="pill">Loading…</span>
  </div>

  <main id="chat"></main>

  <div class="hint" id="micHint"></div>
  <div class="chips">
    <button class="chip" data-cmd="status">Status</button>
    <button class="chip" data-cmd="turn on the light">Light On</button>
    <button class="chip" data-cmd="turn off the light">Light Off</button>
    <button class="chip" data-cmd="turn on the fan">Fan On</button>
    <button class="chip" data-cmd="turn off the fan">Fan Off</button>
    <button class="chip" data-cmd="auto mode on">Auto On</button>
    <button class="chip" data-cmd="auto mode off">Auto Off</button>
    <button class="chip" data-cmd="turn off everything">All Off</button>
    <button class="chip" data-cmd="turn on everything">All On</button>
  </div>

  <footer>
    <button class="mic-btn" id="micBtn" type="button" title="Speak command">Mic</button>
    <input id="msgInput" type="text" placeholder="Type or tap keyboard mic…" enterkeyhint="send" autocomplete="off">
    <button class="send-btn" id="sendBtn" type="button">Send</button>
  </footer>

  <script>
    const chat = document.getElementById('chat');
    const input = document.getElementById('msgInput');
    const sendBtn = document.getElementById('sendBtn');
    const micBtn = document.getElementById('micBtn');
    const micHint = document.getElementById('micHint');
    const ttsBtn = document.getElementById('ttsBtn');
    const statusStrip = document.getElementById('statusStrip');
    const connDot = document.getElementById('connDot');
    const connText = document.getElementById('connText');

    let ttsEnabled = localStorage.getItem('june_tts') !== '0';
    function updateTtsBtn() {
      ttsBtn.textContent = ttsEnabled ? 'Voice: ON' : 'Voice: OFF';
      ttsBtn.classList.toggle('active', ttsEnabled);
    }
    updateTtsBtn();
    ttsBtn.addEventListener('click', () => {
      ttsEnabled = !ttsEnabled;
      localStorage.setItem('june_tts', ttsEnabled ? '1' : '0');
      updateTtsBtn();
      if (!ttsEnabled && window.speechSynthesis) window.speechSynthesis.cancel();
    });

    function speak(text) {
      if (!ttsEnabled || !('speechSynthesis' in window)) return;
      try {
        window.speechSynthesis.cancel();
        const u = new SpeechSynthesisUtterance(text);
        u.rate = 1.02;
        window.speechSynthesis.speak(u);
      } catch {}
    }

    function addMsg(role, text, confirmInfo = null) {
      const div = document.createElement('div');
      div.className = 'msg ' + role;
      const p = document.createElement('div');
      p.textContent = text;
      div.appendChild(p);
      if (confirmInfo) {
        const row = document.createElement('div');
        row.className = 'confirm-row';
        const yes = document.createElement('button');
        yes.className = 'btn-confirm';
        yes.textContent = 'Confirm: Turn All On';
        const no = document.createElement('button');
        no.className = 'btn-cancel';
        no.textContent = 'Cancel';
        const disableRow = () => { yes.disabled = true; no.disabled = true; row.style.opacity = '0.5'; };
        yes.addEventListener('click', async () => {
          disableRow();
          await sendConfirm(confirmInfo.token, true);
        });
        no.addEventListener('click', async () => {
          disableRow();
          await sendConfirm(confirmInfo.token, false);
        });
        row.appendChild(yes);
        row.appendChild(no);
        div.appendChild(row);
      }
      chat.appendChild(div);
      chat.scrollTop = chat.scrollHeight;
      if (role === 'bot') speak(text);
    }

    async function apiFetch(url, opts = {}) {
      const res = await fetch(url, opts);
      if (res.status === 401) {
        window.location.href = '/login';
        throw new Error('Unauthorized');
      }
      return res;
    }

    async function refreshStatus() {
      try {
        const res = await apiFetch('/api/status');
        const data = await res.json();
        connDot.className = 'dot ' + (data.reachable ? 'ok' : 'bad');
        connText.textContent = data.reachable ? 'Ryvo Room 1 online' : 'Ryvo Room 1 unreachable';
        statusStrip.innerHTML = '';
        const makePill = (txt, cls = '') => {
          const s = document.createElement('span');
          s.className = 'pill ' + cls;
          s.textContent = txt;
          statusStrip.appendChild(s);
        };
        if (data.auto_mode === true) makePill('Auto: ON', 'warn');
        else if (data.auto_mode === false) makePill('Auto: OFF');
        for (const r of Object.values(data.relays || {})) {
          const short = r.id === 'relay_1' ? 'Light' : (r.id === 'relay_2' ? 'Fan' : r.name);
          makePill(`${short}: ${r.on === true ? 'ON' : (r.on === false ? 'OFF' : '?')}`, r.on === true ? 'on' : '');
        }
        const t = data.sensors?.temperature?.state;
        if (t && t !== 'UNAVAILABLE' && t !== 'NA') makePill(`Temp: ${t}`);
        const h = data.sensors?.humidity?.state;
        if (h && h !== 'UNAVAILABLE' && h !== 'NA') makePill(`Hum: ${h}`);
        const m = data.sensors?.motion?.state;
        if (m && m !== 'UNAVAILABLE') makePill(`Motion: ${m}`, m === 'ON' ? 'warn' : '');
        const g = data.sensors?.mq2_voltage?.state;
        if (g && g !== 'UNAVAILABLE' && g !== 'NA') makePill(`MQ-2: ${g} (ind.)`);
      } catch {}
    }

    async function sendConfirm(token, approve) {
      try {
        const res = await apiFetch('/api/confirm', {
          method: 'POST',
          headers: {'Content-Type': 'application/json'},
          body: JSON.stringify({token, approve}),
        });
        const data = await res.json();
        addMsg('bot', data.reply || 'Done.');
        await refreshStatus();
      } catch {
        addMsg('bot', 'Could not reach JUNE server.');
      }
    }

    async function sendMessage(text) {
      const msg = (text || '').trim();
      if (!msg) return;
      input.value = '';
      addMsg('user', msg);
      try {
        const res = await apiFetch('/api/chat', {
          method: 'POST',
          headers: {'Content-Type': 'application/json'},
          body: JSON.stringify({message: msg}),
        });
        const data = await res.json();
        const confirmInfo = data.needs_confirmation ? {token: data.confirmation_token} : null;
        addMsg('bot', data.reply || 'Done.', confirmInfo);
        await refreshStatus();
      } catch {
        addMsg('bot', 'Could not reach JUNE server.');
      }
    }

    sendBtn.addEventListener('click', () => sendMessage(input.value));
    input.addEventListener('keydown', (e) => {
      if (e.key === 'Enter') {
        e.preventDefault();
        sendMessage(input.value);
      }
    });
    document.querySelectorAll('.chip').forEach((c) => {
      c.addEventListener('click', () => sendMessage(c.dataset.cmd));
    });
    document.getElementById('refreshBtn').addEventListener('click', refreshStatus);
    document.getElementById('logoutBtn').addEventListener('click', async () => {
      await fetch('/api/logout', {method: 'POST'});
      window.location.href = '/login';
    });

    // Voice recognition (Web Speech API) with automatic keyboard voice typing fallback
    const SpeechRec = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!window.isSecureContext) {
      micBtn.disabled = true;
      micHint.textContent = 'Browser mic needs HTTPS — use your phone keyboard mic button to voice-type, or start JUNE with --https.';
    } else if (!SpeechRec) {
      micBtn.disabled = true;
      micHint.textContent = 'This browser lacks Web Speech API — use your phone keyboard mic button for voice typing.';
    } else {
      const rec = new SpeechRec();
      rec.lang = 'en-IN';
      rec.interimResults = false;
      rec.maxAlternatives = 1;
      let listening = false;
      rec.onstart = () => { listening = true; micBtn.classList.add('listening'); micBtn.textContent = 'Stop'; };
      rec.onend = () => { listening = false; micBtn.classList.remove('listening'); micBtn.textContent = 'Mic'; };
      rec.onerror = (ev) => {
        micHint.textContent = 'Mic error (' + ev.error + '). You can still use your keyboard mic button.';
      };
      rec.onresult = (ev) => {
        const transcript = ev.results?.[0]?.[0]?.transcript || '';
        if (transcript) sendMessage(transcript);
      };
      micBtn.addEventListener('click', () => {
        if (listening) rec.stop();
        else { micHint.textContent = 'Listening…'; rec.start(); }
      });
    }

    addMsg('bot', "Hi, I'm JUNE. Ask me to control your switches, check sensors, or toggle auto mode.");
    refreshStatus();
    setInterval(refreshStatus, 10000);
  </script>
</body>
</html>
"""


# ---------------------------------------------------------------------------
# Starlette App Factory
# ---------------------------------------------------------------------------
def create_app(
    client: RyvoClient,
    auth_mgr: AuthManager,
    https_mode: bool = False,
) -> Starlette:
    def _client_ip(request: Request) -> str:
        return request.client.host if request.client else "unknown"

    def _current_sid(request: Request) -> str | None:
        return auth_mgr.verify_session_token(request.cookies.get(SESSION_COOKIE))

    async def index(request: Request) -> Response:
        if _current_sid(request) is None:
            return RedirectResponse(url="/login", status_code=302)
        return HTMLResponse(APP_HTML)

    async def login_page(request: Request) -> Response:
        if _current_sid(request) is not None:
            return RedirectResponse(url="/", status_code=302)
        return HTMLResponse(LOGIN_HTML)

    async def health(request: Request) -> Response:
        return JSONResponse({"ok": True, "service": "june"})

    def _same_origin_ok(request: Request) -> bool:
        origin = request.headers.get("origin")
        if not origin:
            return True
        parsed = urlparse(origin)
        host = request.headers.get("host", "")
        return bool(parsed.netloc) and parsed.netloc.lower() == host.lower()

    async def api_login(request: Request) -> Response:
        if not _same_origin_ok(request):
            return JSONResponse({"error": "Cross-origin request denied."}, status_code=403)
        ip = _client_ip(request)
        wait = auth_mgr.is_locked_out(ip)
        if wait > 0:
            return JSONResponse({"error": f"Too many failed logins. Try again in {wait}s."}, status_code=429)
        try:
            body = await request.json()
        except Exception:
            return JSONResponse({"error": "Invalid JSON body."}, status_code=400)
        if not isinstance(body, dict):
            return JSONResponse({"error": "JSON body must be an object."}, status_code=400)
        username = str(body.get("username", ""))
        password = str(body.get("password", ""))
        if not auth_mgr.verify_credentials(username, password):
            auth_mgr.record_failure(ip)
            return JSONResponse({"error": "Invalid username or password."}, status_code=401)
        auth_mgr.clear_failures(ip)
        token, _sid = auth_mgr.create_session_token()
        resp = JSONResponse({"ok": True})
        resp.set_cookie(
            SESSION_COOKIE,
            token,
            max_age=SESSION_TTL_SECONDS,
            httponly=True,
            samesite="lax",
            secure=https_mode,
        )
        return resp

    async def api_logout(request: Request) -> Response:
        if not _same_origin_ok(request):
            return JSONResponse({"error": "Cross-origin request denied."}, status_code=403)
        sid = _current_sid(request)
        if sid:
            auth_mgr.pop_confirmation(sid)
        resp = JSONResponse({"ok": True})
        resp.delete_cookie(SESSION_COOKIE, httponly=True, samesite="lax", secure=https_mode)
        return resp

    async def api_status(request: Request) -> Response:
        if _current_sid(request) is None:
            return JSONResponse({"error": "Unauthorized"}, status_code=401)
        status = await anyio.to_thread.run_sync(client.get_status)
        return JSONResponse(status)

    async def api_chat(request: Request) -> Response:
        if not _same_origin_ok(request):
            return JSONResponse({"error": "Cross-origin request denied."}, status_code=403)
        sid = _current_sid(request)
        if sid is None:
            return JSONResponse({"error": "Unauthorized"}, status_code=401)
        try:
            body = await request.json()
        except Exception:
            return JSONResponse({"error": "Invalid JSON body."}, status_code=400)
        if not isinstance(body, dict):
            return JSONResponse({"error": "JSON body must be an object."}, status_code=400)
        message = str(body.get("message", ""))[:400]
        result = await anyio.to_thread.run_sync(handle_chat_command, message, sid, client, auth_mgr)
        return JSONResponse(result)

    async def api_confirm(request: Request) -> Response:
        if not _same_origin_ok(request):
            return JSONResponse({"error": "Cross-origin request denied."}, status_code=403)
        sid = _current_sid(request)
        if sid is None:
            return JSONResponse({"error": "Unauthorized"}, status_code=401)
        try:
            body = await request.json()
        except Exception:
            return JSONResponse({"error": "Invalid JSON body."}, status_code=400)
        if not isinstance(body, dict):
            return JSONResponse({"error": "JSON body must be an object."}, status_code=400)
        token = str(body.get("token", ""))
        approve = bool(body.get("approve", False))
        popped = auth_mgr.pop_confirmation(sid, token=token)
        if popped is None:
            return JSONResponse({"reply": "Confirmation expired or invalid. Please ask again."}, status_code=409)
        if not approve:
            return JSONResponse({"reply": "Cancelled. I did not turn everything on."})
        reply, details = await anyio.to_thread.run_sync(_execute_all_relays, client, "turn_on")
        return JSONResponse({"reply": reply, "executed": "all_on", "details": details})

    routes = [
        Route("/", index, methods=["GET"]),
        Route("/login", login_page, methods=["GET"]),
        Route("/health", health, methods=["GET"]),
        Route("/api/login", api_login, methods=["POST"]),
        Route("/api/logout", api_logout, methods=["POST"]),
        Route("/api/status", api_status, methods=["GET"]),
        Route("/api/chat", api_chat, methods=["POST"]),
        Route("/api/confirm", api_confirm, methods=["POST"]),
    ]
    return Starlette(debug=False, routes=routes)


def main() -> None:
    parser = argparse.ArgumentParser(description="JUNE - Voice/chat controller for Ryvo Room 1")
    parser.add_argument("--host", default="0.0.0.0", help="Bind address (default: 0.0.0.0)")
    parser.add_argument("--port", type=int, default=None, help="Port (default: 8080 HTTP, 8443 HTTPS)")
    parser.add_argument("--node", default=os.environ.get("RYVO_NODE_URL", DEFAULT_NODE_URL), help="ESPHome node base URL")
    parser.add_argument("--secrets", type=pathlib.Path, default=DEFAULT_SECRETS_PATH, help="Path to secrets.yaml")
    parser.add_argument("--https", action="store_true", help="Serve over HTTPS using an auto-generated self-signed certificate")
    parser.add_argument("--certs-dir", type=pathlib.Path, default=DEFAULT_CERTS_DIR, help="Directory for self-signed TLS certs")
    args = parser.parse_args()

    port = args.port if args.port is not None else (8443 if args.https else 8080)
    creds = load_credentials(args.secrets)
    client = RyvoClient(args.node, creds["node_user"], creds["node_pass"])
    auth_mgr = AuthManager(creds["june_user"], creds["june_pass"])
    app = create_app(client, auth_mgr, https_mode=args.https)

    scheme = "https" if args.https else "http"
    lan_ips = [ip for ip in detect_lan_ips() if ip != "127.0.0.1"]
    print(f"JUNE starting on {scheme}://{args.host}:{port} -> Ryvo node {args.node}")
    print(f"Local URL:  {scheme}://127.0.0.1:{port}/")
    for ip in lan_ips:
        print(f"Phone URL:  {scheme}://{ip}:{port}/")
    print("Login with the username/password configured in firmware/nodes/secrets.yaml (or JUNE_USERNAME/JUNE_PASSWORD).")

    uvicorn_kwargs: dict[str, Any] = {
        "host": args.host,
        "port": port,
        "log_level": "info",
    }
    if args.https:
        cert_path, key_path = ensure_self_signed_cert(args.certs_dir)
        uvicorn_kwargs["ssl_certfile"] = str(cert_path)
        uvicorn_kwargs["ssl_keyfile"] = str(key_path)
        print(f"Using self-signed TLS cert: {cert_path}")
        print("On your phone, accept the self-signed certificate warning once to enable Web Speech mic access.")
    else:
        print("Note: plain HTTP may block the browser Mic button on phones; use keyboard voice typing or restart with --https.")

    uvicorn.run(app, **uvicorn_kwargs)


if __name__ == "__main__":
    main()

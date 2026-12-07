#!/usr/bin/env python3
"""A mock Home Assistant for developing, testing and screenshotting the plugin.

Serves the parts of Home Assistant the plugin uses, with a fictional home
(data/entities.json) instead of real devices, so tiles can be tapped freely:

    GET  /                          the frontend (just a placeholder page)
    GET  /api/                      API status            (token needed)
    GET  /api/states                all entity states     (token needed)
    GET  /api/config                the unit system, °C   (token needed)
    GET  /api/services              services per domain   (token needed)
    POST /api/services/<d>/<s>      call a service; changes the state as Home
                                    Assistant would       (token needed)
    GET  /api/websocket             the WebSocket API, with login and the
                                    frontend/get_icons command for entity icons
                                    (data/entity_icons.json), get_panels and
                                    lovelace/config for the dashboards
                                    (data/dashboards.json; "energy-overview" is
                                    one Home Assistant generates itself),
                                    frontend/get_translations (English state
                                    texts, data/translations.json),
                                    config/entity_registry/list_for_display,
                                    recorder/statistics_during_period,
                                    auth/current_user and
                                    auth/long_lived_access_token
    POST /auth/login_flow[/<id>]    logging in with a username and password:
                                    "demo"/"demo", or "mfa"/"mfa" with the
                                    two-factor code 123456
    POST /auth/token, /auth/revoke  the session a login ends with
    GET  /static/mdi/...            icon metadata, icon paths and icon list,
                                    for a curated set of icons (data/icons.json)
    GET  /local/<file>              pictures (data/images/, drawn by
                                    build_images.py), as Home Assistant serves
                                    its www folder: no token needed
    GET  /api/camera_proxy/<id>     a camera's snapshot, with the token of its
                                    entity_picture or the access token
    GET  /api/media_player_proxy/<id>  the speaker's artwork, by its track

and some controls for testing, which the real Home Assistant doesn't have:

    POST /mock/reset                put every entity back in its starting state
    POST /mock/outage/on            the API answers 503 from now on, as when
    POST /mock/outage/off           Home Assistant restarts; and back again
    POST /mock/user_data/<key>      set the demo user's frontend data (a JSON
                                    body), e.g. key "language" with
                                    {"language": "nl", "first_weekday": "monday",
                                    "time_format": "24"}, as the profile page does

Python 3 only, no packages. Run it where KOReader can reach it, e.g. in WSL:

    python3 scripts/mock_ha/mock_ha.py                    # http://127.0.0.1:8123
    python3 scripts/mock_ha/mock_ha.py --host 0.0.0.0     # also for an e-reader on the LAN

The token is "mock-token" unless --token says otherwise.
"""

import argparse
import base64
import copy
import hashlib
import json
import secrets
import struct
import sys
import time
import urllib.parse
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

DATA = Path(__file__).resolve().parent / "data"


def now_iso():
    return datetime.now(timezone.utc).isoformat()


def load_json(name):
    return json.loads((DATA / name).read_text(encoding="utf-8"))


class MockHome:
    """The fictional home: entity states, services and what calling them does."""

    # Domains whose turn_on / turn_off / toggle switch between "on" and "off".
    ON_OFF = {"light", "switch", "fan", "input_boolean", "media_player", "siren"}

    def __init__(self):
        self.start_states = load_json("entities.json")
        self.services = load_json("services.json")
        self.entity_icons = load_json("entity_icons.json")
        self.dashboards = load_json("dashboards.json")
        self.translations = {k: v for k, v in load_json("translations.json").items() if not k.startswith("_")}
        self.outage = False
        self.reset()

    def reset(self):
        stamp = now_iso()
        # The user's frontend data (frontend/get_user_data): none until set, as for
        # a user who never changed the profile's language and region settings.
        self.user_data = {}
        self.states = {}
        for entity in copy.deepcopy(self.start_states):
            entity.update(last_changed=stamp, last_updated=stamp,
                          context={"id": "mock", "parent_id": None, "user_id": None})
            if "media_position" in entity["attributes"]:
                entity["attributes"]["media_position_updated_at"] = stamp
            self.states[entity["entity_id"]] = entity

    def translations_for(self, language, category, integrations):
        """frontend/get_translations: the texts of a category for some integrations;
        English for languages the mock doesn't have, as Home Assistant falls back to."""
        texts = self.translations.get(language) or self.translations["en"]
        if isinstance(integrations, str):
            integrations = [integrations]
        wanted = set(integrations or [])
        # Keys look like component.<integration>.<category>.<...>
        return {key: text for key, text in texts.items()
                if key.split(".")[2] == category and (not wanted or key.split(".")[1] in wanted)}

    def display_entries(self):
        """config/entity_registry/list_for_display: the demo's entities, with the
        display precision of the temperature sensors."""
        entries = []
        for entity_id in self.states:
            entry = {"ei": entity_id, "pl": "demo"}
            if entity_id.endswith("_temperature"):
                entry["dp"] = 1 if entity_id.startswith("sensor.living_room") else 0
            entries.append(entry)
        return entries

    def panels(self):
        """The frontend panels (WebSocket get_panels): one per dashboard, plus a map and
        the calendar page (whose title the frontend translates)."""
        panels = {"map": {"component_name": "map", "url_path": "map", "title": "Map", "icon": "mdi:map",
                          "config": None, "require_admin": False},
                  "calendar": {"component_name": "calendar", "url_path": "calendar", "title": "calendar",
                               "icon": "mdi:calendar", "config": None, "require_admin": False}}
        for url_path, config in self.dashboards.items():
            default = url_path == "lovelace"
            panels[url_path] = {"component_name": "lovelace", "url_path": url_path,
                                "title": None if default else config.get("title"),
                                "icon": None if default else "mdi:view-dashboard",
                                "config": None if default else {"mode": "storage"},
                                "require_admin": False}
        return panels

    def dashboard(self, url_path):
        """A dashboard's configuration (WebSocket lovelace/config): (config, error code, message)."""
        config = self.dashboards.get(url_path or "lovelace")
        if config is None:
            return None, "config_not_found", f"Unknown config specified: {url_path}"
        if "strategy" in config:
            # Home Assistant generates this one; there's no stored configuration.
            return None, "config_not_found", "No config found."
        return config, None, None

    def history(self, entity_ids, start, end):
        """/api/history/period, minimal response: made-up history for numeric sensors
        (a daily curve with some wobble, ending at the current state, every 10
        minutes) and the current state for the rest."""
        import math
        end_t = datetime.fromisoformat(end).timestamp() if end else time.time()
        start_t = datetime.fromisoformat(start).timestamp() if start else end_t - 86400
        result = []
        for entity_id in entity_ids:
            entity = self.states.get(entity_id)
            if entity is None:
                continue
            states = []
            try:
                current = float(entity["state"])
            except ValueError:
                current = None
            if current is not None and "unit_of_measurement" in entity["attributes"]:
                seed = sum(map(ord, entity_id))
                amplitude = max(abs(current) * 0.15, 2.0)
                t = start_t
                while t < end_t:
                    day = 2 * math.pi * (t % 86400) / 86400
                    value = current + amplitude * (math.sin(day - seed) - math.sin(2 * math.pi * (end_t % 86400) / 86400 - seed))
                    value += 0.2 * amplitude * math.sin(t / 1700 + seed)
                    stamp = datetime.fromtimestamp(t, timezone.utc).isoformat()
                    states.append({"state": f"{value:.1f}", "last_changed": stamp})
                    t += 600
                states.append({"state": entity["state"], "last_changed": entity["last_changed"]})
            else:
                states.append({"state": entity["state"], "last_changed": entity["last_changed"]})
            states[0] = {"entity_id": entity_id, **states[0], "attributes": {}}
            result.append(states)
        return result

    def calendar_events(self, entity_id, start, end):
        """/api/calendars/<entity_id>: made-up events between start and end, in the
        local time zone, as Home Assistant sends them: a timed event's start and end
        as {"dateTime"}, a whole day's as {"date"} (the end day not included)."""
        if entity_id not in self.states or not entity_id.startswith("calendar."):
            return None
        local = datetime.now().astimezone().tzinfo
        start_t = datetime.fromisoformat(start).astimezone(local) if start else datetime.now(local)
        end_t = datetime.fromisoformat(end).astimezone(local) if end else start_t + timedelta(days=42)
        today = datetime.now(local).date()
        events = []

        def timed(day, h0, m0, h1, m1, summary, **extra):
            begin = datetime(day.year, day.month, day.day, h0, m0, tzinfo=local)
            finish = datetime(day.year, day.month, day.day, h1, m1, tzinfo=local)
            events.append({"summary": summary, "start": {"dateTime": begin.isoformat()},
                           "end": {"dateTime": finish.isoformat()}, **extra})

        def whole(day, days, summary, **extra):
            events.append({"summary": summary, "start": {"date": day.isoformat()},
                           "end": {"date": (day + timedelta(days=days)).isoformat()}, **extra})

        day = start_t.date()
        while day < end_t.date() + timedelta(days=1):
            weekday = day.weekday()  # Monday is 0
            if entity_id == "calendar.family":
                if weekday == 2:
                    timed(day, 18, 30, 19, 30, "Football practice", location="Sports park")
                if weekday == 4 and day.isocalendar()[1] % 2 == 0:
                    timed(day, 19, 0, 22, 0, "Dinner with Sam")
                if day.day == 10:
                    timed(day, 10, 15, 11, 0, "Dentist", location="Main Street 12")
                if day.day == 14:
                    whole(day, 1, "Alex's birthday")
                if day.day == 22:
                    whole(day, 5, "Holiday", description="Cabin in the woods")
                if day == today:
                    timed(day, 8, 0, 8, 30, "School run")
                    timed(day, 16, 0, 16, 45, "Piano lesson")
                    timed(day, 19, 30, 20, 0, "Call grandma")
            elif entity_id == "calendar.bins":
                if weekday == 0:
                    whole(day, 1, "Paper bin")
                if weekday == 3 and day.isocalendar()[1] % 2 == 1:
                    whole(day, 1, "Green bin")
            day += timedelta(days=1)
        return events

    def statistics(self, entity_ids, start, end, period, types):
        """recorder/statistics_during_period: the made-up history averaged per period,
        with the start and end of each period in milliseconds."""
        seconds = {"5minute": 300, "hour": 3600, "day": 86400, "week": 604800, "month": 2592000}.get(period, 3600)
        result = {}
        for states in self.history(entity_ids, start, end):
            buckets = {}
            for state in states:
                try:
                    value = float(state["state"])
                except ValueError:
                    continue
                t = datetime.fromisoformat(state["last_changed"]).timestamp()
                buckets.setdefault(int(t // seconds) * seconds, []).append(value)
            rows = []
            for begin in sorted(buckets):
                values = buckets[begin]
                row = {"start": begin * 1000, "end": (begin + seconds) * 1000}
                stats = {"mean": sum(values) / len(values), "min": min(values), "max": max(values),
                         "state": values[-1]}
                for stat in types or stats:
                    if stat in stats:
                        row[stat] = round(stats[stat], 2)
                rows.append(row)
            if rows:
                result[states[0]["entity_id"]] = rows
        return result

    def services_response(self):
        return [{"domain": domain, "services": {name: {"name": name, "fields": {}} for name in names}}
                for domain, names in self.services.items()]

    def call(self, domain, service, data):
        """Call a service. Returns the changed states, or None for an unknown service."""
        if service not in self.services.get(domain, []):
            return None
        ids = data.get("entity_id", [])
        if isinstance(ids, str):
            ids = [ids]
        changed = []
        for entity_id in ids:
            entity = self.states.get(entity_id)
            if entity is None or entity["state"] == "unavailable":
                continue
            # homeassistant.* acts on any entity as its own domain would.
            entity_domain = entity_id.split(".", 1)[0]
            old_state = entity["state"]
            new_state = self._new_state(entity_domain if domain == "homeassistant" else domain,
                                        service, entity["state"])
            stamp = now_iso()
            if new_state is not None and new_state != entity["state"]:
                entity["state"] = new_state
                entity["last_changed"] = stamp
            self._set_brightness(entity, data)
            self._set_media(entity, service, old_state, stamp)
            if "current_position" in entity["attributes"]:
                entity["attributes"]["current_position"] = 0 if entity["state"] == "closed" else 100
            if domain == "climate" and service == "set_temperature":
                for key in ("temperature", "target_temp_low", "target_temp_high"):
                    if key in data and key in entity["attributes"]:
                        entity["attributes"][key] = float(data[key])
            entity["last_updated"] = stamp
            changed.append(entity)
        return changed

    # The speaker's made-up playlist: title, artist, album; the artwork is data/images/album_<n>.jpg.
    PLAYLIST = [
        ("Harbour Lights", "The Quiet Rooms", "Low Tide"),
        ("Paper Kites", "Maple & Mile", "Small Hours"),
        ("Evergreen Line", "Northbound", "Long Way Round"),
    ]

    def _set_media(self, entity, service, old_state, stamp):
        """A media player's track and position: next and previous go through the playlist."""
        attributes = entity["attributes"]
        if "media_title" not in attributes:
            return
        titles = [track[0] for track in self.PLAYLIST]
        index = titles.index(attributes["media_title"]) if attributes["media_title"] in titles else 0
        if service in ("media_next_track", "media_previous_track"):
            index = (index + (1 if service == "media_next_track" else -1)) % len(self.PLAYLIST)
            attributes["media_title"], attributes["media_artist"], attributes["media_album_name"] = self.PLAYLIST[index]
            attributes["entity_picture"] = (f"/api/media_player_proxy/{entity['entity_id']}"
                                            f"?token=mockmediatoken&cache={index + 1}")
            attributes["media_position"] = 0
        elif old_state == "playing" and attributes.get("media_position_updated_at"):
            # Where it got to while playing, kept from now on.
            started = datetime.fromisoformat(attributes["media_position_updated_at"])
            played = (datetime.fromisoformat(stamp) - started).total_seconds()
            attributes["media_position"] = min(attributes.get("media_duration", 0),
                                               round(attributes.get("media_position", 0) + played))
        attributes["media_position_updated_at"] = stamp

    @staticmethod
    def _set_brightness(entity, data):
        """A dimmable light keeps its brightness while on (brightness_pct sets it), and has none while off."""
        attributes = entity["attributes"]
        if "supported_color_modes" not in attributes:
            return
        if entity["state"] != "on":
            attributes["brightness"] = None
        elif "brightness_pct" in data:
            attributes["brightness"] = round(float(data["brightness_pct"]) * 255 / 100)
        elif not attributes.get("brightness"):
            attributes["brightness"] = 255
        # A color temperature or a color, and the mode that goes with it.
        if entity["state"] == "on" and "color_temp_kelvin" in data:
            attributes["color_temp_kelvin"] = int(data["color_temp_kelvin"])
            attributes["color_mode"] = "color_temp"
        elif entity["state"] == "on" and "hs_color" in data:
            attributes["hs_color"] = [float(v) for v in data["hs_color"]]
            attributes["color_mode"] = "hs"
        if entity["state"] == "on" and data.get("effect") in attributes.get("effect_list", []):
            attributes["effect"] = data["effect"]

    def _new_state(self, domain, service, state):
        if domain in self.ON_OFF or domain == "script":
            if domain == "script":
                return "off"  # scripts here finish right away
            if service == "toggle":
                return "off" if state in ("on", "playing", "paused") else "on"
            if domain == "media_player" and service.startswith("media_"):
                if service == "media_play_pause":
                    return "paused" if state == "playing" else "playing"
                return {"media_play": "playing", "media_pause": "paused"}.get(service, state)
            return {"turn_on": "on", "turn_off": "off"}.get(service, state)
        if domain == "cover":
            if service == "toggle":
                return "closed" if state == "open" else "open"
            return {"open_cover": "open", "close_cover": "closed"}.get(service, state)
        if domain == "lock":
            return {"lock": "locked", "unlock": "unlocked", "open": "unlocked"}.get(service, state)
        if domain == "climate":
            return {"turn_on": "heat", "turn_off": "off"}.get(service, state)
        if domain == "vacuum":
            return {"start": "cleaning", "pause": "paused", "stop": "idle",
                    "return_to_base": "docked"}.get(service, state)
        if domain == "scene":
            return now_iso()  # a scene's state is when it was last activated
        return state


class MockAuth:
    """Logging in with a username and password, as Home Assistant's auth API does it."""

    USERS = {"demo": ("demo", None), "mfa": ("mfa", "123456")}  # username: (password, 2FA code)

    def __init__(self, token):
        self.tokens = {token}  # tokens the API accepts
        self.long_lived = {}   # client_name -> lifespan in days
        self.flows = {}        # flow_id -> { step, user }
        self.codes = {}        # authorization code -> username
        self.sessions = {}     # refresh token -> access token

    @staticmethod
    def form(step_id, flow_id, errors=None, schema=None):
        return {"type": "form", "flow_id": flow_id, "handler": ["homeassistant", None],
                "step_id": step_id, "errors": errors or {}, "data_schema": schema or [],
                "description_placeholders": None, "last_step": None, "preview": None}

    def start(self, data):
        if not str(data.get("client_id", "")).startswith("http") or \
                not isinstance(data.get("handler"), list) or data["handler"][:1] != ["homeassistant"]:
            return 400, {"message": "Invalid client id or handler"}
        flow_id = secrets.token_hex(8)
        self.flows[flow_id] = {"step": "init", "user": None}
        return 200, self.form("init", flow_id, schema=[{"name": "username", "type": "string"},
                                                        {"name": "password", "type": "string"}])

    def step(self, flow_id, data):
        flow = self.flows.get(flow_id)
        if flow is None:
            return 404, {"message": "Invalid flow specified"}
        if flow["step"] == "init":
            user = self.USERS.get(data.get("username"))
            if not user or user[0] != data.get("password"):
                return 200, self.form("init", flow_id, {"base": "invalid_auth"})
            flow["user"] = data["username"]
            if user[1]:
                flow["step"] = "mfa"
                return 200, self.form("mfa", flow_id, schema=[{"name": "code", "type": "string"}])
        elif flow["step"] == "mfa":
            if data.get("code") != self.USERS[flow["user"]][1]:
                return 200, self.form("mfa", flow_id, {"base": "invalid_code"})
        del self.flows[flow_id]
        code = secrets.token_hex(16)
        self.codes[code] = flow["user"]
        return 200, {"type": "create_entry", "flow_id": flow_id, "handler": ["homeassistant", None],
                     "version": 1, "result": code}

    def token(self, form):
        if form.get("grant_type") != "authorization_code" or form.get("code") not in self.codes:
            return 400, {"error": "invalid_request"}
        del self.codes[form["code"]]
        access, refresh = "session-" + secrets.token_hex(16), secrets.token_hex(32)
        self.sessions[refresh] = access
        self.tokens.add(access)
        return 200, {"access_token": access, "token_type": "Bearer", "refresh_token": refresh,
                     "expires_in": 1800, "ha_auth_provider": "homeassistant"}

    def revoke(self, form):
        access = self.sessions.pop(form.get("token"), None)
        self.tokens.discard(access)
        return 200, {}

    def create_long_lived(self, name, lifespan):
        if not name or not isinstance(lifespan, int):
            return None, "Invalid client_name or lifespan"
        if name in self.long_lived:
            return None, f"{name} already exists"
        self.long_lived[name] = lifespan
        token = "llat-" + secrets.token_hex(24)
        self.tokens.add(token)
        print(f"Created long-lived token {name!r}, valid for {lifespan} days", file=sys.stderr, flush=True)
        return token, None


class IconData:
    """Icons in the files Home Assistant's frontend serves under /static/mdi/."""

    def __init__(self):
        data = load_json("icons.json")
        self.version = data["version"]
        self.paths = {icon["name"]: icon["path"] for icon in data["icons"]}
        self.icon_list = [{"name": icon["name"], "keywords": icon["keywords"]} for icon in data["icons"]]

    def file(self, name):
        """The JSON for /static/mdi/<name>, or None."""
        if name == "iconMetadata.json":
            # One part holding every icon; the real one splits them alphabetically.
            return {"version": self.version, "parts": [{"file": "icons"}]}
        if name == "icons.json":
            return self.paths
        if name == "iconList.json":
            return self.icon_list
        return None


class Handler(BaseHTTPRequestHandler):
    server_version = "MockHomeAssistant/1.0"
    home: MockHome
    icons: IconData
    auth: MockAuth
    latency: float

    def _send(self, status, body, content_type="application/json"):
        if not isinstance(body, (bytes, str)):
            body = json.dumps(body, ensure_ascii=False)
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(status)
        text = content_type.startswith("text/") or content_type == "application/json"
        self.send_header("Content-Type", content_type + ("; charset=utf-8" if text else ""))
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _send_image(self, name):
        """A picture from data/images/, or 404."""
        file = DATA / "images" / Path(name).name
        if not file.is_file():
            return self._send(404, "404: Not Found", "text/plain")
        types = {".jpg": "image/jpeg", ".png": "image/png"}
        self._send(200, file.read_bytes(), types.get(file.suffix, "application/octet-stream"))

    def _authorized(self):
        header = self.headers.get("Authorization", "")
        if header.startswith("Bearer ") and header[7:] in self.auth.tokens:
            return True
        self._send(401, "401: Unauthorized", "text/plain")
        return False

    def _api_unavailable(self):
        if self.home.outage:
            self._send(503, "503: Service Unavailable", "text/plain")
            return True
        return False

    # --- WebSocket API (RFC 6455), just enough for login and a few commands ---

    WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"

    def _ws_send(self, message):
        payload = json.dumps(message, ensure_ascii=False).encode("utf-8")
        n = len(payload)
        if n < 126:
            header = struct.pack("!BB", 0x81, n)
        elif n < 65536:
            header = struct.pack("!BBH", 0x81, 126, n)
        else:
            header = struct.pack("!BBQ", 0x81, 127, n)
        self.wfile.write(header + payload)
        self.wfile.flush()

    def _ws_recv(self):
        """The next text message as JSON, or None when the client closes."""
        parts = []
        while True:
            head = self.rfile.read(2)
            if len(head) < 2:
                return None
            fin, opcode = head[0] & 0x80, head[0] & 0x0F
            n = head[1] & 0x7F
            if n == 126:
                n = struct.unpack("!H", self.rfile.read(2))[0]
            elif n == 127:
                n = struct.unpack("!Q", self.rfile.read(8))[0]
            mask = self.rfile.read(4) if head[1] & 0x80 else b"\0\0\0\0"
            payload = bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(n)))
            if opcode == 8:
                return None
            if opcode == 9:  # ping
                self.wfile.write(struct.pack("!BB", 0x8A, len(payload)) + payload)
                continue
            parts.append(payload)
            if fin:
                return json.loads(b"".join(parts) or b"{}")

    def _websocket(self):
        key = self.headers.get("Sec-WebSocket-Key", "")
        accept = base64.b64encode(hashlib.sha1((key + self.WS_GUID).encode()).digest()).decode()
        self.send_response(101, "Switching Protocols")
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.wfile.flush()
        self.close_connection = True

        self._ws_send({"type": "auth_required", "ha_version": "mock"})
        auth = self._ws_recv()
        if not auth or auth.get("type") != "auth" or auth.get("access_token") not in self.auth.tokens:
            self._ws_send({"type": "auth_invalid", "message": "Invalid access token or password"})
            return
        self._ws_send({"type": "auth_ok", "ha_version": "mock"})
        while (msg := self._ws_recv()) is not None:
            if msg.get("type") == "frontend/get_icons" and msg.get("category") == "entity_component":
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True,
                               "result": {"resources": self.home.entity_icons}})
            elif msg.get("type") == "frontend/get_translations":
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True,
                               "result": {"resources": self.home.translations_for(
                                   msg.get("language"), msg.get("category"), msg.get("integration"))}})
            elif msg.get("type") == "config/entity_registry/list_for_display":
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True,
                               "result": {"entity_categories": {}, "entities": self.home.display_entries()}})
            elif msg.get("type") == "recorder/statistics_during_period":
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True,
                               "result": self.home.statistics(msg.get("statistic_ids") or [], msg.get("start_time"),
                                                              msg.get("end_time"), msg.get("period"), msg.get("types"))})
            elif msg.get("type") == "auth/current_user":
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True,
                               "result": {"id": "mock-user", "name": "Demo", "is_owner": True, "is_admin": True,
                                          "credentials": [], "mfa_modules": []}})
            elif msg.get("type") == "frontend/get_user_data":
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True,
                               "result": {"value": self.home.user_data.get(msg.get("key"))}})
            elif msg.get("type") == "frontend/set_user_data":
                self.home.user_data[msg.get("key")] = msg.get("value")
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True, "result": None})
            elif msg.get("type") == "get_panels":
                self._ws_send({"id": msg.get("id"), "type": "result", "success": True,
                               "result": self.home.panels()})
            elif msg.get("type") == "lovelace/config":
                config, code, message = self.home.dashboard(msg.get("url_path"))
                if config is not None:
                    self._ws_send({"id": msg.get("id"), "type": "result", "success": True, "result": config})
                else:
                    self._ws_send({"id": msg.get("id"), "type": "result", "success": False,
                                   "error": {"code": code, "message": message}})
            elif msg.get("type") == "auth/long_lived_access_token":
                token, err = self.auth.create_long_lived(msg.get("client_name"), msg.get("lifespan"))
                if token:
                    self._ws_send({"id": msg.get("id"), "type": "result", "success": True, "result": token})
                else:
                    self._ws_send({"id": msg.get("id"), "type": "result", "success": False,
                                   "error": {"code": "invalid_format", "message": err}})
            else:
                self._ws_send({"id": msg.get("id"), "type": "result", "success": False,
                               "error": {"code": "unknown_command", "message": "Unknown command."}})

    def do_GET(self):
        time.sleep(self.latency)
        path = self.path.split("?", 1)[0]
        if path == "/api/websocket" and self.headers.get("Upgrade", "").lower() == "websocket":
            if not self._api_unavailable():
                self._websocket()
        elif path == "/":
            self._send(200, "<!doctype html><title>Mock Home Assistant</title>", "text/html")
        elif path.startswith("/local/"):
            self._send_image(path[len("/local/"):])
        elif path.startswith("/api/camera_proxy/"):
            entity = self.home.states.get(path[len("/api/camera_proxy/"):])
            query = urllib.parse.parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "")
            if not entity or not entity["entity_id"].startswith("camera."):
                self._send(404, "404: Not Found", "text/plain")
            elif (query.get("token") or [""])[0] == entity["attributes"].get("access_token") or self._authorized():
                self._send_image(entity["entity_id"].split(".", 1)[1] + ".jpg")
        elif path.startswith("/api/media_player_proxy/"):
            entity = self.home.states.get(path[len("/api/media_player_proxy/"):])
            query = urllib.parse.parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "")
            if not entity or "entity_picture" not in entity["attributes"]:
                self._send(404, "404: Not Found", "text/plain")
            elif (query.get("token") or [""])[0] == "mockmediatoken" or self._authorized():
                self._send_image(f"album_{(query.get('cache') or ['1'])[0]}.jpg")
        elif path.startswith("/static/mdi/"):
            data = self.icons.file(path[len("/static/mdi/"):])
            self._send(200, data) if data is not None else self._send(404, "404: Not Found", "text/plain")
        elif path.startswith("/api/"):
            if self._api_unavailable() or not self._authorized():
                return
            if path == "/api/":
                self._send(200, {"message": "API running."})
            elif path == "/api/config":
                self._send(200, {"unit_system": {"temperature": "°C", "length": "km", "mass": "g",
                                                 "volume": "L"}, "location_name": "Mock Home"})
            elif path == "/api/states":
                self._send(200, list(self.home.states.values()))
            elif path == "/api/services":
                self._send(200, self.home.services_response())
            elif path.startswith("/api/calendars/"):
                query = urllib.parse.parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "")
                entity_id = urllib.parse.unquote(path[len("/api/calendars/"):])
                events = self.home.calendar_events(entity_id, (query.get("start") or [None])[0],
                                                   (query.get("end") or [None])[0])
                if events is None:
                    return self._send(404, {"message": "Entity not found"})
                self._send(200, events)
            elif path.startswith("/api/history/period"):
                query = urllib.parse.parse_qs(self.path.split("?", 1)[1] if "?" in self.path else "",
                                              keep_blank_values=True)
                ids = [i for i in (query.get("filter_entity_id") or [""])[0].split(",") if i]
                if not ids:
                    return self._send(400, {"message": "filter_entity_id is missing"})
                start = urllib.parse.unquote(path[len("/api/history/period/"):]) or None
                end = (query.get("end_time") or [None])[0]
                self._send(200, self.home.history(ids, start, end))
            else:
                self._send(404, "404: Not Found", "text/plain")
        else:
            self._send(404, "404: Not Found", "text/plain")

    def do_POST(self):
        time.sleep(self.latency)
        path = self.path.split("?", 1)[0]
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""

        if path == "/mock/reset":
            self.home.reset()
            return self._send(200, {"message": "Reset."})
        if path.startswith("/mock/user_data/"):
            self.home.user_data[path[len("/mock/user_data/"):]] = json.loads(raw or b"null")
            return self._send(200, {"message": "Set."})
        if path in ("/mock/outage/on", "/mock/outage/off"):
            self.home.outage = path.endswith("/on")
            return self._send(200, {"outage": self.home.outage})

        # Logging in: unauthenticated, as in Home Assistant.
        if path.startswith("/auth/"):
            if path in ("/auth/token", "/auth/revoke"):
                form = {k: v[0] for k, v in urllib.parse.parse_qs(raw.decode("utf-8")).items()}
                return self._send(*(self.auth.token(form) if path == "/auth/token" else self.auth.revoke(form)))
            try:
                data = json.loads(raw or b"{}")
            except ValueError:
                return self._send(400, {"message": "Data should be valid JSON."})
            if path == "/auth/login_flow":
                return self._send(*self.auth.start(data))
            if path.startswith("/auth/login_flow/"):
                return self._send(*self.auth.step(path.rsplit("/", 1)[1], data))
            return self._send(404, "404: Not Found", "text/plain")

        parts = path.strip("/").split("/")
        if len(parts) != 4 or parts[:2] != ["api", "services"]:
            return self._send(404, "404: Not Found", "text/plain")
        if self._api_unavailable() or not self._authorized():
            return
        try:
            data = json.loads(raw or b"{}")
        except ValueError:
            return self._send(400, {"message": "Data should be valid JSON."})
        changed = self.home.call(parts[2], parts[3], data if isinstance(data, dict) else {})
        if changed is None:
            return self._send(400, {"message": f"Service {parts[2]}.{parts[3]} not found."})
        self._send(200, changed)

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (self.log_date_time_string(), fmt % args))


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--host", default="127.0.0.1", help="address to listen on (default 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8123, help="port (default 8123, as Home Assistant)")
    parser.add_argument("--token", default="mock-token", help='access token to accept (default "mock-token")')
    parser.add_argument("--latency", type=float, default=0.0, help="seconds to wait before each answer")
    args = parser.parse_args()

    Handler.home = MockHome()
    Handler.icons = IconData()
    Handler.auth = MockAuth(args.token)
    Handler.latency = args.latency

    server = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"Mock Home Assistant on http://{args.host}:{args.port} (token: {args.token})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()

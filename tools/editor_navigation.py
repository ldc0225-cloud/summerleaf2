"""Local, per-checkout handoff between the two desktop authoring tools."""
import atexit
import hashlib
import json
import os
from pathlib import Path
from queue import Empty, SimpleQueue
import secrets
import socket
import tempfile
import threading

APPS = {"editor", "studio"}


def _descriptor(root, app):
    if app not in APPS:
        raise ValueError(app)
    key = hashlib.sha256(os.path.normcase(str(Path(root).resolve())).encode()).hexdigest()[:24]
    return Path(tempfile.gettempdir()) / f"jjang-authoring-{key}-{app}.json"


class NavigationInbox:
    def __init__(self, root, app):
        self.path = _descriptor(root, app)
        self.token = secrets.token_hex(24)
        self.pending = SimpleQueue()
        self.sock = socket.socket()
        try:
            self.sock.bind(("127.0.0.1", 0))
            self.sock.listen(4)
            temp = self.path.with_name(self.path.name + "." + self.token)
            try:
                with temp.open("x", encoding="utf-8") as out:
                    json.dump({"port": self.sock.getsockname()[1], "token": self.token}, out)
                os.replace(temp, self.path)
            finally:
                temp.unlink(missing_ok=True)
        except OSError:
            self.sock.close()
            raise
        threading.Thread(target=self._listen, daemon=True).start()
        atexit.register(self.close)

    def _listen(self):
        while True:
            try:
                conn, _ = self.sock.accept()
            except OSError:
                return
            with conn:
                try:
                    conn.settimeout(0.25)
                    with conn.makefile("rb") as stream:
                        body = json.loads(stream.readline(8193))
                    if not isinstance(body, dict) or body.pop("token", None) != self.token:
                        continue
                    keys = ("event", "map", "instance", "target", "cam")
                    request = {k: body.get(k, "") for k in keys}
                    if all(isinstance(v, str) and len(v) <= 512 for v in request.values()):
                        self.pending.put(request)
                        conn.sendall(b"OK")
                except (OSError, ValueError):
                    continue

    def poll(self):
        try:
            return self.pending.get_nowait()
        except Empty:
            return None

    def close(self):
        self.sock.close()
        try:
            if json.loads(self.path.read_text(encoding="utf-8")).get("token") == self.token:
                self.path.unlink(missing_ok=True)
        except (OSError, ValueError, AttributeError):
            pass


def start_inbox(root, app):
    try:
        return NavigationInbox(root, app)
    except OSError:
        return None  # CLI launch still works if local handoff is unavailable.


def relay(root, app, **selection):
    try:
        descriptor = json.loads(_descriptor(root, app).read_text(encoding="utf-8"))
        wire = (json.dumps({"token": descriptor["token"], **selection}) + "\n").encode()
        with socket.create_connection(("127.0.0.1", int(descriptor["port"])), timeout=0.25) as sock:
            sock.sendall(wire)
            with sock.makefile("rb") as stream:
                return stream.read(2) == b"OK"
    except (KeyError, TypeError, OSError, ValueError):
        return False


def linked_event_ids(row):
    if not isinstance(row, dict):
        return []
    config = row.get("interact") or {}
    if not isinstance(config, dict):
        return []
    ids = [str(b.get("event_id") or "") for b in (config.get("bindings") or []) if isinstance(b, dict)]
    ids.append(str(config.get("event_id") or ""))
    return list(dict.fromkeys(eid for eid in ids if eid))

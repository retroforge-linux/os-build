"""The hosts this device joined: host id -> its name and last address. One Play Together tile each.

The id (Sunshine's uniqueid) is the durable key: a host's name and address are its owner's and change.
Moonlight keeps its own pairing state; this list is only which hosts the player sees a tile for, so
forgetting one here unpairs nobody (as on Nova-Deck), and joining it again needs no PIN.

The file is the player's, written whole (a temporary file renamed over it), so a reader never sees half
of it, and synced first, so a battery pull leaves the old file or the new one. What is read is believed
about nothing: it is checked row by row, as from the LAN. A file that cannot be used at all is moved
aside (`.bad`) by the next change instead of locking the list for good; reading it never does.
"""
import json
import os
import tempfile

from playtogether import api, join, userfile

MAX_FILE = 64 * 1024
MAX_HOSTS = 64


def path():
    config = os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config")
    return os.path.join(config, "retroforge", "playtogether-hosts.json")


def load(file):
    """{id: {name, address}}, or None when the file is there but cannot be used."""
    raw = userfile.read(file, os.getuid(), MAX_FILE)
    if raw is None:
        return None if os.path.lexists(file) else {}
    try:
        rows = json.loads(raw)
    except (ValueError, RecursionError):
        return None
    if not isinstance(rows, dict):
        return None
    return {key: {"name": api._text(row.get("name")), "address": join.valid_address(row.get("address")) or ""}
            for key, row in rows.items()
            if isinstance(key, str) and api.UUID.fullmatch(key) and isinstance(row, dict)}


def _save(file, rows):
    directory = os.path.dirname(file)
    try:
        os.makedirs(directory, mode=0o700, exist_ok=True)
        fd, tmp = tempfile.mkstemp(dir=directory, prefix=".playtogether-hosts.")
    except OSError:
        return False
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(rows, f, indent=1, sort_keys=True)
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, file)
        return True
    except OSError:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        return False


def _rows_to_change(file):
    """The rows to change, or None when the file is unusable and could not be moved aside."""
    rows = load(file)
    if rows is not None:
        return rows
    try:
        os.replace(file, file + ".bad")
    except OSError:
        return None
    return {}


def remember(file, uuid, name, address):
    if not isinstance(uuid, str) or not api.UUID.fullmatch(uuid):
        return False
    rows = _rows_to_change(file)
    if rows is None:
        return False
    if uuid not in rows and len(rows) >= MAX_HOSTS:
        return False
    return _save(file, {**rows, uuid: {"name": api._text(name), "address": join.valid_address(address) or ""}})


def forget(file, uuid):
    rows = _rows_to_change(file)
    if rows is None:
        return False
    return _save(file, {k: v for k, v in rows.items() if k != uuid})

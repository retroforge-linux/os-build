#!/usr/bin/env bash
# Offline check for Play Together's CLI, /usr/lib/retroforge/playtogether and its modules
# (rootfs/overlay/usr/lib/retroforge/python/playtogether). Ported from Nova-Deck's test-streaming.sh.
#
#   tests/test-playtogether.sh
#
# WHY THIS EXISTS. The CLI reads the host service's password and sends it to a local port, so a link
# planted in place of the password must not be followed. And it is what lets a person play on the
# device: a pairing reported as done when it was not, or a "Disconnect" that leaves the guest's pad
# plugged in, looks fine on the screen.
#
# So this drives the REAL client against a stub that speaks Sunshine's API over TLS with a
# self-signed certificate, and the file reader against every swap the user could make.
#
# WHAT IT CANNOT PROVE: Sunshine itself, Moonlight, systemd, and the OGUI page (test-plugin.sh).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIB="$ROOT/rootfs/overlay/usr/lib/retroforge"
CLI="$LIB/playtogether"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
export PYTHONPYCACHEPREFIX="$TMP/pyc"

PASS=0; FAIL=0
ok()  { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; }

[[ -x $CLI ]] || { echo "missing or not executable: $CLI" >&2; exit 1; }
for n in sunshine other; do
    openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/$n.key" -out "$TMP/$n.pem" -days 2 \
        -subj "/CN=Sunshine Gamestream Host" >/dev/null 2>&1 || { echo "openssl failed" >&2; exit 1; }
done

out=$(python3 - "$LIB" "$TMP" <<'PY'
import asyncio, base64, json, os, ssl, sys, time
lib, tmp = sys.argv[1:3]
sys.path.insert(0, os.path.join(lib, "python"))
from playtogether import api, sessions, unit, userfile

def check(name, got, want=True):
    print(("ok   " if got == want else "FAIL ") + name + ("" if got == want else f" (want {want!r}, got {got!r})"))

me = os.getuid()
P = lambda n: os.path.join(tmp, n)
def put(name, data, mode=0o600):
    with open(P(name), "wb") as f: f.write(data)
    os.chmod(P(name), mode)

# -- the file reader: what is sent is the file the service wrote
put("pw", b"secret\n")
check("reads a regular file the user owns", userfile.read(P("pw"), me, 256), b"secret\n")
os.symlink(P("pw"), P("link"))
check("refuses a symlink", userfile.read(P("link"), me, 256), None)
check("refuses another owner's file", userfile.read(P("pw"), me + 1, 256), None)
os.mkfifo(P("fifo"))
check("refuses a fifo, without blocking", userfile.read(P("fifo"), me, 256), None)
check("refuses a directory", userfile.read(tmp, me, 256), None)
check("refuses a file over the limit", userfile.read(P("pw"), me, 3), None)
check("a missing file is None", userfile.read(P("nope"), me, 256), None)
os.link(P("pw"), P("hard"))
check("refuses a file with a second name", userfile.read(P("pw"), me, 256), None)
os.unlink(P("hard"))

# -- the API client
UUID = "0B5A1F0E-1111-4222-8333-444455556666"; PID = "ab" * 16
class Stub:
    def __init__(self): self.reqs = []; self.over = {}; self.hang = False; self.clients = [{"uuid": UUID, "name": "max", "enabled": True}]
    async def handle(self, r, w):
        head = (await r.readuntil(b"\r\n\r\n")).decode().split("\r\n")
        method, path, _ = head[0].split(" ")
        hdr = {k.lower(): v for k, v in (h.split(": ", 1) for h in head[1:] if h)}
        body = await r.readexactly(int(hdr.get("content-length", 0)))
        self.reqs.append((method, path, hdr, json.loads(body) if body else None))
        if self.hang and body and not json.loads(body).get("enabled", True):
            await asyncio.sleep(2); w.close(); return
        status, data = self.over.get((method, path), (200, None))
        if data is None:
            data = {"/api/clients/list": {"named_certs": self.clients, "status": True},
                    "/api/pin": {"pairings": [{"id": PID, "name": "phone", "address": "10.0.0.2"}]} if method == "GET" else {"status": True}
                    }.get(path, {"status": True})
        raw = data if isinstance(data, bytes) else json.dumps(data).encode()
        w.write(b"HTTP/1.1 %d X\r\nContent-Length: %d\r\n\r\n" % (status, len(raw)) + raw)
        await w.drain(); w.close()

async def main():
    stub = Stub()
    sctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); sctx.load_cert_chain(P("sunshine.pem"), P("sunshine.key"))
    srv = await asyncio.start_server(stub.handle, "127.0.0.1", 0, ssl=sctx)
    port = srv.sockets[0].getsockname()[1]
    c = api.Client(uid=me, password_file=P("pw"), cert_file=P("sunshine.pem"), port=port)

    check("lists paired guests", await c.guests(), [{"uuid": UUID, "name": "max", "enabled": True}])
    m, p, h, b = stub.reqs[-1]
    check("authenticates as retroforge (sunshine-creds' user), newline stripped", h["authorization"], "Basic " + base64.b64encode(b"retroforge:secret").decode())
    check("sends no Origin or Referer, which Sunshine's CSRF check would want a token for", {"origin", "referer"} & set(h), set())
    check("lists pending pairings", await c.pending(), [{"id": PID, "address": "10.0.0.2"}])
    check("without the name the guest sent: every Moonlight sends the same one", "name" in (await c.pending())[0], False)

    check("pairs", await c.pair(PID, "1234", "Sam"), True)
    m, p, h, b = stub.reqs[-1]
    check("with Sunshine's field names, and the name the host gave", (m, p, b), ("POST", "/api/pin", {"pairing_id": PID, "pin": "1234", "name": "Sam"}))
    check("as JSON", h["content-type"], "application/json")
    stub.over[("POST", "/api/pin")] = (200, {"status": False})
    check("a wrong PIN is False, not an error", await c.pair(PID, "0000", "Sam"), False)
    del stub.over[("POST", "/api/pin")]

    n = len(stub.reqs)
    async def refused(coro):
        try: await coro
        except api.ApiError: return True
        return False
    for label, args in (("a short PIN", (PID, "123", "x")), ("a PIN with letters", (PID, "12a4", "x")),
                        ("other digits than 0-9", (PID, "١٢٣٤", "x")), ("a bad pairing id", ("../x", "1234", "x"))):
        check(f"refuses {label}", await refused(c.pair(*args)))
    check("refuses a bad uuid", await refused(c.disconnect("x/../y")))
    check("and none of those reached Sunshine", len(stub.reqs), n)

    check("refuses a guest who is no longer asking", await refused(c.pair("cd" * 16, "1234", "x")))
    check("without sending the PIN", [m for m, *_ in stub.reqs[n:]], ["GET"])
    async def named(raw):
        await c.pair(PID, "1234", raw)
        return stub.reqs[-1][3]["name"]
    check("a name cannot hide or turn text round", await named("S\u202ea\u200bm\x07 \n\n  2"), "Sam 2")
    sent = await named("日" * 99)
    check("a long non-Latin name still fits Sunshine's 128 bytes", (len(sent.encode()) <= 128, set(sent)), (True, {"日"}))
    check("no name: the guest is known by address", [await named(n) for n in ("", "\u200b", None)], ["Guest at 10.0.0.2"] * 3)
    check("a lone surrogate in a name is dropped", await named("a\ud800b"), "ab")

    stub.reqs.clear(); check("dismisses someone asking", await c.dismiss(PID), True)
    check("through Sunshine's own call", stub.reqs[-1][0:2] + (stub.reqs[-1][3],), ("DELETE", "/api/pin", {"pairing_id": PID}))
    check("refuses to dismiss a bad id", await refused(c.dismiss("x")))
    stub.reqs.clear(); check("disconnects", await c.disconnect(UUID), True)
    check("by blocking, which ends the session and removes the pad, then allowing again",
          [(p, b) for _, p, _, b in stub.reqs],
          [("/api/clients/update", {"uuid": UUID, "enabled": False}), ("/api/clients/update", {"uuid": UUID, "enabled": True})])
    stub.reqs.clear(); check("removes", await c.remove(UUID), True)
    check("by ending the session before unpairing", [(p, b) for _, p, _, b in stub.reqs],
          [("/api/clients/update", {"uuid": UUID, "enabled": False}), ("/api/clients/unpair", {"uuid": UUID})])
    stub.over[("POST", "/api/clients/update")] = (200, {"status": False}); stub.reqs.clear()
    check("a disconnect Sunshine refused says so", await c.disconnect(UUID), False)
    check("and does not go on to allow", len(stub.reqs), 1)
    stub.over.clear()
    # Sunshine ends the session inside the request: it can answer late, or not before we give up.
    stub.hang = True; stub.reqs.clear(); api.CHANGE_TIMEOUT, keep = 0.3, api.CHANGE_TIMEOUT
    check("a block whose answer never came is an error", await refused(c.disconnect(UUID)))
    check("but the guest is still allowed again", [b["enabled"] for *_, b in stub.reqs], [False, True])
    stub.reqs.clear(); check("a removal whose block never answered is an error", await refused(c.remove(UUID)))
    check("and does not unpair blindly, but allows the guest again", [(p, b["enabled"]) for _, p, _, b in stub.reqs], [("/api/clients/update", False), ("/api/clients/update", True)])
    api.CHANGE_TIMEOUT = keep; stub.hang = False
    check("a change waits longer than Sunshine's own 10 s limit on ending a session", api.CHANGE_TIMEOUT > 10)
    stub.reqs.clear(); check("allows a blocked guest", await c.allow(UUID), True)
    stub.over[("POST", "/api/clients/unpair")] = (200, {"status": False}); stub.reqs.clear()
    check("an unpair Sunshine refused is False", await c.remove(UUID), False)
    check("and leaves the guest allowed, not silently blocked", [(p, b.get("enabled")) for _, p, _, b in stub.reqs],
          [("/api/clients/update", False), ("/api/clients/unpair", None), ("/api/clients/update", True)])
    stub.over.clear()
    # A cancel (SIGTERM to the CLI) while Sunshine ends the session must not leave the guest blocked.
    stub.hang = True; stub.reqs.clear(); api.CHANGE_TIMEOUT, keep = 5, api.CHANGE_TIMEOUT
    t = asyncio.create_task(c.disconnect(UUID)); await asyncio.sleep(0.3); t.cancel(); await asyncio.wait({t}, timeout=5)
    check("a Disconnect cancelled mid-block allows the guest again", [b["enabled"] for *_, b in stub.reqs], [False, True])
    api.CHANGE_TIMEOUT = keep; stub.hang = False

    for label, over in (("a 401", (401, {})), ("a 500", (500, {})), ("not JSON", (200, b"<html>")),
                        ("a JSON list", (200, b"[]")), ("a nested answer", (200, b"[" * 200000)), ("an oversized answer", (200, b" " * (api.MAX_BODY + 1)))):
        stub.over[("GET", "/api/clients/list")] = over
        check(f"{label} is an error, never an empty list", await refused(c.guests()))
    stub.over[("GET", "/api/clients/list")] = (200, {"named_certs": [{"uuid": "bad", "name": 3}, {"uuid": UUID, "name": "x" * 999, "enabled": True}]})
    check("drops a malformed guest and caps the name", [(g["uuid"], len(g["name"])) for g in await c.guests()], [(UUID, 128)])
    stub.over.clear()

    for label, kw in (("another certificate on the port", {"cert_file": P("other.pem")}), ("no certificate file", {"cert_file": P("none")}),
                      ("no password file", {"password_file": P("none")}), ("a linked password file", {"password_file": P("link")})):
        n = len(stub.reqs)
        bad = api.Client(**{**dict(uid=me, password_file=P("pw"), cert_file=P("sunshine.pem"), port=port), **kw})
        check(f"{label}: refused", await refused(bad.guests()))
        check(f"{label}: no request sent", len(stub.reqs), n)
    srv.close()
    check("nothing listening is an error", await refused(c.guests()))

    # -- cancelling: the plugin must be able to stop during a pairing
    hang = await asyncio.start_server(lambda r, w: asyncio.sleep(60), "127.0.0.1", 0, ssl=sctx)
    hc = api.Client(uid=me, password_file=P("pw"), cert_file=P("sunshine.pem"), port=hang.sockets[0].getsockname()[1])
    t = asyncio.create_task(hc.pair(PID, "1234", "x")); await asyncio.sleep(0.3); t.cancel()
    done, _ = await asyncio.wait({t}, timeout=2)
    check("a pairing in flight can be cancelled", bool(done))
    hang.close()

asyncio.run(main())

# -- systemctl
async def systemctl():
    put("systemctl", b'#!/bin/sh\necho "$@" >> %s/calls\nexit ${RC:-0}\n' % tmp.encode(), 0o700)
    unit.SYSTEMCTL = P("systemctl")
    check("start reports success", await unit.start())
    check("stop reports success", await unit.stop())
    check("it only ever starts and stops the one unit", open(P("calls")).read().split("\n")[:2], ["start retroforge-sunshine.service", "stop retroforge-sunshine.service"])
    os.environ["RC"] = "1"; check("a failed start is reported", await unit.start(), False); del os.environ["RC"]
    put("slow", b"#!/bin/sh\necho $$ > %s/pid\nexec sleep 60\n" % tmp.encode(), 0o700); unit.SYSTEMCTL = P("slow")
    gone = lambda: not os.path.exists("/proc/" + open(P("pid")).read().strip())
    unit.CHANGE_TIMEOUT, keep = 0.4, unit.CHANGE_TIMEOUT
    check("a start that hangs is reported", await unit.start(), False); check("and its child is reaped", gone())
    unit.CHANGE_TIMEOUT = keep
    t = asyncio.create_task(unit.start()); await asyncio.sleep(0.4); t.cancel(); await asyncio.wait({t}, timeout=2)
    check("a cancelled start reaps its child too", gone())
asyncio.run(systemctl())

# -- the unit and the session count
S = lambda a, r="success": unit.parse(f"ActiveState={a}\nResult={r}\nMainPID=7\n")["state"]
check("unit states", [S("active"), S("inactive"), S("activating"), S("deactivating"), S("failed", "exit-code")], ["on", "off", "starting", "stopping", "failed"])
check("unreadable output is unknown, never off", unit.parse("")["state"], "unknown")
check("the main pid is read", unit.parse("ActiveState=active\nMainPID=7\n")["pid"], 7)
for tid, comm in (("1", "sunshine"), ("2", "session::video"), ("3", "session::audio"), ("4", "session::video")):
    os.makedirs(P(f"proc/7/task/{tid}")); open(P(f"proc/7/task/{tid}/comm"), "w").write(comm + "\n")
check("one session per session::video thread", sessions.count(7, P("proc")), 2)
check("a process that is gone has none", sessions.count(8, P("proc")), 0)
check("pid 0 is no process", sessions.count(0, P("proc")), 0)

# -- joining: discovery
from playtogether import join, hosts
line = lambda *e: json.dumps({"browserServiceData": [{"updateFlag": f, "family": 2, "name": n, "type": "_nvstream._tcp", "domain": "local", "ifindex": 2} for f, n in e]})
check("browsing keeps what is there at the end", join.parse_browse("\n".join([line(("added", "a"), ("added", "b")), line(("removed", "a")), "junk", "[]", ""])), ["b"])
check("a name that is not an instance is dropped", join.parse_browse(line(("added", "x" * 64), ("added", "a\nb"), ("added", ""), ("added", "--address=unixexec:path=/bin/sh"), ("added", "-h"))), [])
svc = lambda ip, port=47989: json.dumps({"type": "x", "data": [[[0, 0, port, "retroforge8.local", [[2, 2, ip]], "retroforge8.local"]], [], "n", "t", "local", 1]})
check("a resolved service gives its address", join.parse_service(svc([192, 168, 1, 217])), "192.168.1.217")
for label, text in (("loopback", svc([127, 0, 0, 1])), ("multicast", svc([224, 0, 0, 1])), ("unspecified", svc([0, 0, 0, 0])), ("link-local", svc([169, 254, 1, 1])),
                    ("a public address", svc([8, 8, 8, 8])), ("another port", svc([192, 168, 1, 2], 22)), ("a short address", svc([1, 2])), ("no JSON", "x"), ("no data", "{}")):
    check(f"a service answering with {label} is dropped: the LAN decides what it says", join.parse_service(text), None)
async def searching():
    put("tool", b"#!/bin/bash\nprintf '%s|' \"$@\" >> " + P("tcalls").encode() + b"; echo >> " + P("tcalls").encode() + b"\n" +
        b"case \"$*\" in *BrowseServices*) echo '" + line(("added", "a"), ("added", "b")).encode() + b"';; *ResolveService*' a '*) echo '" + svc([192, 168, 1, 217]).encode() + b"';; *) echo '" + svc([192, 168, 1, 66]).encode() + b"';; esac\n", 0o700)
    join.VARLINKCTL = join.BUSCTL = P("tool")
    async def info(address): return {"name": "FIT", "uuid": "92B19CB9-E03F-2E0B-0D97-0F1E37570B6B"}
    keep, join._serverinfo = join._serverinfo, info
    found = await join.discover()
    check("a host whose id another one copies is not replaced by it", sorted(h["address"] for h in found), ["192.168.1.217", "192.168.1.66"])
    check("this device is left out", [h["address"] for h in await join.discover("192.168.1.66")], ["192.168.1.217"])
    ran = open(P("tcalls")).read()
    check("a name from the LAN comes after the end of options", all("|--|" in l for l in ran.splitlines() if "ResolveService" in l), True)
    join._serverinfo = keep
asyncio.run(searching())
check("typed addresses are IPv4 and nothing else", [join.valid_address(a) for a in ("192.168.1.2", " 10.0.0.1 ", "127.0.0.1", "host", "1.2.3", "::1", "192.168.1.2; x", None, "-h", "8.8.8.8", "100.64.0.9")],
      ["192.168.1.2", "10.0.0.1"] + [None] * 8 + ["100.64.0.9"])
U2 = "92B19CB9-E03F-2E0B-0D97-0F1E37570B6B"
xml = lambda name, uid=U2: f'<?xml version="1.0"?><root status_code="200"><hostname>{name}</hostname><uniqueid>{uid}</uniqueid></root>'
check("a host says its name and id", join.parse_serverinfo(xml("KONKR Pocket FIT")), {"name": "KONKR Pocket FIT", "uuid": U2})
check("entities are decoded, hidden characters dropped", join.parse_serverinfo(xml("A &amp; B‮"))["name"], "A & B")
check("a bad id is no host", join.parse_serverinfo(xml("x", "../../etc")), None)
check("no XML parser runs on what the LAN sends", join.parse_serverinfo('<!DOCTYPE r [<!ENTITY a "aaaa">]>' + xml("&a;"))["name"], "&a;")

# -- joining: pairing, with a stub Moonlight
def moonlight(pair, paired_after=1):
    open(P("mcalls"), "w").close()
    put("moonlight", (f"""#!/bin/bash
echo "$QT_QPA_PLATFORM $*" >> {tmp}/mcalls
if [ "$1" = list ]; then n=$(grep -c ' list ' {tmp}/mcalls); [ "$n" -gt {paired_after} ] && exit 0; exit 255; fi
echo $$ > {tmp}/mpid
{pair}
exec sleep 60
""").encode(), 0o700)
async def pairing():
    join.MOONLIGHT = P("moonlight"); join.GRACE = 0.1
    alive = lambda: os.path.exists("/proc/" + open(P("mpid")).read().strip())
    ok_ = 'echo \'00:00:00 - Qt Info: Executing request: "https://h:47984/pair?x"\' >&2'
    moonlight(ok_); check("pairs", await join.pair("10.0.0.2", "1234"), None)
    calls = open(P("mcalls")).read().split("\n")
    check("asks first whether it is paired, then pairs, then asks again", [c.split()[1] for c in calls if c], ["list", "pair", "list"])
    check("with the PIN and the address, and never on a screen", calls[1], "offscreen pair 10.0.0.2 --pin 1234")
    check("every call is offscreen", {c.split()[0] for c in calls if c}, {"offscreen"})
    check("Moonlight, which never exits by itself, is stopped", alive(), False)
    moonlight(ok_, paired_after=0); check("a host already paired is paired", await join.pair("10.0.0.2", "1234"), None)
    check("without asking for a PIN again", " pair " in open(P("mcalls")).read(), False)
    moonlight(ok_, paired_after=9); check("believing the log is not enough", bool(await join.pair("10.0.0.2", "1234")))
    moonlight("echo '00:00:01 - Qt Critical: Incorrect PIN' >&2"); check("a wrong PIN says so", "PIN" in (await join.pair("10.0.0.2", "1234") or ""))
    check("and stops Moonlight too", alive(), False)
    async def quick(cmd):
        t = time.time(); moonlight(cmd); r = await join.pair("10.0.0.2", "1234"); return r or "", time.time() - t < 5
    req = 'echo \'00:00:00 - Qt Info: Executing request: "http://h:47989/pair?x"\' >&2; '
    r, fast = await quick(req + "echo '00:00:00 - Qt Warning: Request failed: 409 \"x\"' >&2")
    check("a host still holding the last attempt says so, at once", ("last attempt" in r, fast, alive()), (True, True, False))
    for label, cmd in (("another refused request", req + "echo '00:00:00 - Qt Warning: Request failed: 500 x' >&2"),
                       ("a failed stage", req + "echo '00:00:00 - Qt Critical: Failed pairing at stage #2' >&2"),
                       ("a host someone else is pairing", req + "echo '00:00:00 - Qt Critical: Server likely already pairing' >&2"),
                       ("an interception", req + "echo '00:00:00 - Qt Critical: MITM detected' >&2"),
                       ("a dropped connection", req + "echo '00:00:00 - Qt Warning: \"pair\" request failed with error: 1' >&2")):
        r, fast = await quick(cmd); check(f"{label} is a failure, at once, and not blamed on the PIN", (bool(r), "PIN" in r, fast), (True, False, True))
    moonlight("echo '00:00:00 - Qt Warning: Request failed: 404 x' >&2; " + ok_)
    check("a failed request before the pairing began is not the pairing's", await join.pair("10.0.0.2", "1234"), None)
    moonlight("exit 3"); check("a Moonlight that ends early is a failure", bool(await join.pair("10.0.0.2", "1234")))
    moonlight("true"); join.PAIR_LIMIT, keep = 0.6, join.PAIR_LIMIT
    check("a host that never answers times out", bool(await join.pair("10.0.0.2", "1234"))); join.PAIR_LIMIT = keep
    check("and stops Moonlight", alive(), False)
    moonlight("true"); t = asyncio.create_task(join.pair("10.0.0.2", "1234")); await asyncio.sleep(0.6); t.cancel(); await asyncio.wait({t}, timeout=5)
    check("a cancelled pairing stops Moonlight", alive(), False)
    moonlight("yes x | head -c 3000000; " + ok_); check("a lot of output does not stall it", await join.pair("10.0.0.2", "1234"), None)
asyncio.run(pairing())
check("Moonlight is told to die with the CLI", sum("preexec_fn=_die_with_parent" in l for l in open(join.__file__)), 2)
check("PINs are four digits", all(len(p) == 4 and p.isdigit() for p in (join.new_pin() for _ in range(300))))

# -- joining: the hosts this device has a tile for
H = P("cfg/retroforge/playtogether-hosts.json")
check("no file is no hosts", hosts.load(H), {})
check("a host is remembered", hosts.remember(H, U2, "FIT", "192.168.1.217"), True)
check("with its name and address", hosts.load(H), {U2: {"name": "FIT", "address": "192.168.1.217"}})
check("a bad id is refused", hosts.remember(H, "../x", "n", "192.168.1.2"), False)
check("an address the LAN made up is not kept", (hosts.remember(H, U2, "FIT", "8.8.8.8"), hosts.load(H)[U2]["address"]), (True, ""))
full = {f"92B19CB9-E03F-2E0B-0D97-{i:012X}": {"name": "n", "address": ""} for i in range(hosts.MAX_HOSTS)}
open(H, "w").write(json.dumps(full)); check("a full list takes no more", hosts.remember(H, "92B19CB9-E03F-2E0B-0D97-FFFFFFFFFFFF", "n", ""), False)
check("but still changes one it has", hosts.remember(H, list(full)[0], "new", "")); os.unlink(H); hosts.remember(H, U2, "FIT", "192.168.1.217")
check("forgets", (hosts.forget(H, U2), hosts.load(H))[1], {})
check("the file is private", oct(os.stat(H).st_mode & 0o777), "0o600")
check("no temporary file is left behind", [n for n in os.listdir(os.path.dirname(H)) if n.startswith(".")], [])
os.symlink(H, P("cfg/link.json")); check("a list that is a link is an error, never an empty list", hosts.load(P("cfg/link.json")), None)
open(H, "w").write("{broken"); check("a broken file is an error, never an empty list to overwrite", hosts.load(H), None)
check("reading it changes nothing", open(H).read(), "{broken")
check("the next change moves it aside instead of locking the list for good", (hosts.remember(H, U2, "n", ""), open(H + ".bad").read(), list(hosts.load(H))), (True, "{broken", [U2]))
open(H, "w").write(json.dumps({U2: {"name": "x‮"}, "bad": {"name": "y"}, UUID: 3})); check("rows that are not hosts are ignored, names cleaned", hosts.load(H), {U2: {"name": "x", "address": ""}})
os.environ["XDG_CONFIG_HOME"] = P("cfg"); check("the list is the player's, under XDG_CONFIG_HOME", hosts.path(), H)

# -- the CLI: what the page is told
import importlib.machinery, importlib.util, io, contextlib
loader = importlib.machinery.SourceFileLoader("ptcli", os.path.join(lib, "playtogether"))
spec = importlib.util.spec_from_loader("ptcli", loader); M = importlib.util.module_from_spec(spec); loader.exec_module(M)
class Fake:
    fail = False; result = True
    async def guests(self):
        if self.fail: raise api.ApiError("down")
        return []
    async def pending(self): return []
    async def disconnect(self, uuid): return self.result
    async def pair(self, *a): self.paired = a; return True
async def cli():
    fake = Fake(); M._client = lambda: fake; host = {"state": "off", "pid": 0}
    async def status(): return host
    M.unit.status = status; M.sessions.count = lambda pid: 3; M._address = lambda: "192.168.1.9"
    st = await M.host("status", [])
    check("off: the lists are unknown and nobody streams", (st["hosting"], st["ready"], st["guests"], st["streaming"], st["address"]), ("off", False, None, 0, "192.168.1.9"))
    host = {"state": "on", "pid": 7}; st = await M.host("status", [])
    check("on: empty lists are known to be empty", (st["ready"], st["guests"], st["pending"], st["streaming"]), (True, [], [], 3))
    fake.fail = True; st = await M.host("status", [])
    check("on but silent: unknown lists, and still the count", (st["ready"], st["guests"], st["streaming"]), (False, None, 3))
    fake.fail = False
    check("a change that worked has no problem", (await M.host("disconnect", [UUID]))["problem"], None)
    fake.result = False; check("a refused change says so", bool((await M.host("disconnect", [UUID]))["problem"]))
    await M.host("pair", [PID, "1234"]); check("a pairing without a name leaves the name to the client", fake.paired, (PID, "1234", ""))
    async def nostart(): return False
    M.unit.start = nostart; check("a start that failed says so", (await M.host("on", []))["problem"], "Hosting did not start")
    check("a bad verb or count is a usage error", [await M.host(v, a) for v, a in (("x", []), ("pair", [PID]), ("status", ["x"]))], [None] * 3)
    async def info(address): return {"name": "FIT", "uuid": U2, "address": address}
    async def pairs(address, pin): return None
    M.join.describe, M.join.pair = info, pairs
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf): await M.join_pair("192.168.1.217")
    lines = [json.loads(l) for l in buf.getvalue().splitlines()]
    check("a join prints the PIN first, then the outcome", (len(lines), lines[0]["host"]["uuid"], len(lines[0]["pin"]), lines[1]), (2, U2, 4, {"paired": True, "problem": None}))
    check("and the joined host gets its tile", M._hosts_list()["hosts"], [{"uuid": U2, "name": "FIT", "address": "192.168.1.217"}])
    async def wrong(address, pin): return "The PIN typed on the host was not this one"
    M.join.pair = wrong; buf = io.StringIO()
    with contextlib.redirect_stdout(buf): await M.join_pair("192.168.1.217")
    check("a failed join says why", json.loads(buf.getvalue().splitlines()[-1]), {"paired": False, "problem": "The PIN typed on the host was not this one"})
    for bad_address in ("127.0.0.1", "host", "8.8.8.8"):
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf): await M.join_pair(bad_address)
        check(f"'{bad_address}' is refused before anything runs, with no PIN", json.loads(buf.getvalue())["pin"], None)
asyncio.run(cli())
PY
) || bad "the CLI checks crashed"
while IFS= read -r line; do
    case $line in "ok   "*) ok "${line#ok   }" ;; "FAIL "*) bad "${line#FAIL }" ;; ?*) echo "$line" ;; esac
done <<<"$out"
[[ $(grep -c '^ok ' <<<"$out") -ge 140 ]] || bad "fewer checks ran than expected"

echo "the tile's command"
printf '#!/usr/bin/env bash\necho "$LIBVA_DRIVER_NAME $HAS_DESKTOP_ENVIRONMENT $*"\ncat /proc/self/oom_score_adj\n' >"$TMP/mlaunch"; chmod +x "$TMP/mlaunch"
U=92B19CB9-E03F-2E0B-0D97-0F1E37570B6B
streamed=$(RETROFORGE_MOONLIGHT="$TMP/mlaunch" "$CLI" join stream "$U" 2>&1)
[[ $(head -n1 <<<"$streamed") == "qcom 0 stream $U Desktop" ]] \
    && ok "streams the host by id, decoding on qcom, fullscreen" || bad "join stream does not start the stream as expected: $streamed"
# tests/test-oom.sh: every tile's launch starts its game where the OOM killer looks first.
[[ $(tail -n1 <<<"$streamed") == 900 ]] \
    && ok "Moonlight starts at oom_score_adj 900, the OOM killer's first choice, not the session's" \
    || bad "Moonlight's oom_score_adj is $(tail -n1 <<<"$streamed"), not 900"
for args in "join stream" "join stream --help" "join stream ../$U" "join stream $U extra" "host" "host status x" "nope x"; do
    # shellcheck disable=SC2086  # each case is meant to be split into words
    RETROFORGE_MOONLIGHT="$TMP/mlaunch" "$CLI" $args >/dev/null 2>&1; rc=$?
    [[ $rc -eq 2 ]] && ok "refuses '$args' as a usage error" || bad "'$args' exited $rc, not 2"
done

# The tile's one message about pairing is Moonlight's, and upstream sends the player to Moonlight's own window.
MOON="$ROOT/packages/moonlight-qt"
grep -q '^+.*in Play Together first' "$MOON"/patches/0001-*.patch && grep -q "^patches:.*$(cd "$MOON/patches" && ls 0001-*.patch)" "$MOON/source.pin" \
    && ok "a host that does not know this device points to Play Together" || bad "the refused tile sends the player to Moonlight"

echo "nothing enables the host"
grep -rqE 'systemctl.{0,40}(enable|--now)|"enable"' "$CLI" "$LIB/python/playtogether" \
    && bad "something enables the unit: hosting must never start at boot" || ok "nothing enables the unit"
grep -rqE '/home/(player|deck)|\b1000\b' "$CLI" "$LIB/python/playtogether" --include='*' \
    && bad "a literal home or uid: take them from the process" || ok "home and uid come from the process"

printf '\n%s: %d passed, %d failed\n' "$(basename "$0")" "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]

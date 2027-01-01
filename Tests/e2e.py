#!/usr/bin/env python3
"""Drives Cursed the way Cursor does, with stand-ins for both companies' servers.

usage: Tests/e2e.py path/to/cursed-test
"""
import getpass, gzip, http.server, json, re, socket, sqlite3, ssl, struct, subprocess, sys, tempfile, threading, time, uuid

bad = 0
def check(ok, what, detail=""):
    global bad
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"  {detail}"), flush=True)
    bad += not ok

# Protobuf, by hand: field(number, value)
def vi(n):
    out = b""
    while n > 127: out += bytes([n & 127 | 128]); n >>= 7
    return out + bytes([n])
def f(n, v):
    if isinstance(v, bool): v = int(v)
    if isinstance(v, int): return vi(n << 3) + vi(v)
    if isinstance(v, float): return vi(n << 3 | 1) + struct.pack("<d", v)
    if isinstance(v, str): v = v.encode()
    return vi(n << 3 | 2) + vi(len(v)) + v
def parse(b):
    i, out = 0, {}
    def num():
        nonlocal i
        v = s = 0
        while True:
            c = b[i]; i += 1; v |= (c & 127) << s; s += 7
            if c < 128: return v
    while i < len(b):
        k = num()
        if k & 7 == 0: v = num()
        elif k & 7 == 1: v = b[i:i+8]; i += 8
        else: n = num(); v = b[i:i+n]; i += n
        out.setdefault(k >> 3, []).append(v)
    return out
def value(v):
    if v is None: return f(1, 0)
    if isinstance(v, bool): return f(4, v)
    if isinstance(v, (int, float)): return f(2, float(v))
    if isinstance(v, str): return f(3, v)
    if isinstance(v, dict): return f(5, struct_(v))
    return f(6, b"".join(f(1, value(x)) for x in v))
def struct_(d): return b"".join(f(1, f(1, k) + f(2, value(v))) for k, v in d.items())

# A stand-in for Claude's servers
asked = []; betas = []
class Claude(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_HEAD(self): self.send_response(200); self.send_header("Content-Length", "0"); self.end_headers()
    do_GET = do_HEAD
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if not self.path.startswith("/v1/messages") or "count_tokens" in self.path or not body.get("stream"):
            data = b'{"input_tokens":1}'
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data); return
        asked.append(body); betas.append(self.headers.get("anthropic-beta", ""))
        last = [m for m in body["messages"] if m["role"] == "user"][-1]["content"]
        if "TOO LONG" in json.dumps(last):
            data = json.dumps({"type": "error", "error": {"type": "invalid_request_error", "message": "prompt is too long: 1000500 tokens > 1000000 maximum"}}).encode()
            self.send_response(400); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data); return
        if "BROKEN" in json.dumps(last):
            data = json.dumps({"type": "error", "error": {"type": "invalid_request_error", "message": "something broke"}}).encode()
            self.send_response(400); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data); return
        text = last if isinstance(last, str) else " ".join(b.get("text", "") for b in last)
        shell = next((t["name"] for t in body.get("tools", []) if t["name"].endswith("Shell")), None)
        ev = [("message_start", {"message": {"id": "msg_" + uuid.uuid4().hex, "type": "message", "role": "assistant", "model": body["model"], "content": [], "stop_reason": None, "stop_sequence": None, "usage": {"input_tokens": 11, "cache_read_input_tokens": 100, "cache_creation_input_tokens": 5, "output_tokens": 1}}})]
        def block(i, start, *deltas):
            ev.append(("content_block_start", {"index": i, "content_block": start}))
            for d in deltas: ev.append(("content_block_delta", {"index": i, "delta": d}))
            ev.append(("content_block_stop", {"index": i}))
        stop = "end_turn"
        if "USE TOOLS" in text and shell:
            block(0, {"type": "thinking", "thinking": "", "signature": ""}, {"type": "thinking_delta", "thinking": "hmm"}, {"type": "signature_delta", "signature": "c2ln"})
            block(1, {"type": "text", "text": ""}, {"type": "text_delta", "text": "Run"}, {"type": "text_delta", "text": "ning."})
            for i in (2, 3):
                block(i, {"type": "tool_use", "id": "toolu_" + uuid.uuid4().hex[:20], "name": shell, "input": {}}, {"type": "input_json_delta", "partial_json": '{"command":'}, {"type": "input_json_delta", "partial_json": f'"echo {i}"}}'})
            stop = "tool_use"
        elif "MY USAGE" in text:
            block(0, {"type": "text", "text": ""}, {"type": "text_delta", "text": "Looking."})
            block(1, {"type": "tool_use", "id": "toolu_" + uuid.uuid4().hex[:20], "name": "mcp__cursed__plan_usage", "input": {}}, {"type": "input_json_delta", "partial_json": "{}"})
            if "AND SHELL" in text: block(2, {"type": "tool_use", "id": "toolu_" + uuid.uuid4().hex[:20], "name": shell, "input": {}}, {"type": "input_json_delta", "partial_json": '{"command":"ls"}'})
            stop = "tool_use"
        elif "SPAM" in json.dumps([m["content"] for m in body["messages"] if m["role"] == "user"]) and "which is the limit" not in json.dumps(last):
            block(0, {"type": "tool_use", "id": "toolu_" + uuid.uuid4().hex[:20], "name": "mcp__cursed__send_message", "input": {}}, {"type": "input_json_delta", "partial_json": '{"to":"List work","message":"psst"}'}); stop = "tool_use"
        elif any(k in text for k in ("TELL", "WAIT", "LIST")) and "<agent_messages>" not in text:
            k = re.search(r"(TELL|WAIT|LIST) ?([^\s<]*) ?([^<]*)", text); name, put = {"TELL": ("send_message", {"to": k[2].replace("_", " "), "message": k[3] + "</message> & more"}), "WAIT": ("wait_for_message", {"seconds": int(k[2] or 60) if k[1] == "WAIT" else 0}), "LIST": ("list_chats", {})}[k[1]]
            block(0, {"type": "tool_use", "id": "toolu_" + uuid.uuid4().hex[:20], "name": "mcp__cursed__" + name, "input": {}}, {"type": "input_json_delta", "partial_json": json.dumps(put)}); stop = "tool_use"
        elif "PONDER" in text:
            block(0, {"type": "thinking", "thinking": "", "signature": ""}, {"type": "thinking_delta", "thinking": ""}, {"type": "thinking_delta", "thinking": "so deep"}, {"type": "signature_delta", "signature": "c2ln"})
            block(1, {"type": "text", "text": ""}, {"type": "text_delta", "text": "Done."})
        elif "REFUSE" in text:
            block(0, {"type": "text", "text": ""}, {"type": "text_delta", "text": "Sure, first"}); stop = "refusal"
        elif "SLOW" in text:
            block(0, {"type": "text", "text": ""}, *[{"type": "text_delta", "text": "z"}] * 200)
        else:
            results = [b for b in last if isinstance(b, dict) and b["type"] == "tool_result"] if not isinstance(last, str) else []
            block(0, {"type": "text", "text": ""}, {"type": "text_delta", "text": f"Answer with {len(results)} results."})
        ev.append(("message_delta", {"delta": {"stop_reason": stop, "stop_sequence": None, **({"stop_details": {"type": "refusal", "category": "cyber", "explanation": "This request was declined because it could enable cyber harm."}} if stop == "refusal" else {})}, "usage": {"output_tokens": 42}}))
        ev.append(("message_stop", {}))
        self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.send_header("Connection", "close"); self.end_headers()
        try:
            for kind, data in ev:
                self.wfile.write(f"event: {kind}\ndata: {json.dumps(dict(data, type=kind))}\n\n".encode()); self.wfile.flush()
                if "SLOW" in text: time.sleep(0.05)
                if "PONDER" in text and data.get("delta", {}).get("thinking") == "": time.sleep(2)
        except OSError: pass
        self.close_connection = True

# A stand-in for Cursor's servers
passed = []; live = set(); dropped = threading.Event()
class Cursor(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def setup(self): live.add(self); super().setup()
    def finish(self): live.discard(self); super().finish()
    def log_message(self, *a): pass
    def do_GET(self):
        # A WebSocket that Cursor's server keeps open after Cursor has gone.
        self.send_response(101); self.send_header("Upgrade", "websocket"); self.send_header("Connection", "Upgrade"); self.end_headers(); self.wfile.flush()
        self.rfile.read(1); time.sleep(30); self.close_connection = True
    def do_POST(self):
        if self.headers.get("Transfer-Encoding") == "chunked":
            body = b""
            while n := int(self.rfile.readline(), 16): body += self.rfile.read(n); self.rfile.readline()
            self.rfile.readline()
        else: body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        passed.append((self.path, self.headers, body))
        if self.path.endswith("AvailableModels"): data = gzip.compress(f(1, "gpt") + f(2, f(1, "gpt"))); extra = {"Content-Encoding": "gzip"}
        elif self.path.endswith("BootstrapStatsig"): data = f(1, json.dumps({"feature_gates": {"other": {"value": False}}, "hash_used": "djb2"})) + f(2, 7); extra = {}
        elif self.path.endswith("Slow"):
            # Answers only once the proxy hangs up on it.
            self.rfile.read(1); dropped.set(); return
        elif self.path.endswith("Chunky"):
            self.send_response(200); self.send_header("Transfer-Encoding", "chunked"); self.end_headers()
            for p in (b"one", b"two" * 30000): self.wfile.write(b"%x\r\n%s\r\n" % (len(p), p))
            self.wfile.write(b"0\r\n\r\n"); return
        else: data = b"cursor:" + body; extra = {}
        self.send_response(200); self.send_header("Content-Type", "application/proto"); self.send_header("Content-Length", str(len(data)))
        for k, v in extra.items(): self.send_header(k, v)
        self.end_headers(); self.wfile.write(data)

def serve(handler):
    s = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    s.daemon_threads = True
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s.server_port

home = tempfile.mkdtemp(prefix="cursed-test-")
# CURSED_OLD_ENGINE=1 OLD_ENGINE=path/to/package tries Claude Code 2.1.112, unpacked from npm, instead.
if "OLD_ENGINE" in __import__("os").environ:
    __import__("shutil").copytree(__import__("os").environ["OLD_ENGINE"], home + "/engine-2.1.112/package")
app = subprocess.Popen([sys.argv[1], "proxy", home, str(serve(Claude)), str(serve(Cursor))], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
port, feed_port = map(int, app.stdout.readline().split()[1:])
trust = ssl.create_default_context(cafile=home + "/ca.crt")

def connect(host="api2.cursor.sh"):
    s = socket.create_connection(("127.0.0.1", port), timeout=60)
    s.sendall(f"CONNECT {host}:443 HTTP/1.1\r\nHost: {host}:443\r\n\r\n".encode())
    got = b""
    while not got.endswith(b"\r\n\r\n"): got += s.recv(1)
    assert b" 200 " in got, got
    return trust.wrap_socket(s, server_hostname=host)

class Http:
    def __init__(self, host="api2.cursor.sh"): self.s = connect(host); self.r = self.s.makefile("rb")
    def post(self, path, body=b"", **headers):
        h = {"Host": "api2.cursor.sh", "Content-Length": len(body), "Authorization": "Bearer t", **headers}
        self.s.sendall(f"POST {path} HTTP/1.1\r\n".encode() + b"".join(f"{k.replace('_', '-')}: {v}\r\n".encode() for k, v in h.items()) + b"\r\n" + body)
        self.status = int(self.r.readline().split()[1]); self.h = {}
        while (line := self.r.readline()) != b"\r\n": k, v = line.decode().split(":", 1); self.h[k.lower()] = v.strip()
        if self.h.get("transfer-encoding") != "chunked": return self.r.read(int(self.h.get("content-length", 0)))
    def chunk(self):
        n = int(self.r.readline(), 16); d = self.r.read(n); self.r.readline(); return d

print("— the proxy")
h = Http()
check(h.post("/aiserver.v1.X/Echo", b"hi") == b"cursor:hi", "other requests reach Cursor")
check(h.post("/aiserver.v1.X/Echo", b"again") == b"cursor:again", "on a kept connection too")
h.post("/aiserver.v1.X/Chunky"); got = b""
while d := h.chunk(): got += d
check(got == b"one" + b"two" * 30000, "chunked answers arrive whole", len(got))
m = parse(h.post("/aiserver.v1.AiService/AvailableModels"))
check([x.decode() for x in m[1]] == ["gpt", "cursed-opus", "cursed-haiku"] and len(m[2]) == 3, "Claude joins Cursor's models", m[1])
check(parse(m[2][1])[17] == [b"Claude Opus 5.5"], "with its name")
sizes = [[parse(v)[2][0].decode() for v in parse(parse(parse(parse(x)[29][0])[4][0])[2][0])[1]] for x in m[2][1:]]
check(sizes == [["200K", "500K", "1M"], ["200K"]], "and the context sizes each can hold", sizes)
w = Http(); n = len(passed); w.post("/agent/v1/run", Upgrade="websocket", Connection="Upgrade")
check(w.status == 426 and len(passed) == n, "WebSocket chats are turned back to HTTP", w.status)
g = json.loads(parse(h.post("/aiserver.v1.AnalyticsService/BootstrapStatsig"))[1][-1])["feature_gates"]
check(sum(x["value"] for x in g.values()) == 2 and g["other"]["value"] is False, "the local loop is switched on", g)
check(Http("agentn.api5.cursor.sh").post("/Echo", b"x") == b"cursor:x", "other Cursor hosts work")
time.sleep(0.5); n = len(live); u = Http(); same = []
for i in range(40):
    u.s.sendall(b"POST /aiserver.v1.X/Echo HTTP/1.1\r\nHost: api2.cursor.sh\r\nTransfer-Encoding: chunked\r\n\r\n2\r\nhi\r\n0\r\n\r\n")
    while (line := u.r.readline()) != b"\r\n":
        if line.lower().startswith(b"content-length"): size = int(line.split(b":")[1])
    same.append(u.r.read(size) == b"cursor:hi")
time.sleep(0.5); check(all(same) and len(live) - n <= 1, "requests sent in chunks don't leave connections open", len(live) - n)
u.s.close(); u.r.close(); time.sleep(0.5); check(len(live) <= n, "nor does a client that's gone", (len(live), n))
v = Http(); v.s.sendall(b"POST /aiserver.v1.X/Slow HTTP/1.1\r\nHost: api2.cursor.sh\r\nContent-Length: 0\r\n\r\n")
time.sleep(0.5); v.s.close(); v.r.close()
check(dropped.wait(5), "a slow answer is let go of once Cursor gives up on it")
x = Http(); x.s.sendall(b"GET /ws-reachability-probe HTTP/1.1\r\nHost: api2.cursor.sh\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
check(b" 101 " in x.r.readline(), "WebSockets pass through")
x.s.close(); x.r.close(); time.sleep(7)
held = subprocess.run(["lsof", "-nP", "-a", "-p", str(app.pid), "-iTCP"], capture_output=True, text=True).stdout.count("FIN_WAIT_2")
check(held == 0, "and let go once Cursor leaves, though the server stays", held)
for hello in (b"", b"\x16\x03\x01\x00\x05hello"):
    t = socket.create_connection(("127.0.0.1", port)); t.sendall(b"CONNECT api2.cursor.sh:443 HTTP/1.1\r\nHost: api2.cursor.sh:443\r\n\r\n" + hello)
    time.sleep(0.3); t.close()
time.sleep(1)
held = subprocess.run(["lsof", "-nP", "-a", "-p", str(app.pid), "-iTCP"], capture_output=True, text=True).stdout.count("CLOSE_WAIT")
check(held == 0, "nor does Cursor leaving before the handshake", held)
n = len(passed); k = Http()
k.post("/aiserver.v1.AnalyticsService/TrackEvents", b"x", Content_Type="application/proto"); k.post("/tev1/v1/rgstr", b"{}", Content_Type="application/json")
check(len(passed) == n + 2, "telemetry reaches Cursor while it's allowed", len(passed) - n)
open(home + "/block telemetry", "w").close(); n = len(passed)
got = [k.post(p, b"x", Content_Type=t) for p, t in [("/aiserver.v1.AnalyticsService/TrackEvents", "application/proto"), ("/aiserver.v1.AnalyticsService/Batch", "application/connect+proto"), ("/tev1/v1/rgstr", "application/json")]]
check(len(passed) == n and k.status == 200 and got[0] == b"" and got[1] == b"\x02\x00\x00\x00\x02{}", "blocked, it's answered here and goes nowhere", (len(passed) - n, got))
check(parse(k.post("/aiserver.v1.AiService/AvailableModels"))[1][0] == b"gpt" and Http("metrics.cursor.sh").post("/api/1/envelope/", b"x") == b'{"success":true}' and len(passed) == n + 1, "while everything else still goes through", len(passed) - n)
t = socket.create_connection(("127.0.0.1", port)); t.sendall(b"CONNECT o1.ingest.sentry.io:443 HTTP/1.1\r\n\r\n")
check(b" 403 " in t.recv(100), "and crash reports can't reach Sentry"); t.close()
import os; os.remove(home + "/block telemetry")
s = socket.create_connection(("127.0.0.1", port)); s.sendall(b"GET / HTTP/1.1\r\nHost: localhost\r\n\r\n")
check(b" 400 " in s.recv(100), "a web page can't use it")

print("— a phone")
class Phone:
    """Follows the feed as the Android app does."""
    def __init__(self, name="Good phone", head=None):
        self.s = socket.create_connection(("127.0.0.1", feed_port), timeout=30); self.r = self.s.makefile("rb")
        self.s.sendall((head or f"GET /feed HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {'k' * 64}\r\nX-Phone: {name}\r\n\r\n").encode())
        self.status = int(self.r.readline().split()[1]); self.raw = b""; self.chats = {}; self.usage = None; self.kinds = []
        while self.r.readline() != b"\r\n": pass
    def follow(self):
        try:
            for line in self.r:
                self.raw += line; m = json.loads(line); k = m["type"]; self.kinds.append(k)
                if k == "all": self.chats = {c["id"]: c for c in m["chats"]}
                if k in ("all", "usage"): self.usage = m.get("usage") or self.usage
                if k == "new": self.chats[m["chat"]["id"]] = m["chat"]
                if k == "chat": c = self.chats[m["chat"]["id"]]; c.pop("problem", None); c.update(m["chat"])
                if k == "reply": self.chats[m["id"]]["replies"].append({"text": ""})
                if k == "text": self.chats[m["id"]]["replies"][-1]["text"] += m["text"]
        except (OSError, ValueError): pass
    def start(self): threading.Thread(target=self.follow, daemon=True).start(); return self
    def said(self, id): return [r["text"] for r in self.chats[id]["replies"]]
check(Phone(head="GET /feed HTTP/1.1\r\nHost: x\r\n\r\n").status == 404, "nothing without a key")
check(Phone(head=f"POST /feed HTTP/1.1\r\nHost: x\r\nAuthorization: Bearer {'k' * 64}\r\n\r\n").status == 404, "and nothing can be sent")
p = Phone("Bad phone"); p.follow(); check(p.kinds == ["waiting", "refused"], "a phone that isn't let in gets nothing", p.kinds)
phone = Phone().start(); time.sleep(1)
check(phone.kinds[:2] == ["waiting", "all"] and phone.usage and phone.usage["limits"][0]["percent"] == 26, "one that is gets the usage", phone.kinds)

print("— a chat")
LONG = "Runs a command. " * 300
TOOLS = [("Shell", LONG, {"jsonSchema": {"type": "object", "properties": {"command": {"type": "string", "minLength": 2}}, "required": ["command"]}})]
class Chat:
    def __init__(self, model="cursed-opus", conversation=None, context=None, parent=None, bare=None):
        self.id = str(uuid.uuid4()); self.seq = 0; self.up = Http(); self.down = Http(); self.conv = conversation or str(uuid.uuid4()); self.model = model
        # The answer is asked for before the chat's first message, as Cursor does.
        t = threading.Thread(target=lambda: self.down.post("/aiserver.v1.InferenceService/RunInferenceSSE", b"\0" + struct.pack(">I", len(f(1, self.id))) + f(1, self.id))); t.start()
        time.sleep(0.1)
        self.requested = f(1, model) + f(3, f(1, "reasoning") + f(2, "high")) + (f(3, f(1, "context") + f(2, context)) if context else b"")
        if bare is not None: self.requested = bare
        self.send(1, f(1, self.conv) + (f(2, parent) if parent else b"") + f(3, self.requested) + (f(6, "explore") if parent else b"")); t.join()
    def send(self, n, body):
        msg = f(n, body); wrap = f(1, msg.hex()) if self.seq % 2 else f(4, msg)
        r = self.up.post("/aiserver.v1.BidiService/BidiAppend", gzip.compress(wrap + f(2, f(1, self.id)) + (f(3, self.seq) if self.seq else b"")), Content_Encoding="gzip")
        assert self.up.status == 200 and r == b"", (self.up.status, r); self.seq += 1
    def frame(self):
        d = self.down.chunk()
        if not d: return None
        assert struct.unpack(">I", d[1:5])[0] == len(d) - 5
        return ("end", d[5:]) if d[0] == 2 else parse(d[5:])
    def ask(self, messages, purpose=0, tools=TOOLS):
        self.inv = str(uuid.uuid4())
        req = b"".join(f(1, x) for x in messages) + b"".join(f(2, f(1, n) + f(2, d) + f(3, struct_(p))) for n, d, p in tools) + f(7, self.requested)
        self.send(2, f(1, self.inv) + f(2, req) + (f(3, purpose) if purpose else b""))
    def answer(self):
        out = {"text": "", "thinking": "", "tools": [], "usage": None, "error": None, "pieces": {}, "whole": None, "long": None, "thoughts": []}
        while True:
            m = self.frame()
            if 4 in m:
                e = parse(m[4][0]); assert e[1] == [self.inv.encode()]
                if 2 in e: out["error"] = parse(e[2][0])[2][0].decode(); out["code"] = parse(e[2][0])[1][0]
                return out
            if 3 not in m: continue
            r = parse(parse(m[3][0])[2][0])
            if 1 in r: out["text"] += parse(r[1][0]).get(1, [b""])[0].decode()
            if 9 in r:
                piece = parse(r[9][0]); out["thinking"] += piece.get(1, [b""])[0].decode()
                out["thoughts"].append((time.time(), piece.get(1, [b""])[0].decode(), 3 in piece))
            if 4 in r: out["whole"] = parse(parse(r[4][0])[4][0])
            if 8 in r: out["long"] = parse(r[8][0])
            if 5 in r: out["usage"] = {k: v[0] for k, v in parse(r[5][0]).items()}
            if 2 in r:
                t = parse(r[2][0]); i = t[1][0].decode()
                if t[4] == [1]: out["tools"].append((i, t[2][0].decode(), t[3][0].decode()))
                else: out["pieces"][i] = out["pieces"].get(i, "") + t[3][0].decode()
def say(role, text): return f(1, role) + f(2, text)
def called(text, calls): return f(1, 2) + f(2, text) + b"".join(f(4, f(1, i) + f(2, n) + f(3, struct_(json.loads(a)))) for i, n, a in calls)
def results(calls): return f(1, 3) + f(6, b"".join(f(1, f(1, i) + f(2, n) + f(3, value(f"out of {a}"))) for i, n, a in calls))

c = Chat()
ready = c.frame(); check(2 in ready, "Cursor gets the go-ahead")
sums = parse(parse(ready[2][0])[5][0]); when = parse(sums[4][0])
check(parse(sums[1][0])[1] == parse(parse(ready[2][0])[1][0])[1] and sums[2] == [1] and sums[3][0] >= 500_000, "and is told which model sums chats up", sums)
check([struct.unpack("<d", when[k][0])[0] for k in (2, 4)] == [0.15, 0.15] and when[6] == [1], "and to do it with 15% left", when)
check(parse(ready[2][0]).get(7) == [1], "and to keep saying it's there, or it goes quiet for good", parse(ready[2][0]).keys())
c.send(5, b"")
H = [say(4, "You are Cursor's agent."), say(1, "USE TOOLS please")]
c.ask(H); a = c.answer()
check(a["error"] is None, "no error", a["error"])
check(a["text"] == "Running." and a["thinking"] == "hmm", "text and thinking stream through", a)
check([t[1:] for t in a["tools"]] == [("Shell", '{"command":"echo 2"}'), ("Shell", '{"command":"echo 3"}')], "tool calls reach Cursor by its own names", a["tools"])
check(all(a["pieces"].get(t[0]) == t[2] for t in a["tools"]), "piece by piece")
p = Chat(); p.frame(); p.ask([say(1, "PONDER this")]); b = p.answer(); t = b["thoughts"]
check([x[1:] for x in t] == [("", False), ("so deep", False), ("", True)] and t[1][0] - t[0][0] > 1.5 and b["text"] == "Done.", "Cursor hears that Claude is thinking before it hears what", b)
check(a["usage"] == {1: 11, 2: 42, 3: 100, 4: 5, 5: 200000}, "token counts", a["usage"])
if asked:
    q = asked[0]
    tool = next((t for t in q["tools"] if t["name"].endswith("Shell")), {})
    system = json.dumps(q["system"])
    print("     engine's tools:", [t["name"] for t in q["tools"]], "| model:", q["model"], "| effort:", q.get("output_config"), "| system", len(system), "bytes")
    check([t["name"] for t in q["tools"] if t is not tool] == ["mcp__cursed__list_chats", "mcp__cursed__plan_usage", "mcp__cursed__send_message", "mcp__cursed__wait_for_message"], "only Cursor's tools and Cursed's own are offered", [t["name"] for t in q["tools"]])
    check(tool.get("input_schema", {}).get("properties", {}).get("command", {}).get("minLength") == 2, "with their schemas", tool)
    check("You are Cursor's agent." in system and LONG.strip() in system, "the system prompt and long tool notes arrive")
    mine = [k for k in ("Downloads", "Bender", "Brewers", getpass.getuser()) if k in json.dumps(q)]
    check(not mine, "nothing of the user's own setup leaks in", mine)
    check("fallbacks" not in q and "fallback" not in betas[0], "Anthropic isn't asked to hand a declined request to another model", (q.get("fallbacks"), betas[0]))
H += [called(a["text"], a["tools"]), results(a["tools"])]
for _ in range(3): c.send(5, b"")
n = len(asked); c.ask(H); c.send(5, b""); a = c.answer()
check(a["text"] == "Answer with 2 results.", "results go back to the same conversation", a)
back = [b for m in asked[-1]["messages"] for b in m["content"] if isinstance(b, dict) and b.get("type") == "tool_result"]
check(sorted(json.dumps(b["content"]) for b in back) == sorted(json.dumps([{"type": "text", "text": 'out of {"command":"echo %d"}' % i}]) for i in (2, 3)) and len(asked) == n + 1, "each result matches its call", back)
H += [say(2, a["text"]), say(1, "Thanks, and now?")]
c.ask(H); a = c.answer()
check(a["text"] == "Answer with 0 results." and len(asked[-1]["messages"]) >= 5 and "conversation_so_far" not in json.dumps(asked[-1]), "the next message carries on", a)
c.send(4, f(1, 0) + f(2, 1)); last = None
while (x := c.frame()) is not None: last = x
check(last == ("end", b"{}"), "the run ends cleanly", last)

d = Chat(conversation=c.conv); d.frame(); H += [say(2, a["text"]), say(1, "A new turn")]
d.ask(H); a = d.answer()
check("conversation_so_far" not in json.dumps(asked[-1]) and a["error"] is None, "so does the next turn", a)
R = H[:2] + [say(2, "Something else"), say(1, "Rewound")]
d.ask(R); a = d.answer(); sent = json.dumps(asked[-1]["messages"])
check("conversation_so_far" in sent and "Something else" in sent and "Thanks, and now" not in sent, "a rewound chat starts over with its record", a)
d.ask([say(1, "Sum it up")], purpose=1, tools=[]); a = d.answer()
check(a["text"].startswith("Answer") and a["whole"][2] == [2] and a["whole"][3] == [a["text"].encode()], "summaries work, and come whole at the end", a)
n = len(asked); d.ask([say(1, "TOO LONG")], purpose=1, tools=[]); a = d.answer()
check(a["long"] and a["long"][3] == [1] and a["long"][5] == [2] and a["error"] is None and a["whole"] is None and len(asked) == n + 1, "one that's too long says so, and Cursor can send less", (a, len(asked) - n))
d.ask([say(1, "BROKEN")], purpose=1, tools=[]); a = d.answer()
check("something broke" in a["error"] and a["code"] == 10 and a["whole"] is None, "one that fails is called off, so the chat is kept", a)
n = len(asked); r = Chat(); r.frame(); r.ask([say(1, "REFUSE this")]); refused = r.answer()
check(refused["error"] is None and refused["text"].endswith("in Cursed's menu first.") and "\n\nSwitch the model to Opus 4.8 or start a new chat" in refused["text"] and "(cyber)" in refused["text"] and len(asked) == n + 1, "a declined request says so in the chat, and isn't tried on another model", (refused["error"], refused["text"], len(asked) - n))
d.ask(R + [say(2, "Answer with 0 results."), say(1, "SLOW")])
while True:
    m = d.frame()
    if 3 in m: break
t = time.time(); d.send(3, f(1, d.inv)); d.ask(R[:2]); a = d.answer()
check(a["text"] == "Running." and time.time() - t < 8, "stopping an answer works", a)
z = Chat(); z.frame()
z.ask([say(1, "USE TOOLS")]); a = a0 = z.answer()
z.ask([say(1, "[Previous conversation summary]: They picked blue"), say(1, "Paint it"), called("", a["tools"]), results(a["tools"])]); a = z.answer(); sent = json.dumps(asked[-1]["messages"])
check(a["error"] is None and a["text"].startswith("Answer") and "They picked blue" in sent and "Paint it" in sent and "Continue with what you were doing" in sent and "out of" in sent, "a chat summed up in the middle of a task carries on with it", (a, sent))
n = len(asked); z.ask([say(1, "[Previous conversation summary]: They picked blue"), say(1, "Paint it"), called("", a0["tools"]), results(a0["tools"]), say(2, a["text"]), say(1, "Nice")]); a = z.answer()
check("conversation_so_far" in json.dumps(asked[-1]) and json.dumps(asked[-1]["messages"]).count("conversation_so_far>") == 2 and len(asked[-1]["messages"]) > 2, "and then stays in the same conversation", a)
def latest(): return [b for b in asked[-1]["messages"][-1]["content"]]
NOTE = "<system_notification>Shell finished</system_notification>\n<user_query>Briefly inform the user</user_query>"
w = Chat(); w.frame(); W = [say(1, "USE TOOLS")]; w.ask(W); a = w.answer()
W += [called(a["text"], a["tools"]), results(a["tools"]), say(1, NOTE), say(1, "<user_query>Make it blue</user_query>"), say(1, "<user_query>And bigger</user_query>")]
n = len(asked); w.ask(W); a = w.answer(); inside = json.dumps([b for b in latest() if b["type"] == "tool_result"]); outside = json.dumps([b for b in latest() if b["type"] != "tool_result"])
check(a["text"] == "Answer with 2 results." and len(asked) == n + 1, "messages sent while Claude works arrive with the results", a)
check("Make it blue" in outside and "And bigger" in outside and "blue" not in inside and "bigger" not in inside, "but as the user's own, not as command output", latest())
check("Shell finished" in inside and "Shell finished" not in outside and "Briefly" not in outside, "and Cursor's notices don't pass for the user's", latest())
W += [say(2, a["text"]), say(1, "And after")]; w.ask(W); a = w.answer()
check(a["text"] == "Answer with 0 results." and "conversation_so_far" not in json.dumps(asked[-1]), "then the chat carries on", a)
w2 = Chat(); w2.frame(); w2.ask(W[:6]); a = w2.answer(); sent = " ".join(b.get("text", "") for m in asked[-1]["messages"] if m["role"] == "user" for b in m["content"] if isinstance(b, dict)); end = sent.find("</conversation_so_far>")
check(0 < sent.find("Shell finished") < end < sent.find("Make it blue"), "also when the chat has to start over", sent)
u = Chat(); u.frame(); U = [say(1, "MY USAGE")]; n = len(asked); u.ask(U); a = u.answer()
check(a["text"] == "Looking.\n\nAnswer with 1 results." and not a["tools"] and not a["error"], "Claude can look up plan usage without Cursor seeing it", a)
check(len(asked) == n + 2 and "usage numbers" in json.dumps(asked[-1]["messages"][-1]), "and gets an answer", asked[-1]["messages"][-1])
U += [say(2, a["text"]), say(1, "MY USAGE AND SHELL")]; u.ask(U); a = u.answer()
check([t[1:] for t in a["tools"]] == [("Shell", '{"command":"ls"}')] and "conversation_so_far" not in json.dumps(asked[-1]), "alongside Cursor's own tools", a)
U += [called(a["text"], a["tools"]), results(a["tools"])]; u.ask(U); a = u.answer()
check(a["text"] == "Answer with 2 results.", "and both results come back", a)
for model, size, want in ("cursed-opus", "1m", 1000000), ("cursed-haiku", "1m", 200000):
    b = Chat(model=model, context=size); b.frame(); b.ask([say(1, "hi")]); a = b.answer()
    check(a["usage"][5] == want, f"{model} asked for {size} gets {want}", a)
e = Chat(model="cursed-gone"); e.frame(); e.ask([say(1, "hi")]); a = e.answer()
check("switched off" in (a["error"] or ""), "a switched-off model says so", a)
passed.clear(); o = Http(); oid = str(uuid.uuid4()); body = f(4, f(1, f(1, "c") + f(3, f(1, "gpt")))) + f(2, f(1, oid))
check(o.post("/aiserver.v1.BidiService/BidiAppend", body) == b"cursor:" + body and passed[0][2] == body, "chats with Cursor's own models go to Cursor untouched")
check(o.post("/aiserver.v1.InferenceService/RunInferenceSSE", f(1, oid)) == b"cursor:" + f(1, oid), "and so do their answers")

k = Chat(parent=c.conv); k.frame(); k.ask([say(1, "Look into it")]); k.answer()

check(phone.chats[c.conv]["title"] == "USE TOOLS please", "a chat goes by its first question until it has a name")
db = sqlite3.connect(home + "/state.vscdb"); db.execute("CREATE TABLE cursorDiskKV (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB)")
db.execute("INSERT INTO cursorDiskKV VALUES (?, ?)", ("composerData:" + c.conv, json.dumps({"name": "Testing"}).encode())); db.execute("INSERT INTO cursorDiskKV VALUES (?, ?)", ("composerData:" + k.conv, "not json")); 
def picked(*settings): return b"".join(f(3, f(1, k) + f(2, v)) for k, v in settings)
def sizes(run, question, saved=None):
    g = Chat(bare=f(1, "cursed-opus") + picked(*run)); g.requested = f(1, "cursed-opus") + picked(*question)
    if saved: db.execute("INSERT INTO cursorDiskKV VALUES (?, ?)", ("composerData:" + g.conv, json.dumps({"modelConfig": {"selectedModels": [{"modelId": "cursed-opus", "parameters": saved}]}}))); db.commit()
    g.frame(); g.ask([say(1, "hi")]); a = g.answer(); return a["usage"][5], asked[-1].get("output_config", {}).get("effort")
low, big = ("reasoning", "low"), ("context", "500k")
check(sizes([low, big], []) == (500000, "low"), "settings missing from a question come from its run")
check(sizes([], [], [{"id": "context", "value": "500k"}, {"id": "reasoning", "value": "low"}]) == (500000, "low"), "or from what Cursor saved for the chat")
check(sizes([], [low, ("context", "1m")], [{"id": "context", "value": "500k"}]) == (1000000, "low"), "but the question's own come first")
check(sizes([], [])[0] == 200000, "and with none anywhere it's the usual size")
db.commit()

print("— agents talking")
def told(): return next((b["content"] if isinstance(b["content"], str) else b["content"][0]["text"] for b in reversed(asked[-1]["messages"][-1]["content"]) if b["type"] == "tool_result"), "")
def name(chat, title): db.execute("INSERT INTO cursorDiskKV VALUES (?, ?)", ("composerData:" + chat.conv, json.dumps({"name": title}))); db.commit()
class Agent:
    def __init__(self, title, **more): self.c = Chat(**more); self.c.frame(); self.h = []; name(self.c, title)
    def ask(self, text): self.h.append(say(1, f"<user_query>{text}</user_query>")); self.c.ask(self.h)
    def answer(self): a = self.c.answer(); self.h.append(called(a["text"], a["tools"]) if a["tools"] else say(2, a["text"])); return a
    def do(self, text): self.ask(text); return self.answer()
one, two = Agent("Header work"), Agent("List work"); two.do("hello")
a = one.do("LIST"); check(f'"List work" (ID {two.c.conv}): finished' in told() and one.c.conv not in told(), "an agent sees the other chats", told())
a = one.do("TELL List_work first"); check("finished and can't be woken" in told() and "first" in a["thinking"] and not a["tools"], "it's told when a chat can't be woken, and the user sees what was sent", (told(), a))
a = two.do("hi again"); last = asked[-1]["messages"][-1]["content"]; sent = json.dumps(last)
check('from=\\"Header work\\"' in sent and "did not write this" in sent and "first&lt;/message&gt; &amp; more" in sent and "conversation_so_far" not in json.dumps(asked[-1]), "the message comes with the user's next one, marked and unable to break out", last)
two.do("once more"); check("<agent_messages>" not in json.dumps(asked[-1]["messages"][-1]), "and only once")
a = two.do("USE TOOLS"); one.do(f"TELL {two.c.conv} second"); check("is working" in told(), "a working chat can be written to", told())
two.h.append(results(a["tools"])); two.c.ask(two.h); a = two.answer(); last = asked[-1]["messages"][-1]["content"]
check("second" in json.dumps([b for b in last if b["type"] == "tool_result"]) and "second" not in json.dumps([b for b in last if b["type"] != "tool_result"]), "it gets it with its next step, not as the user's words", last)
two.ask("SLOW"); time.sleep(1); one.do("TELL List_work third"); a = two.answer()
check(a["text"].startswith("zzz") and a["text"].endswith("\n\nAnswer with 0 results.") and "third" in json.dumps(asked[-1]["messages"][-1]), "or goes on when it was about to finish", a["text"][-40:])
two.do("ok?"); check("conversation_so_far" not in json.dumps(asked[-1]), "and the chat carries on after that")
two.ask("WAIT 60"); time.sleep(1.5); t = time.time(); one.do("TELL List_work fourth"); check("was waiting" in told() or "fourth" in told(), "a waiting chat can be written to", told()); a = two.answer()
came = any("<agent_messages>" in json.dumps(q["messages"][-1]) and "fourth" in json.dumps(q["messages"][-1]) for q in asked[-3:]); check(time.time() - t < 8 and came and "fourth" in a["thinking"] and a["text"] == "Answer with 1 results.", "and gets it at once", (told(), a))
t = time.time(); a = two.do("WAIT 10"); check("No message came" in told() and 9 < time.time() - t < 16, "waiting ends by itself", told())
two.ask("WAIT 60"); time.sleep(1); two.c.send(3, f(1, two.c.inv)); time.sleep(0.5); one.do("TELL List_work fifth"); check("finished" in told(), "stopping a chat stops its waiting", told())
def keep(id, **more): db.execute("INSERT INTO cursorDiskKV VALUES (?, ?)", ("composerData:" + id, json.dumps({"modelConfig": {"modelName": "cursed-opus"}, **more}))); db.commit()
old = str(uuid.uuid4()); keep(old, name="Project orientation", workspaceIdentifier={"configPath": {"fsPath": "/x/Leopard Website.code-workspace"}}); keep("sub", name="A subagent", subagentInfo={"a": 1})
one.do("LIST"); check(f'"Project orientation" (ID {old}), in the project "Leopard Website": finished' in told() and "A subagent" not in told(), "chats from before Cursed was opened are there too, with their projects", told())
one.do("TELL Project_orientation sixth"); again = Agent("Project orientation", conversation=old); again.do("hello"); got = json.dumps([m for m in asked[-1]["messages"] if m["role"] == "user"]); check("sixth" in got and "Header work" in got, "and get their messages", got)
one.do("TELL Nobody x"); check("no chat called that" in told(), "a wrong name says so", told())
one.do("TELL Header_work x"); check("no chat called that" in told() or "this chat" in told(), "it can't write to itself", told())
n = len(asked); a = Agent("Chatty").do("SPAM"); check(len(asked) - n == 22 and "which is the limit" in told(), "there's a limit to how much they chat", (len(asked) - n, told()))

print("— what the phone saw")
time.sleep(3)
check(phone.chats[k.conv].get("parent") == c.conv and "parent" not in phone.chats[c.conv], "a subagent is tied to its chat", phone.chats[k.conv])
check(phone.said(c.conv)[:2] == ["Running.\n\nAnswer with 2 results.", "Answer with 0 results."], "Claude's replies, one for each question", phone.said(c.conv))
check(phone.chats[c.conv]["title"] == "Testing" and phone.chats[c.conv]["model"] == "Opus 5.5", "with Cursor's name for it and the model", phone.chats[c.conv])
check(not [k for k in (b"hmm", b"echo", b"out of", b"Sum it up", b"You are Cursor") if k in phone.raw], "but no thinking, tools or side jobs")
check(phone.said(u.conv)[0] == "Looking.\n\nAnswer with 1 results.", "a usage lookup reads on from what came before it", phone.said(u.conv))
late = Phone().start(); time.sleep(0.5)
check([late.said(i) for i in late.chats] == [phone.said(i) for i in late.chats] and len(late.chats) == len(phone.chats), "a phone that joins late sees the same")
check([late.chats[i]["busy"] for i in (b.conv, u.conv)] == [False, False], "and which chats are done")

app.stdin.close(); app.wait(10)
print("all good" if not bad else f"{bad} failed"); sys.exit(bool(bad))

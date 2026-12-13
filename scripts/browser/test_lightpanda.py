#!/usr/bin/env python3
"""Local subprocess fixtures: no installed browser, Node, or network download needed."""
import importlib.util
import json
import os
from pathlib import Path
import select
import signal
import socket
import subprocess
import sys
import tempfile
import time
import unittest

SOURCE = Path(__file__).with_name("lightpanda-mcp.py")
SELF = str(Path(__file__).resolve())


def load():
    spec = importlib.util.spec_from_file_location("lightpanda_mcp", SOURCE)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def event(root, kind, **values):
    fd = os.open(str(Path(root) / "events"), os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
    try:
        os.write(fd, (json.dumps(dict(kind=kind, pid=os.getpid(), **values)) + "\n").encode())
    finally:
        os.close(fd)


def fixture_lp(root, behavior, args):
    event(root, "lp-start", args=args, telemetry=os.getenv("LIGHTPANDA_DISABLE_TELEMETRY"),
          group=os.getpgrp())
    if behavior == "fail":
        print("fixture startup failure", file=sys.stderr, flush=True)
        return 2
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        server.bind(("127.0.0.1", int(args[args.index("--port") + 1])))
        server.listen()
    except OSError:
        print("address already in use", file=sys.stderr, flush=True)
        return 3

    def stop(signum, frame):
        event(root, "lp-stop")
        if behavior != "stubborn":
            raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop)
    if behavior != "silent":
        print("INFO server running address=127.0.0.1", file=sys.stderr, flush=True)
    while True:
        conn, _ = server.accept()
        with conn:
            conn.sendall(str(os.getpid()).encode())


def fixture_mcp(root, args):
    event(root, "mcp-start", args=args, group=os.getpgrp())
    port = int(args[args.index("--cdp-endpoint") + 1].rsplit(":", 1)[1])
    output = Path(args[args.index("--output-dir") + 1])
    pending, buffer = [], b""
    while True:
        now = time.monotonic()
        for due, message in pending[:]:
            if due <= now:
                print(json.dumps(message), flush=True)
                pending.remove((due, message))
        ready, _, _ = select.select([sys.stdin], [], [], 0.01)
        if not ready:
            continue
        data = os.read(sys.stdin.fileno(), 65536)
        if not data:
            return 0
        buffer += data
        while b"\n" in buffer:
            line, buffer = buffer.split(b"\n", 1)
            message = json.loads(line)
            event(root, "upstream-message", message=message)
            if "method" not in message:
                continue
            method = message["method"]
            if "id" not in message:
                continue
            result = {"echo": message}
            delay = 0
            if method == "tools/list":
                result = {"tools": [{"name": "browser_navigate"}, {"name": "browser_close"}]}
            elif method == "tools/call":
                name = message["params"]["name"]
                arguments = message["params"].get("arguments", {})
                delay = arguments.get("delay", 0)
                lp = None
                try:
                    with socket.create_connection(("127.0.0.1", port), timeout=0.1) as conn:
                        lp = int(conn.recv(64))
                except OSError:
                    pass
                event(root, "call", id=message["id"], name=name, lp=lp)
                if arguments.get("crash"):
                    return 9
                if arguments.get("close_stream"):
                    os.close(sys.stdout.fileno())
                    select.select([], [], [], 2)
                    return 0
                if "filename" in arguments or arguments.get("automatic"):
                    destination = Path(arguments["filename"]) if "filename" in arguments else output / "auto.txt"
                    destination.parent.mkdir(parents=True, exist_ok=True)
                    destination.write_text("requested artifact")
                result = {"content": [{"type": "text", "text": str(lp)}],
                          "isError": bool(arguments.get("error"))}
            pending.append((time.monotonic() + delay,
                            {"jsonrpc": "2.0", "id": message["id"], "result": result}))


class Harness:
    def __init__(self, case, **options):
        self.case = case
        self.temp = tempfile.TemporaryDirectory(prefix="lp-", dir="/tmp")
        case.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.workspace = self.root / "workspace"
        self.workspace.mkdir()
        self.state = self.root / "state"
        self.buffer = b""
        self.messages = []
        self.proc = subprocess.Popen([sys.executable, "-I", "-B", SELF, "supervisor",
                                      str(self.root), json.dumps(options)], cwd=self.workspace,
                                     stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE, start_new_session=True)
        case.addCleanup(self.close)
        self.wait(lambda: list(self.state.glob("*/metadata.json")) or self.proc.poll() is not None)
        case.assertIsNone(self.proc.poll(), self.proc.stderr.read().decode() if self.proc.poll() is not None else "")
        self.run_dir = next(self.state.glob("*/metadata.json")).parent
        self.wait(lambda: any(e["kind"] == "mcp-start" for e in self.events()))

    def events(self, kind=None):
        try:
            rows = (self.root / "events").read_text().splitlines()
        except FileNotFoundError:
            rows = []
        values = [json.loads(row) for row in rows]
        return [v for v in values if kind is None or v["kind"] == kind]

    def wait(self, predicate, timeout=4):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            result = predicate()
            if result:
                return result
            select.select([], [], [], 0.01)
        self.case.fail("condition timed out; events=" + repr(self.events()))

    def send(self, message):
        self.proc.stdin.write((json.dumps(message) + "\n").encode())
        self.proc.stdin.flush()

    def call(self, identity, name="browser_navigate", **arguments):
        self.send({"jsonrpc": "2.0", "id": identity, "method": "tools/call",
                   "params": {"name": name, "arguments": arguments}})

    def recv(self, identity, timeout=4):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            for message in self.messages:
                if message.get("id") == identity:
                    self.messages.remove(message)
                    return message
            readable, _, _ = select.select([self.proc.stdout], [], [], 0.02)
            if readable:
                data = os.read(self.proc.stdout.fileno(), 65536)
                self.case.assertTrue(data, "supervisor closed protocol stream")
                self.buffer += data
                while b"\n" in self.buffer:
                    line, self.buffer = self.buffer.split(b"\n", 1)
                    self.messages.append(json.loads(line))
        self.case.fail("response timed out for " + repr(identity))

    def sync(self, identity="sync"):
        self.send({"jsonrpc": "2.0", "id": identity, "method": "ping"})
        return self.recv(identity)

    def barrier(self):
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as control:
            control.connect(str(self.run_dir / "control.sock"))
            control.send(b"cleanup")
        # The non-tool ping proves that the event loop ran after the datagram.
        self.sync("barrier-" + str(time.monotonic()))

    def dead(self, pid):
        try:
            os.kill(pid, 0)
            return False
        except ProcessLookupError:
            return True

    def close(self):
        if self.proc.poll() is None:
            self.proc.stdin.close()
            try:
                self.proc.wait(timeout=4)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        for stream in (self.proc.stdin, self.proc.stdout, self.proc.stderr):
            stream.close()
        for child in self.events():
            if child["kind"] in ("lp-start", "mcp-start") and not self.dead(child["pid"]):
                # Test-owned fixture processes only, even when testing a broken supervisor.
                try:
                    os.killpg(child["pid"], signal.SIGKILL)
                except ProcessLookupError:
                    pass


class SupervisorTests(unittest.TestCase):
    def setUp(self):
        self.module = load()  # The first RED must be the missing supervisor, not a fixture typo.

    def hook(self, payload, **kwargs):
        # Identity/liveness are real; the test runner stands in for a host executable.
        table = self.module.process_table()
        table[os.getpid()]["comm"] = "copilot"
        self.module.cleanup_hook(payload, processes=table, parent_pid=os.getpid(), **kwargs)

    def test_nested_host_without_registry_never_cleans_outer_host(self):
        h = Harness(self)
        h.call(1)
        h.recv(1)
        table = self.module.process_table()
        table[os.getpid()]["comm"] = "claude"
        # A local fixture child is an inner host, with no registered MCP of its own.
        child = subprocess.Popen(["/bin/sleep", "10"])
        try:
            table.update(self.module.process_table())
            table[os.getpid()]["comm"] = "claude"
            table[child.pid]["comm"] = "/local/bin/copilot"
            self.module.cleanup_hook({"hook_event_name": "Stop"}, state_root=h.state,
                                     processes=table, parent_pid=child.pid)
            h.sync()
            self.assertFalse(h.dead(h.events("lp-start")[-1]["pid"]))
            # With an inner registry, only that owner is notified, never the outer one.
            metadata = h.run_dir / "metadata.json"
            record = json.loads(metadata.read_text())
            record["owner"] = {"pid": child.pid, "start": table[child.pid]["start"]}
            metadata.write_text(json.dumps(record))
            self.module.cleanup_hook({}, event="agentStop", state_root=h.state,
                                     processes=table, parent_pid=child.pid)
            h.wait(lambda: h.dead(h.events("lp-start")[-1]["pid"]))
        finally:
            child.terminate()
            child.wait()

    def test_initialize_and_tool_listing_do_not_launch_lightpanda(self):
        h = Harness(self)
        h.send({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}})
        self.assertIn("result", h.recv(1))
        h.send({"jsonrpc": "2.0", "id": 2, "method": "tools/list"})
        self.assertEqual(h.recv(2)["result"]["tools"][0]["name"], "browser_navigate")
        self.assertFalse(h.events("lp-start"))
        args = h.events("mcp-start")[0]["args"]
        for flag, value in (("--idle-timeout", "0"), ("--file-paths", "absolute"),
                            ("--timeout-navigation", "60000"), ("--timeout-action", "5000")):
            self.assertEqual(args[args.index(flag) + 1], value)
        self.assertIn("--isolated", args)
        self.assertNotIn("--ignore-roots", args)
        self.assertEqual(h.state.stat().st_mode & 0o777, 0o700)
        self.assertEqual(h.run_dir.stat().st_mode & 0o777, 0o700)
        self.assertLess(len(os.fsencode(h.run_dir / "control.sock")), 104)
        meta = json.loads((h.run_dir / "metadata.json").read_text())
        self.assertEqual(meta["owner"]["pid"], os.getpid())
        self.assertEqual(meta["supervisor"]["pid"], h.proc.pid)
        self.assertTrue(meta["owner"]["start"])

    def test_call_close_reopen_preserves_mcp_and_fixed_port(self):
        h = Harness(self)
        h.call(1)
        first = int(h.recv(1)["result"]["content"][0]["text"])
        h.call(2, "browser_close")
        self.assertIn("result", h.recv(2))
        self.assertTrue(h.dead(first), "close response must follow cleanup")
        self.assertFalse((h.run_dir / "output").exists())
        h.call(3)
        second = int(h.recv(3)["result"]["content"][0]["text"])
        self.assertNotEqual(first, second)
        self.assertEqual(len(h.events("mcp-start")), 1)
        starts = h.events("lp-start")
        self.assertEqual(starts[0]["args"], starts[1]["args"])
        self.assertEqual(starts[0]["telemetry"], "true")
        self.assertEqual(starts[0]["group"], first)

    def test_tool_error_is_unchanged_and_supervisor_stays_live(self):
        h = Harness(self)
        h.call(1, error=True)
        response = h.recv(1)
        self.assertTrue(response["result"]["isError"])
        h.call(2)
        self.assertFalse(h.recv(2)["result"]["isError"])

    def test_idle_only_cleans_when_no_active_or_queued_calls(self):
        h = Harness(self, idle_timeout=0.12)
        h.call(1, delay=0.35)
        h.call(2, delay=0.15)
        h.recv(1)
        h.recv(2)
        self.assertEqual(len(h.events("lp-start")), 1)
        pid = h.events("lp-start")[0]["pid"]
        h.wait(lambda: h.dead(pid))
        self.assertIsNone(h.proc.poll())
        h.call(3)
        h.recv(3)
        self.assertEqual(len(h.events("lp-start")), 2)

    def test_cleanup_barriers_are_ordered_fair_and_adjacent_coalesced(self):
        h = Harness(self)
        h.call(1, delay=0.25)
        h.wait(lambda: h.events("call"))
        h.call(2, delay=0.05)
        h.sync()
        h.barrier()
        h.barrier()
        h.call(3)
        for identity in (1, 2, 3):
            h.recv(identity)
        calls = h.events("call")
        self.assertEqual([v["id"] for v in calls], [1, 2, 3])
        self.assertEqual(calls[0]["lp"], calls[1]["lp"])
        self.assertNotEqual(calls[1]["lp"], calls[2]["lp"])
        self.assertEqual(len(h.events("lp-start")), 2)

    def test_queued_cancel_removes_call_without_response(self):
        h = Harness(self)
        h.call(1, delay=0.25)
        h.call(2)
        h.send({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": 2}})
        h.recv(1)
        h.sync()
        self.assertEqual([v["id"] for v in h.events("call")], [1])
        self.assertFalse(any(v.get("id") == 2 for v in h.messages))
        self.assertTrue(any(v["message"].get("method") == "notifications/cancelled"
                            for v in h.events("upstream-message")))

    def test_active_cancel_stops_lp_and_suppresses_late_response(self):
        h = Harness(self)
        h.call("active", delay=0.2)
        h.wait(lambda: h.events("call"))
        pid = h.events("lp-start")[0]["pid"]
        h.send({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": "active"}})
        h.wait(lambda: h.dead(pid))
        h.call(2, delay=0.3)
        h.recv(2)
        self.assertFalse(any(v.get("id") == "active" for v in h.messages))
        self.assertEqual(len(h.events("lp-start")), 2)

    def test_tool_deadline_sends_one_error_and_drops_late_reply(self):
        h = Harness(self, tool_timeout=0.5)
        h.call(1, delay=0.8)
        self.assertIn("error", h.recv(1))
        h.wait(lambda: h.dead(h.events("lp-start")[0]["pid"]))
        # A non-tool response delayed by the fixture's loop cannot block the next tool.
        h.call(2)
        self.assertIn("result", h.recv(2))
        end = time.monotonic() + 0.5
        h.wait(lambda: time.monotonic() >= end)
        h.sync()
        self.assertFalse(any(v.get("id") == 1 for v in h.messages))

    def test_lp_crash_fails_active_call_once_and_allows_restart(self):
        h = Harness(self)
        h.call(1, delay=0.2)
        h.wait(lambda: h.events("call"))
        os.kill(h.events("lp-start")[0]["pid"], signal.SIGKILL)
        self.assertIn("error", h.recv(1))
        h.call(2, delay=0.3)
        self.assertIn("result", h.recv(2))
        self.assertFalse(any(v.get("id") == 1 for v in h.messages))

    def test_upstream_crash_finally_stops_lp_and_removes_owned_dir(self):
        h = Harness(self)
        h.call(1, crash=True)
        self.assertNotEqual(h.proc.wait(timeout=4), 0)
        self.assertTrue(h.dead(h.events("lp-start")[0]["pid"]))
        self.assertFalse(h.run_dir.exists())

    def test_upstream_protocol_eof_without_process_exit_is_failure(self):
        h = Harness(self)
        h.call(1, close_stream=True)
        self.assertNotEqual(h.proc.wait(timeout=4), 0)
        self.assertTrue(h.dead(h.events("lp-start")[0]["pid"]))
        self.assertFalse(h.run_dir.exists())

    def test_claude_session_end_queues_cleanup_but_rejects_subagents(self):
        h = Harness(self)
        h.call(1)
        h.recv(1)
        pid = h.events("lp-start")[0]["pid"]
        self.hook({"hook_event_name": "SessionEnd", "agent_id": "subagent"}, state_root=h.state)
        h.sync()
        self.assertFalse(h.dead(pid))
        self.hook({"hook_event_name": "SessionEnd"}, state_root=h.state)
        h.wait(lambda: h.dead(pid))
        self.assertIsNone(h.proc.poll())
        h.call(2)
        self.assertIn("result", h.recv(2))

    def test_startup_failure_and_missing_readiness_are_bounded(self):
        for behavior in ("fail", "silent"):
            with self.subTest(behavior=behavior):
                h = Harness(self, behavior=behavior, startup_timeout=0.4)
                h.call(1)
                self.assertIn("error", h.recv(1))
                self.assertFalse(h.events("call"))
                h.sync()
                self.assertTrue(h.dead(h.events("lp-start")[0]["pid"]))

    def test_port_collision_never_attaches_to_foreign_listener(self):
        h = Harness(self)
        args = h.events("mcp-start")[0]["args"]
        port = int(args[args.index("--cdp-endpoint") + 1].rsplit(":", 1)[1])
        with socket.socket() as foreign:
            foreign.bind(("127.0.0.1", port))
            foreign.listen()
            h.call(1)
            self.assertIn("error", h.recv(1))
            self.assertFalse(h.events("call"))
            self.assertEqual(select.select([foreign], [], [], 0)[0], [])

    def test_eof_and_signals_reap_children_including_term_resistant_lp(self):
        for ending in ("eof", signal.SIGTERM, signal.SIGINT):
            with self.subTest(ending=ending):
                h = Harness(self, behavior="stubborn", stop_timeout=0.08)
                h.call(1)
                h.recv(1)
                if ending == "eof":
                    h.proc.stdin.close()
                else:
                    h.proc.send_signal(ending)
                h.proc.wait(timeout=4)
                self.assertFalse(h.run_dir.exists())
                for child in h.events():
                    if child["kind"] in ("lp-start", "mcp-start"):
                        self.assertTrue(h.dead(child["pid"]))

    def test_parent_death_cleans_even_when_input_is_held_open(self):
        with tempfile.TemporaryDirectory(prefix="lp-owner-", dir="/tmp") as temporary:
            root = Path(temporary).resolve()
            read_fd, write_fd = os.pipe()
            owner = subprocess.Popen([sys.executable, "-I", "-B", SELF, "owner", str(root), str(read_fd)],
                                     pass_fds=(read_fd,), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            os.close(read_fd)
            try:
                metadata = json.loads(owner.stdout.readline())
                os.write(write_fd, b'{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"browser_navigate"}}\n')
                end = time.monotonic() + 4
                started = []
                while time.monotonic() < end:
                    if (root / "events").exists():
                        started = [json.loads(row) for row in (root / "events").read_text().splitlines()]
                        if any(row["kind"] == "call" for row in started):
                            break
                    select.select([], [], [], 0.01)
                self.assertTrue(any(row["kind"] == "call" for row in started))
                owner.terminate()
                owner.wait(timeout=4)
                end = time.monotonic() + 4
                while time.monotonic() < end and Path(metadata["run_dir"]).exists():
                    select.select([], [], [], 0.01)
                self.assertFalse(Path(metadata["run_dir"]).exists())
                for row in started:
                    if row["kind"] in ("lp-start", "mcp-start"):
                        with self.assertRaises(ProcessLookupError):
                            os.kill(row["pid"], 0)
            finally:
                os.close(write_fd)
                if owner.poll() is None:
                    owner.kill()
                    owner.wait()
                owner.stdout.close()
                owner.stderr.close()

    def test_hook_events_and_pid_identity_are_strict_and_queue_only(self):
        h = Harness(self)
        h.call(1, delay=0.25)
        h.wait(lambda: h.events("call"))
        start = time.monotonic()
        self.hook({"hook_event_name": "Stop"}, state_root=h.state)
        self.assertLess(time.monotonic() - start, 0.2)
        self.assertFalse(h.dead(h.events("lp-start")[0]["pid"]))
        h.recv(1)
        h.wait(lambda: h.dead(h.events("lp-start")[0]["pid"]))
        for payload, explicit in (({}, None), ([], None), ({"hook_event_name": "SubagentStop"}, None),
                                  ({"hook_event_name": "Stop", "agent_id": "sub"}, None),
                                  ({"agentId": "sub"}, "agentStop"), ({}, "subagentStop")):
            h.call(2)
            h.recv(2)
            count = len(h.events("lp-stop"))
            self.hook(payload, event=explicit, state_root=h.state)
            h.sync()
            self.assertEqual(len(h.events("lp-stop")), count)
        for event_name in ("agentStop", "sessionEnd"):
            pid = h.events("lp-start")[-1]["pid"]
            self.hook({}, event=event_name, state_root=h.state)
            h.wait(lambda: h.dead(pid))
            h.call(event_name)
            h.recv(event_name)
        meta_path = h.run_dir / "metadata.json"
        original = json.loads(meta_path.read_text())
        for field in ("owner", "supervisor"):
            changed = json.loads(json.dumps(original))
            changed[field]["start"] = "reused PID"
            meta_path.write_text(json.dumps(changed))
            self.hook({"hook_event_name": "StopFailure"}, state_root=h.state)
            h.sync()
            self.assertFalse(h.dead(h.events("lp-start")[-1]["pid"]))
        changed = json.loads(json.dumps(original))
        changed["owner"] = changed["supervisor"]
        meta_path.write_text(json.dumps(changed))
        self.hook({"hook_event_name": "Stop"}, state_root=h.state)
        h.sync()
        self.assertFalse(h.dead(h.events("lp-start")[-1]["pid"]))
        meta_path.write_text(json.dumps(original))
        self.hook({"hook_event_name": "StopFailure"}, state_root=h.state)
        h.wait(lambda: h.dead(h.events("lp-start")[-1]["pid"]))

    def test_named_outputs_survive_cleanup_and_output_symlinks_are_not_followed(self):
        h = Harness(self)
        h.call(1, filename="named.txt")
        h.recv(1)
        h.call(2, automatic=True)
        h.recv(2)
        self.assertTrue((h.run_dir / "output" / "auto.txt").exists())
        outside = h.root / "outside"
        outside.mkdir()
        (outside / "keep").write_text("keep")
        (h.run_dir / "output" / "external").symlink_to(outside, target_is_directory=True)
        h.call(3, "browser_close")
        h.recv(3)
        self.assertEqual((h.workspace / "named.txt").read_text(), "requested artifact")
        self.assertEqual((outside / "keep").read_text(), "keep")
        (h.run_dir / "output").symlink_to(outside, target_is_directory=True)
        h.barrier()
        h.wait(lambda: not (h.run_dir / "output").is_symlink())
        self.assertEqual((outside / "keep").read_text(), "keep")
        h.close()
        self.assertTrue(outside.exists())
        self.assertTrue((h.workspace / "named.txt").exists())

    def test_malformed_protocol_and_hook_metadata_do_not_crash_or_log_to_stdout(self):
        h = Harness(self)
        h.proc.stdin.write(b'not json\n[]\nnull\n{"method":"tools/call","id":[],"params":{}}\n')
        h.proc.stdin.flush()
        h.sync()
        self.assertIsNone(h.proc.poll())
        (h.run_dir / "metadata.json").write_text('[]')
        self.hook({"hook_event_name": "Stop"}, state_root=h.state)
        h.sync()

    def test_malformed_hook_event_is_a_silent_noop(self):
        for value in ([], {}, 7, True):
            with self.subTest(value=value):
                self.hook({"hook_event_name": value})

    def test_registry_owner_boolean_pid_cannot_match_real_pid(self):
        h = Harness(self)
        h.call(1)
        h.recv(1)
        metadata = h.run_dir / "metadata.json"
        record = json.loads(metadata.read_text())
        table = self.module.process_table()
        table[1] = {"ppid": 0, "start": "fixture start", "comm": "claude"}
        record["owner"] = {"pid": True, "start": "fixture start"}
        metadata.write_text(json.dumps(record))
        self.module.cleanup_hook({"hook_event_name": "Stop"}, state_root=h.state,
                                 processes=table, parent_pid=1)
        h.sync()
        self.assertFalse(h.dead(h.events("lp-start")[-1]["pid"]))

    def test_cancellation_reaches_upstream_before_bounded_child_shutdown(self):
        h = Harness(self, behavior="stubborn", stop_timeout=0.4)
        h.call(1, delay=1)
        h.wait(lambda: h.events("call"))
        pid = h.events("lp-start")[-1]["pid"]
        h.send({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": 1}})
        h.wait(lambda: any(v["message"].get("method") == "notifications/cancelled"
                           for v in h.events("upstream-message")))
        self.assertFalse(h.dead(pid), "cancellation was held until child shutdown completed")
        h.wait(lambda: h.dead(pid))

    def test_ready_pipe_event_already_closed_by_cancellation_is_ignored(self):
        with tempfile.TemporaryDirectory(prefix="lp-ready-", dir="/tmp") as temporary:
            supervisor = self.module.Supervisor(state_root=temporary)
            read_fd, write_fd = os.pipe()
            reader, writer = os.fdopen(read_fd, "rb"), os.fdopen(write_fd, "wb")
            try:
                supervisor.watch(reader, "lp")
                os.write(write_fd, b"stderr just before cancellation")
                self.assertTrue(supervisor.selector.select(0))
                # Cancelling an active call closes its pipe after select returned ready events.
                supervisor.forget(reader)
                reader.close()
                supervisor.read(reader, "lp")
                writer.close()
                supervisor.flush(writer)
            finally:
                reader.close()
                writer.close()
                supervisor.close()

    def test_invalid_tool_arguments_are_rejected_without_starting_lightpanda(self):
        h = Harness(self)
        for identity, arguments in enumerate(([], None, "invalid", 7), 1):
            h.send({"jsonrpc": "2.0", "id": identity, "method": "tools/call",
                    "params": {"name": "browser_navigate", "arguments": arguments}})
            self.assertEqual(h.recv(identity)["error"]["code"], -32602)
        self.assertFalse(h.events("lp-start"))
        h.sync()

    def test_large_non_tool_message_is_forwarded_without_truncation(self):
        h = Harness(self)
        message = {"jsonrpc": "2.0", "id": "large", "method": "ping",
                   "params": {"text": "x" * (1024 * 1024 + 1)}}
        h.send(message)
        self.assertEqual(h.recv("large")["result"]["echo"], message)

    def test_cancel_during_startup_never_dispatches_call(self):
        h = Harness(self, behavior="silent")
        h.call(1)
        h.wait(lambda: h.events("lp-start"))
        h.send({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": 1}})
        h.sync()
        self.assertTrue(h.dead(h.events("lp-start")[0]["pid"]))
        self.assertFalse(h.events("call"))
        self.assertFalse(any(m.get("id") == 1 for m in h.messages))

    def test_older_python_supports_full_cleanup(self):
        older = Path("/usr/bin/python3")
        if not older.exists():
            self.skipTest("system Python unavailable")
        with tempfile.TemporaryDirectory(prefix="lp-py-", dir="/tmp") as temporary:
            probe = subprocess.run([str(older), "-I", "-B", "-c",
                "import importlib.util,sys; s=importlib.util.spec_from_file_location('lp',sys.argv[1]); "
                "m=importlib.util.module_from_spec(s); s.loader.exec_module(m); "
                "v=m.Supervisor(state_root=sys.argv[2]); v.close()", str(SOURCE), temporary],
                capture_output=True, timeout=4)
            self.assertEqual(probe.returncode, 0, probe.stderr.decode())

    def test_overlong_socket_path_fails_clearly_and_removes_run_directory(self):
        with tempfile.TemporaryDirectory(prefix="lp-long-", dir="/tmp") as temporary:
            state = Path(temporary) / ("x" * 80)
            with self.assertRaisesRegex(RuntimeError, "shorter than 104"):
                self.module.Supervisor(state_root=state)
            self.assertEqual(list(state.iterdir()), [])

    def test_state_root_symlink_is_rejected_without_touching_target(self):
        with tempfile.TemporaryDirectory(prefix="lp-safe-", dir="/tmp") as temporary:
            root = Path(temporary)
            (root / "outside").mkdir()
            (root / "state").symlink_to(root / "outside", target_is_directory=True)
            with self.assertRaises((OSError, RuntimeError)):
                self.module.Supervisor(state_root=root / "state")
            self.assertEqual(list((root / "outside").iterdir()), [])


def supervisor_fixture(root, options):
    behavior = options.pop("behavior", "normal")
    options.setdefault("stop_timeout", 0.08)
    options.setdefault("startup_timeout", 0.8)
    return load().Supervisor(
        lightpanda=[sys.executable, "-I", "-B", SELF, "lp", root, behavior],
        mcp=[sys.executable, "-I", "-B", SELF, "mcp", root],
        state_root=Path(root) / "state", **options).run()


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1] == "lp":
        sys.exit(fixture_lp(sys.argv[2], sys.argv[3], sys.argv[4:]))
    if len(sys.argv) > 1 and sys.argv[1] == "mcp":
        sys.exit(fixture_mcp(sys.argv[2], sys.argv[3:]))
    if len(sys.argv) > 1 and sys.argv[1] == "supervisor":
        sys.exit(supervisor_fixture(sys.argv[2], json.loads(sys.argv[3])))
    if len(sys.argv) > 1 and sys.argv[1] == "owner":
        root = Path(sys.argv[2])
        child = subprocess.Popen([sys.executable, "-I", "-B", SELF, "supervisor", str(root), "{}"],
                                 stdin=int(sys.argv[3]), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        while not list((root / "state").glob("*/metadata.json")):
            if child.poll() is not None:
                sys.exit(1)
            select.select([], [], [], 0.01)
        print(json.dumps({"run_dir": str(next((root / "state").glob("*/metadata.json")).parent)}), flush=True)
        signal.pause()
    unittest.main()

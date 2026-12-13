#!/usr/bin/env python3
"""Own one lazy Lightpanda and one persistent Playwright MCP stdio connection."""
import collections
import json
import os
from pathlib import Path
import selectors
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import time

STATE = Path.home() / ".cache/lightpanda-mcp"
RUNTIME = Path.home() / ".local/share/dot-configs/lightpanda/current"
EVENTS = {"Stop", "StopFailure", "SessionEnd", "agentStop", "sessionEnd"}
LIMIT = 1024 * 1024


def process_table():
    try:
        text = subprocess.run(["ps", "-axo", "pid=,ppid=,lstart=,comm="],
                              capture_output=True, text=True, timeout=1, check=True,
                              env={**os.environ, "LC_ALL": "C"}).stdout
        rows = [line.split(None, 7) for line in text.splitlines()]
        return {int(r[0]): {"ppid": int(r[1]), "start": " ".join(r[2:7]), "comm": r[7]}
                for r in rows if len(r) == 8}
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


def identity(pid, table):
    return {"pid": pid, "start": table[pid]["start"]} if pid in table else None


def private_directory(path):
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    info = os.fstat(fd)
    if info.st_uid != os.getuid() or info.st_mode & 0o077:
        os.close(fd)
        raise RuntimeError("Lightpanda state directory must be owner-only (0700)")
    return fd


def cleanup_hook(payload, event=None, state_root=STATE, processes=None, parent_pid=None):
    """Send a barrier only to the nearest actual host's live supervisors; never kill."""
    if not isinstance(payload, dict):
        return
    selected = event if event is not None else payload.get("hook_event_name")
    if not isinstance(selected, str) or selected not in EVENTS:
        return
    if any(key in payload for key in ("agent_id", "agentId", "parent_agent_id", "parentAgentId",
                                      "agent_transcript_path")):
        return
    if event is not None and payload.get("hook_event_name", event) != event:
        return
    table = process_table() if processes is None else processes
    pid, seen = os.getppid() if parent_pid is None else parent_pid, set()
    while pid in table and pid not in seen:
        seen.add(pid)
        if Path(table[pid]["comm"]).name in ("claude", "copilot"):
            break
        pid = table[pid]["ppid"]
    else:
        return
    owner = identity(pid, table)
    try:
        root_fd = private_directory(state_root)
    except (OSError, RuntimeError):
        return
    try:
        for name in os.listdir(root_fd):
            directory = Path(state_root) / name
            try:
                fd = private_directory(directory)
                try:
                    meta_fd = os.open("metadata.json", os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
                    with os.fdopen(meta_fd) as source:
                        if not stat.S_ISREG(os.fstat(source.fileno()).st_mode):
                            continue
                        record = json.loads(source.read(16384))
                    if not isinstance(record, dict) or record.get("owner") != owner:
                        continue
                    if type(record["owner"].get("pid")) is not int:
                        continue
                    supervisor = record.get("supervisor")
                    if (not isinstance(supervisor, dict) or type(supervisor.get("pid")) is not int
                            or supervisor != identity(supervisor["pid"], table)):
                        continue
                    if not stat.S_ISSOCK(os.stat("control.sock", dir_fd=fd, follow_symlinks=False).st_mode):
                        continue
                    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as control:
                        control.setblocking(False)
                        control.connect(str(directory / "control.sock"))
                        control.send(b"cleanup")
                finally:
                    os.close(fd)
            except (OSError, ValueError, RuntimeError, RecursionError):
                continue
    finally:
        os.close(root_fd)


def remove_tree(parent_fd, name):
    """Walk only opened directories; never follow even a concurrently replaced symlink."""
    try:
        info = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
        if not stat.S_ISDIR(info.st_mode):
            os.unlink(name, dir_fd=parent_fd)
            return
        fd = os.open(name, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=parent_fd)
        try:
            for child in os.listdir(fd):
                remove_tree(fd, child)
        finally:
            os.close(fd)
        os.rmdir(name, dir_fd=parent_fd)
    except FileNotFoundError:
        pass


class Supervisor:
    def __init__(self, lightpanda=None, mcp=None, state_root=STATE, tool_timeout=90,
                 idle_timeout=300, startup_timeout=10, stop_timeout=1):
        if os.name != "posix":
            raise RuntimeError("Lightpanda MCP requires POSIX")
        self.lp_command = lightpanda or [str(RUNTIME / "lightpanda")]
        self.mcp_command = mcp or ["node", str(RUNTIME / "node_modules/@playwright/mcp/cli.js")]
        self.tool_timeout, self.idle_timeout = tool_timeout, idle_timeout
        self.startup_timeout, self.stop_timeout = startup_timeout, stop_timeout
        table = process_table()
        self.owner = identity(os.getppid(), table)
        self.me = identity(os.getpid(), table)
        if not self.owner or not self.me:
            raise RuntimeError("Cannot establish supervisor process ownership")
        root = Path(state_root)
        root.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.root_fd = private_directory(root)
        self.directory = Path(tempfile.mkdtemp(prefix="r", dir=root))
        self.directory_fd = private_directory(self.directory)
        self.selector = selectors.DefaultSelector()
        self.lp = self.upstream = None
        self.control = None
        self.queue, self.terminal = collections.deque(), set()
        self.active = None
        self.buffers, self.writes = {}, {}
        self.running, self.ready = True, False
        self.exit_code = 0
        self.last_activity = time.monotonic()
        try:
            address = str(self.directory / "control.sock")
            if len(os.fsencode(address)) >= 104:
                raise RuntimeError("Lightpanda control socket path must be shorter than 104 bytes")
            self.control = socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM)
            self.control.bind(address)
            os.chmod(address, 0o600)
            self.watch(self.control, "control")
            with socket.socket() as reservation:
                reservation.bind(("127.0.0.1", 0))
                self.port = reservation.getsockname()[1]
            with open(self.directory / "metadata.json", "x") as meta:
                os.chmod(meta.name, 0o600)
                json.dump({"owner": self.owner, "supervisor": self.me}, meta)
        except BaseException:
            self.close()
            raise

    def watch(self, stream, kind):
        os.set_blocking(stream.fileno(), False)
        self.selector.register(stream, selectors.EVENT_READ, kind)
        self.buffers[stream.fileno()] = b""

    def forget(self, stream):
        try:
            self.selector.unregister(stream)
        except (KeyError, ValueError):
            pass
        self.buffers.pop(stream.fileno(), None)
        self.writes.pop(stream.fileno(), None)

    def send(self, stream, message):
        fd = stream.fileno()
        if fd not in self.writes:
            self.writes[fd] = bytearray()
            os.set_blocking(fd, False)
            self.selector.register(stream, selectors.EVENT_WRITE, "write")
        self.writes[fd].extend((json.dumps(message, ensure_ascii=True) + "\n").encode())
        self.flush(stream)

    def flush(self, stream):
        if stream.closed:
            return
        pending = self.writes.get(stream.fileno())
        if pending is None:
            return
        try:
            del pending[:os.write(stream.fileno(), pending)]
        except BlockingIOError:
            return
        if not pending:
            self.forget(stream)

    def stop(self, child):
        if child is None:
            return
        # Every target here came from our own start_new_session Popen, never the registry.
        try:
            os.killpg(child.pid, signal.SIGTERM)
            child.wait(timeout=self.stop_timeout)
        except subprocess.TimeoutExpired:
            os.killpg(child.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        child.wait()
        # Reap the leader and stop any surviving members of its owned process group.
        try:
            os.killpg(child.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        for stream in (child.stdin, child.stdout, child.stderr):
            if stream is not None:
                self.forget(stream)
                stream.close()

    def cleanup(self):
        self.stop(self.lp)
        self.lp, self.ready = None, False
        remove_tree(self.directory_fd, "output")
        self.last_activity = time.monotonic()

    def finish(self, error=None, cancelled=False):
        message, self.active = self.active, None
        self.last_activity = time.monotonic()
        if message is not None and (error or cancelled):
            self.terminal.add(message["id"])
            self.cleanup()
            if error:
                self.send(sys.stdout.buffer, {"jsonrpc": "2.0", "id": message["id"],
                                             "error": {"code": -32000, "message": error}})

    def advance(self):
        while self.active is None and self.queue:
            message = self.queue.popleft()
            if message is None:
                self.cleanup()
                continue
            self.active = message
            self.deadline = time.monotonic() + self.tool_timeout
            if message["params"]["name"] == "browser_close" or self.ready:
                self.send(self.upstream.stdin, message)
                return
            try:
                os.mkdir("output", mode=0o700, dir_fd=self.directory_fd)
            except FileExistsError:
                pass
            try:
                self.lp = subprocess.Popen(self.lp_command + ["serve", "--host", "127.0.0.1",
                    "--port", str(self.port), "--disable-metrics"], stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, start_new_session=True,
                    env={**os.environ, "LIGHTPANDA_DISABLE_TELEMETRY": "true"})
                self.watch(self.lp.stderr, "lp")
                self.start_deadline = time.monotonic() + self.startup_timeout
            except OSError:
                self.finish("Could not start the installed Lightpanda runtime")

    def client(self, message):
        if not isinstance(message, dict):
            return
        method, request_id = message.get("method"), message.get("id")
        valid_id = type(request_id) in (str, int)
        if method == "notifications/cancelled":
            params = message.get("params")
            target = params.get("requestId") if isinstance(params, dict) else None
            self.send(self.upstream.stdin, message)
            if type(target) not in (str, int):
                return
            self.queue = collections.deque(m for m in self.queue if m is None or m["id"] != target)
            if self.active is not None and self.active["id"] == target:
                self.finish(cancelled=True)
        elif method == "tools/call":
            params = message.get("params")
            if (not valid_id or not isinstance(params, dict) or not isinstance(params.get("name"), str)
                    or not isinstance(params.get("arguments", {}), dict)):
                if valid_id:
                    self.send(sys.stdout.buffer, {"jsonrpc": "2.0", "id": request_id,
                        "error": {"code": -32602, "message": "Invalid tools/call parameters"}})
                return
            if request_id in self.terminal or any(m is not None and m["id"] == request_id
                                                   for m in [self.active, *self.queue]):
                return
            self.queue.append(message)
        else:
            self.send(self.upstream.stdin, message)

    def upstream_message(self, message):
        if not isinstance(message, dict):
            return
        response = "method" not in message and type(message.get("id")) in (str, int)
        if response and message["id"] in self.terminal:
            return
        if response and self.active is not None and message["id"] == self.active["id"]:
            if self.active["params"]["name"] == "browser_close":
                self.cleanup()
            self.finish()
        self.send(sys.stdout.buffer, message)

    def read(self, stream, kind):
        if stream.closed:
            return  # A preceding cancellation may have closed a ready selector entry.
        data = os.read(stream.fileno(), 65536)
        if not data:
            self.forget(stream)
            if kind == "upstream":
                self.exit_code = 1
            if kind in ("client", "upstream"):
                self.running = False
            return
        fd = stream.fileno()
        self.buffers[fd] += data
        if kind == "lp":
            if not self.ready and b"server running" in self.buffers[fd] and self.lp.poll() is None:
                self.ready = True
                if self.active is not None:
                    self.send(self.upstream.stdin, self.active)
            self.buffers[fd] = self.buffers[fd][-65536:]
            return
        while b"\n" in self.buffers[fd]:
            line, self.buffers[fd] = self.buffers[fd].split(b"\n", 1)
            try:
                message = json.loads(line)
            except (ValueError, RecursionError):
                continue
            (self.client if kind == "client" else self.upstream_message)(message)

    def run(self):
        handlers = {sig: signal.signal(sig, lambda *_: setattr(self, "running", False))
                    for sig in (signal.SIGINT, signal.SIGTERM)}
        try:
            self.upstream = subprocess.Popen(self.mcp_command + ["--isolated", "--cdp-endpoint",
                "ws://127.0.0.1:" + str(self.port), "--idle-timeout", "0", "--output-dir",
                str(self.directory / "output"), "--file-paths", "absolute",
                "--timeout-navigation", "60000", "--timeout-action", "5000"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                start_new_session=True)
            self.watch(sys.stdin.buffer, "client")
            self.watch(self.upstream.stdout, "upstream")
            next_parent_check = 0
            while self.running:
                for key, _ in self.selector.select(0.02):
                    stream, kind = key.fileobj, key.data
                    if kind == "control":
                        if self.control.recv(64) == b"cleanup" and (not self.queue or self.queue[-1] is not None):
                            self.queue.append(None)
                    elif kind == "write":
                        self.flush(stream)
                    else:
                        self.read(stream, kind)
                now = time.monotonic()
                if self.upstream.poll() is not None:
                    self.exit_code = 1
                    break
                if now >= next_parent_check:
                    if os.getppid() != self.owner["pid"] or identity(self.owner["pid"], process_table()) != self.owner:
                        break
                    next_parent_check = now + 0.25
                if self.lp is not None and self.lp.poll() is not None:
                    self.finish("Lightpanda exited unexpectedly")
                    self.cleanup()
                if self.active is not None:
                    if now >= self.deadline:
                        self.finish("Browser tool exceeded its deadline")
                    elif self.lp is not None and not self.ready and now >= self.start_deadline:
                        self.finish("Lightpanda did not report server running before its startup deadline")
                if not self.running:
                    break
                self.advance()
                if self.active is None and not self.queue and now - self.last_activity >= self.idle_timeout:
                    self.cleanup()
            return self.exit_code
        finally:
            self.close()
            for sig, handler in handlers.items():
                signal.signal(sig, handler)

    def close(self):
        try:
            self.stop(self.upstream)
            self.cleanup()
        finally:
            if self.control is not None:
                self.control.close()
            self.selector.close()
            os.close(self.directory_fd)
            remove_tree(self.root_fd, self.directory.name)
            os.close(self.root_fd)


def main():
    if os.name != "posix":
        print("Lightpanda MCP requires POSIX", file=sys.stderr)
        return 1
    if len(sys.argv) > 1:
        if sys.argv[1] != "--cleanup" or len(sys.argv) > 3 or (len(sys.argv) == 3 and sys.argv[2] not in EVENTS):
            print("Usage: lightpanda-mcp [--cleanup [agentStop|sessionEnd|Stop|StopFailure|SessionEnd]]", file=sys.stderr)
            return 2
        try:
            cleanup_hook(json.loads(sys.stdin.buffer.read(LIMIT)), sys.argv[2] if len(sys.argv) == 3 else None)
        except (ValueError, RecursionError):
            pass
        return 0
    try:
        return Supervisor().run()
    except (OSError, RuntimeError, ValueError) as error:
        print("Lightpanda MCP: " + str(error), file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

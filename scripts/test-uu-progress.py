#!/usr/bin/env python3
"""Exercise the uu renderer with a pipe in place of install.sh's log stream."""

import fcntl
import os
from pathlib import Path
import pty
import re
import select
import struct
import subprocess
import termios
import time
import unicodedata
import unittest

SOURCE = Path(__file__).resolve().parents[1] / "config/zsh/uu.zsh"
RENDER = ["zsh", "-fc", '''
source "$1"
local B D I R BLUE GREEN YELLOW RED warnings=0 logged=0 logfile=0
local -a tail_lines
_dot_configs_uu_style
_dot_configs_uu_render
''', "uu-test", str(SOURCE)]


def plain(*records):
    data = "\n".join(("Install log: x", *records, "")).encode()
    return subprocess.run(RENDER, input=data, capture_output=True, check=True, timeout=5).stdout.decode()


class ProgressTests(unittest.TestCase):
    def test_plain_step_keeps_current_item_and_its_version(self):
        output = plain("Step: Plugins @100", "Item: current | demo 1.2", "Step: done @103")
        self.assertEqual(output, "    · Plugins\n      current  demo 1.2\n" + f"    ✔ {'Plugins':19} 3s\n")

    def test_only_active_steps_show_items_and_plain_activity_is_permanent(self):
        states = ("checking", "installed", "updated", "ok", "skipped", "failed")
        output = plain("Item: installed | before", "Step: A @100",
                       *(f"Item: {state} | de\x07mo \x1b[31m1.2\x1b[0m" for state in states),
                       "Step: pause @102", "Item: installed | paused", "Step: B @104",
                       "Step: done @105", "Item: installed | after")
        self.assertEqual(output, "    · A\n" + "".join(f"      {s}  demo 1.2\n" for s in states)
                         + f"    ! {'A':19} 2s\n    · B\n    ✔ {'B':19} 1s\n")

    def test_eof_names_the_pending_activity_on_the_timed_failure_row(self):
        output = plain("Step: Plugins @100", "Item: checking | demo")
        self.assertRegex(output, rf"\A    · Plugins\n      checking  demo\n    ✘ {'Plugins':19} \d+s  checking demo\n\Z")

    def test_each_attention_event_marks_only_its_own_step(self):
        for event in ("Warning: check", "Error: check", "ACTION REQUIRED: check", "Item: failed | check"):
            with self.subTest(event=event):
                output = plain("Step: A @25", event, "Step: B @26", "Step: done @28")
                self.assertEqual([line for line in output.splitlines() if re.match(r"^    [✔!✘] .*s$", line)],
                                 [f"    ! {'A':19} 1s", f"    ✔ {'B':19} 2s"])

    def test_narrow_tty_ticks_during_silence_then_commits_the_current_item(self):
        width = 48
        master, slave = pty.openpty()
        self.addCleanup(os.close, master)
        self.addCleanup(os.close, slave)
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 24, width, 0, 0))
        env = dict(os.environ, TERM="xterm-256color", COLUMNS=str(width))
        for name in ("CI", "NO_COLOR"):
            env.pop(name, None)
        proc = subprocess.Popen(RENDER, stdin=subprocess.PIPE, stdout=slave, stderr=slave, env=env)
        self.addCleanup(proc.wait, 5)
        self.addCleanup(proc.kill)
        self.addCleanup(proc.stdin.close)
        raw = bytearray()

        def send(record):
            proc.stdin.write((record + "\n").encode())
            proc.stdin.flush()

        def visible():
            # Keep CR distinct from normal PTY CRLF. Only SGR and erase-line
            # are valid escapes: no cursor-up/hide, OSC, or arbitrary controls.
            b = re.sub(rb"\x1b\[(?:[0-9;]*m|[02]?K)", b"", raw)
            return b.replace(b"\r\n", b"\n").decode(errors="replace")

        def until(predicate):
            deadline = time.monotonic() + 5
            while not predicate(visible()):
                remaining = deadline - time.monotonic()
                if remaining <= 0 or not select.select([master], [], [], remaining)[0]:
                    self.fail(f"timed out waiting for {predicate.__name__}; PTY: {bytes(raw)!r}")
                raw.extend(os.read(master, 8192))

        # All matching frames must name the same active item. Varying elapsed
        # text alone, or painting one frame per producer record, cannot pass.
        def frames(text):
            return re.findall(r"(?:^|\r)[ ]*(\S) +(\d+)s +[^\r\n]*?\bprobe", text)

        def ticking(text):
            seen = frames(text)
            return len({glyph for glyph, _ in seen}) >= 2 and int(seen[-1][1]) > int(seen[0][1])

        start = time.monotonic()
        send("Install log: x\nStep: Plugins @100\nItem: checking | \x1b]0;unsafe\x07probe " + "界x" * 50)
        until(ticking)  # No completion record (or more producer output) until this passes.
        elapsed = int(frames(visible())[-1][1])
        send("Item: current | de\x07mo 1.2")
        until(lambda text: "      current  demo 1.2\n" in text)
        send("Step: done @")  # The missing end epoch must use SECONDS at both ends.
        proc.stdin.close()
        self.assertEqual(proc.wait(timeout=5), 0)
        while select.select([master], [], [], 0)[0]:
            raw.extend(os.read(master, 8192))
        text = visible()
        self.assertNotRegex(text, r"[\x00-\x09\x0b\x0c\x0e-\x1f\x7f]|unsafe")
        # CR rewrites only the current physical line; the last rewrite before
        # each LF is what stays in scrollback. No activity frame becomes a row.
        rows = [line.rsplit("\r", 1)[-1] for line in text.split("\n")]
        self.assertEqual(rows[:2], ["    · Plugins", "      current  demo 1.2"])
        self.assertEqual(len(rows), 4, rows)
        match = re.fullmatch(rf"    ✔ {'Plugins':19} (\d+)s", rows[2])
        self.assertIsNotNone(match, rows)
        self.assertEqual(rows[-1], "")
        self.assertLessEqual(elapsed, int(match[1]))
        self.assertLessEqual(int(match[1]), int(time.monotonic() - start) + 1)
        for draw in re.split(r"[\r\n]", text):
            cells = sum(2 if unicodedata.east_asian_width(c) in ("W", "F") else 1 for c in draw)
            self.assertLessEqual(cells, width, draw)


if __name__ == "__main__":
    unittest.main(verbosity=2)

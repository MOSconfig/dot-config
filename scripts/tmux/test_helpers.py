#!/usr/bin/env python3
import json
import os
from pathlib import Path
import select
import shlex
import subprocess
import sys
import tempfile
import time
import unittest


ROOT = Path(__file__).resolve().parents[2]
SOURCE = 'source config/zsh/zz-rmux.zsh; source config/zsh/zz-tmux.zsh; '


class Harness:
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='tmux-helpers-')
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.bin = self.home / 'bin'
        self.bin.mkdir()
        self.capture = self.home / 'calls.jsonl'
        self.env = {k: v for k, v in os.environ.items()
                    if k not in ('RMUX', 'RMUX_PANE', 'TMUX', 'TMUX_PANE', 'ZDOTDIR',
                                 'CC_GG_INLINE', 'DISABLE_AUTO_TITLE',
                                 'DOT_CONFIGS_CLAUDE_EFFORT')}
        self.env.update(HOME=str(self.home), PATH=f'{self.bin}:/usr/bin:/bin',
                        MUX_CAPTURE=str(self.capture))
        stub = f'''#!{sys.executable}
import json, os, sys
from pathlib import Path
with open(os.environ['MUX_CAPTURE'], 'a') as stream:
    stream.write(json.dumps([Path(sys.argv[0]).name, sys.argv[1:]]) + '\\n')
'''
        for name in ('tmux-store', 'rmux-store', 'rmux', 'tmux', 'claude', 'copilot'):
            executable = self.bin / name
            executable.write_text(stub)
            executable.chmod(0o755)

    def shell(self, code, interactive=False, ostype=None, **env):
        prelude = f'OSTYPE={shlex.quote(ostype)}; ' if ostype else ''
        result = subprocess.run(['/bin/zsh', '-fi' if interactive else '-f', '-c',
                                 prelude + SOURCE + code],
                                cwd=ROOT, env=dict(self.env, **env), capture_output=True,
                                text=True, timeout=10)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def calls(self):
        return [json.loads(line) for line in self.capture.read_text().splitlines()] if self.capture.exists() else []


class HelperTests(Harness, unittest.TestCase):

    def test_source_never_attaches_and_keeps_native_command(self):
        self.shell('[[ $+functions[tmux] == 0 ]]; [[ $+functions[tr] == 0 ]]')
        self.assertEqual(self.calls(), [])

    def test_helper_mapping_and_interactive_tr(self):
        self.shell('tt main; tr work; tl; td work; th; ts', interactive=True)
        self.assertEqual(self.calls(), [['tmux-store', args] for args in
                         (['attach', 'main'], ['attach', 'work'], ['list'],
                          ['delete', 'work'], ['help'], ['restart'])])

    def test_r_helpers_run_t_twins_on_macos_and_linux(self):
        for ostype in ('darwin25.0', 'linux-gnu'):
            with self.subTest(ostype=ostype):
                self.capture.unlink(missing_ok=True)
                self.shell('[[ $+functions[rmux] == 0 ]]; rr main; rl; rd main; rh; rs',
                           ostype=ostype)
                self.assertEqual(self.calls(), [['tmux-store', args] for args in
                                 (['attach', 'main'], ['list'], ['delete', 'main'],
                                  ['help'], ['restart'])])

    def test_r_helpers_keep_rmux_on_windows(self):
        for ostype in ('msys', 'cygwin', 'win32'):
            with self.subTest(ostype=ostype):
                self.capture.unlink(missing_ok=True)
                self.shell('rr main; rl; rd main; rh; rs; rmux -V', ostype=ostype)
                self.assertEqual(self.calls(), [['rmux-store', args] for args in
                                 (['rr', 'main'], ['rl'], ['rd', 'main'], ['help'],
                                  ['restart'], ['client', '-V'])])

    def test_translation_utility_stays_usable(self):
        output = self.shell("printf abc | tr a-z A-Z; print; printf abc | tr -d b; print; "
                            "printf abc | command tr a-z A-Z", interactive=True)
        self.assertEqual(output, 'ABC\nac\nABC')
        self.assertEqual(self.calls(), [])

    def test_arity_errors_do_not_call_backend(self):
        self.shell('tt >/dev/null 2>&1; [[ $? == 2 ]] || return 1; '
                   'tt one two >/dev/null 2>&1; [[ $? == 2 ]] || return 1; '
                   'td >/dev/null 2>&1; [[ $? == 2 ]] || return 1; '
                   'for helper in tl th ts; do "$helper" extra >/dev/null 2>&1; '
                   '[[ $? == 2 ]] || return 1; done')
        self.assertEqual(self.calls(), [])

    def test_detach_dispatch_prefers_rmux(self):
        self.shell('exit; logout', RMUX='rmux-socket', TMUX='compat-socket')
        self.assertEqual(self.calls(), [['rmux-store', ['client', 'detach-client']]] * 2)

    def test_native_tmux_detaches(self):
        self.shell('exit; logout', TMUX='/tmp/native,123,0')
        self.assertEqual(self.calls(), [['tmux-store', ['client', 'detach-client']]] * 2)

    def test_normal_exit_keeps_status(self):
        result = subprocess.run(['/bin/zsh', '-f', '-c', SOURCE + 'exit 7'], cwd=ROOT,
                                env=self.env, capture_output=True, timeout=10)
        self.assertEqual(result.returncode, 7)
        self.assertEqual(self.calls(), [])

    def test_ctrl_d_detaches_only_empty_mux_buffer(self):
        self.shell("zle() { print -r -- \"$*\"; }; BUFFER=''; _rmux_detach_or_delete_char; "
                   "BUFFER=text; _rmux_detach_or_delete_char", TMUX='/tmp/native,123,0')
        self.assertEqual(self.calls(), [['tmux-store', ['client', 'detach-client']]])
        self.capture.unlink()
        output = self.shell("zle() { print -r -- \"$*\"; }; BUFFER=''; _rmux_detach_or_delete_char")
        self.assertEqual(output.strip(), '.delete-char-or-list')
        self.assertEqual(self.calls(), [])

    def test_titles_route_to_native_store_without_path_tmux(self):
        title = 'literal #{session_name}; $(not-a-command)'
        self.shell('source config/zsh/cc.zsh; source config/zsh/gg.zsh; '
                   f'cc {shlex.quote(title)}; gg {shlex.quote(title)}', TMUX='/tmp/native,123,0')
        calls = self.calls()
        self.assertEqual([call[0] for call in calls], ['tmux-store', 'claude', 'tmux-store', 'copilot'])
        self.assertEqual(calls[0][1][0], 'rename')
        self.assertTrue(calls[0][1][1].endswith(title))
        self.assertTrue(calls[2][1][1].endswith(title))
        self.assertEqual(calls[1][1], ['--permission-mode', 'bypassPermissions', '--model',
                                     'claude-opus-5-5[1m]', '--effort', 'high'])
        self.assertEqual(calls[3][1], ['--yolo', '--model', 'gpt-6-astra',
                                     '--context', 'long_context', '--effort', 'xhigh'])

    def test_osc_titles_are_sent_literally(self):
        title = 'a %n %F{red} b\\n c'
        for launcher in ('cc', 'gg'):
            with self.subTest(launcher):
                out = self.shell(f'source config/zsh/{launcher}.zsh; {launcher} {shlex.quote(title)}',
                                 TMUX='/tmp/native,123,0')
                start = out.index('\x1b]2;')
                icon_title = out[start + 4:out.index('\x07', start)]
                self.assertTrue(icon_title.endswith(' ' + title), repr(icon_title))
                self.assertEqual(out[start:start + 2 * len(icon_title) + 10],
                                 f'\x1b]2;{icon_title}\x07\x1b]1;{icon_title}\x07')

    def test_titles_keep_rmux_route_when_both_markers_present(self):
        self.shell('source config/zsh/cc.zsh; cc title', RMUX='rmux-socket', TMUX='compat-socket')
        self.assertEqual([call[0] for call in self.calls()], ['rmux', 'claude'])


LAUNCHERS = 'source config/zsh/cc.zsh; source config/zsh/gg.zsh; '


class LaunchTests(Harness, unittest.TestCase):
    """cc/gg run the agent in the current terminal, driven through a real pseudo-terminal."""

    def pty(self, code, timeout=10, **env):
        master, slave = os.openpty()
        process = subprocess.Popen(['/bin/zsh', '-f', '-c', code], cwd=ROOT, env=dict(self.env, **env),
                                   stdin=slave, stdout=slave, stderr=slave, start_new_session=True)
        os.close(slave)
        output = b''
        deadline = time.monotonic() + timeout
        try:
            while time.monotonic() < deadline:
                ready, _, _ = select.select([master], [], [], .1)
                if ready:
                    try:
                        chunk = os.read(master, 4096)
                    except OSError:
                        break
                    if not chunk:
                        break
                    output += chunk
                if process.poll() is not None and not ready:
                    break
        finally:
            os.close(master)
            if process.poll() is None:
                process.kill()
            process.wait(timeout=5)
        return output

    def setUp(self):
        super().setUp()
        self.status = self.home / 'status'
        for program in ('claude', 'copilot'):
            stub = self.bin / program
            stub.write_text(f'''#!{sys.executable}
import json, os, sys
with open(os.environ['MUX_CAPTURE'], 'a') as stream:
    stream.write(json.dumps([os.path.basename(sys.argv[0]), sys.argv[1:]]) + '\\n')
sys.exit(int(os.environ.get('STUB_STATUS', '0')))
''')
            stub.chmod(0o755)

    def run_launcher(self, launcher, words='"two" "words"', prelude='', cwd=None, **env):
        code = (prelude + SOURCE + LAUNCHERS + (f'cd {shlex.quote(str(cwd))}; ' if cwd else '') +
                f'{launcher} {words}; print -r -- "$? ${{DISABLE_AUTO_TITLE-unset}}" > '
                f'{shlex.quote(str(self.status))}')
        output = self.pty(code, **env)
        titles = [part.split(b'\a', 1)[0] for part in output.split(b'\x1b]2;')[1:]]
        return self.status.read_text().split(), titles

    def test_outside_a_multiplexer_runs_the_agent_inline_on_every_os(self):
        for ostype in ('darwin25.0', 'linux-gnu'):
            for launcher, program in (('cc', 'claude'), ('gg', 'copilot')):
                with self.subTest(ostype=ostype, launcher=launcher):
                    self.capture.unlink(missing_ok=True)
                    status, titles = self.run_launcher(launcher, prelude=f'OSTYPE={ostype}; IFS=:; ')
                    self.assertEqual(status, ['0', 'unset'])
                    self.assertEqual([call[0] for call in self.calls()], [program], self.calls())
                    self.assertEqual(len(titles), 1)
                    self.assertTrue(titles[0].endswith(b' two words'), titles)

    def test_bare_launcher_titles_the_current_folder(self):
        for launcher in ('cc', 'gg'):
            with self.subTest(launcher):
                _, titles = self.run_launcher(launcher, words='', cwd=self.home)
                self.assertTrue(titles[0].endswith(b' ' + bytes(self.home)), titles)

    def test_agent_status_and_a_preset_auto_title_setting_survive(self):
        for launcher in ('cc', 'gg'):
            for code in (0, 1, 3):
                with self.subTest(launcher=launcher, status=code):
                    status, _ = self.run_launcher(launcher, prelude='DISABLE_AUTO_TITLE=keep; ',
                                                  STUB_STATUS=str(code))
                    self.assertEqual(status, [str(code), 'keep'])

    def test_titles_keep_only_printable_text_whatever_the_locale(self):
        # C0, DEL, C1 as UTF-8 (C2 9C), a raw C1 byte (9C) and a stray continuation byte (A0) go;
        # ASCII punctuation and real UTF-8 (é, 日) stay, in the C locale and in UTF-8 alike.
        words = ("fix-login $'caf\\xc3\\xa9' $'\\xe6\\x97\\xa5' $'a\\x07b\\x1b[31m\\x7f' "
                 "$'c\\xc2\\x9cd\\x9ce\\xa0f'")
        expected = ' fix-login café 日 ab[31m cdef'.encode()
        for locale in ('C', 'en_US.UTF-8'):
            for launcher in ('cc', 'gg'):
                with self.subTest(locale=locale, launcher=launcher):
                    _, titles = self.run_launcher(launcher, words=words, LC_ALL=locale)
                    self.assertEqual(len(titles), 1, titles)
                    self.assertTrue(titles[0].endswith(expected), titles)

    def test_titles_follow_the_well_formed_utf8_table(self):
        # Unicode Table 3-7 boundaries: each valid sequence stays as is; each malformed one goes whole.
        valid = (b'\xc2\xa0', b'\xdf\xbf', b'\xe0\xa0\x80', b'\xed\x9f\xbf', b'\xee\x80\x80',
                 b'\xf0\x90\x80\x80', b'\xf4\x8f\xbf\xbf')
        malformed = (b'\xc2\x80', b'\xc2\x9f', b'\xc0\x9b', b'\xc1\xbf', b'\xe0\x80\x9b', b'\xe0\x9f\xbf',
                     b'\xed\xa0\x80', b'\xed\xbf\xbf', b'\xf0\x80\x80\x9b', b'\xf0\x8f\xbf\xbf',
                     b'\xf4\x90\x80\x80', b'\xf5\x80\x80\x80', b'\xff', b'\xe6\x97', b'\x80')
        quote = lambda raw: "$'" + ''.join(f'\\x{byte:02x}' for byte in raw) + "'"
        words = ' '.join(quote(b'v' + raw + b'v') for raw in valid + malformed)
        expected = b' ' + b' '.join(b'v' + raw + b'v' for raw in valid) + b' ' + b' '.join(b'vv' for _ in malformed)
        for locale in ('C', 'en_US.UTF-8'):
            for launcher in ('cc', 'gg'):
                with self.subTest(locale=locale, launcher=launcher):
                    _, titles = self.run_launcher(launcher, words=words, LC_ALL=locale)
                    self.assertEqual(len(titles), 1, titles)
                    self.assertTrue(titles[0].endswith(expected), (titles[0], expected))

    def test_cc_and_gg_share_one_title_filter(self):
        def helper(name):
            text = (ROOT / 'config/zsh' / name).read_text()
            start = text.index('# _agent_title_text TEXT:')
            return text[start:text.index('\n}\n', start)]
        self.assertEqual(helper('cc.zsh'), helper('gg.zsh'))

    def test_a_folder_name_cannot_end_or_inject_the_title(self):
        folder = self.home / 'evil\x1b]0;pwned\x07dir'
        folder.mkdir()
        for launcher in ('cc', 'gg'):
            with self.subTest(launcher):
                _, titles = self.run_launcher(launcher, words='', cwd=folder)
                self.assertEqual(len(titles), 1, titles)
                self.assertTrue(titles[0].endswith(b']0;pwneddir'), titles)

    def test_inside_rmux_both_launchers_rename_the_window_literally(self):
        for launcher, program in (('cc', 'claude'), ('gg', 'copilot')):
            with self.subTest(launcher):
                self.capture.unlink(missing_ok=True)
                self.run_launcher(launcher, words='"end;"', RMUX='/tmp/rmux,1,0', TMUX='/tmp/rmux,1,0')
                calls = self.calls()
                renames = [call[1] for call in calls if call[0] == 'rmux']
                self.assertEqual(len(renames), 1, calls)
                self.assertEqual(renames[0][:2], ['rename-window', '--'])
                self.assertTrue(renames[0][2].endswith(' end\\;'), renames)
                self.assertEqual([call[0] for call in calls if call[0] in ('claude', 'copilot')], [program])
                self.assertNotIn('tmux-store', [call[0] for call in calls])

    def test_no_wrap_helpers_or_opt_out_remain(self):
        self.shell(LAUNCHERS + 'for f in _mux_backend _mux_should_wrap _mux_open _mux_runtime_ok; do '
                   '(( $+functions[$f] )) && { print -r -- "$f"; exit 1; }; done; '
                   '(( ${+_mux_tmux_runtimes} || ${+_mux_rmux_runtimes} )) && exit 1; exit 0')
        for name in ('cc.zsh', 'gg.zsh', 'zz-tmux.zsh'):
            self.assertNotIn('CC_GG_INLINE', (ROOT / 'config/zsh' / name).read_text(), name)

if __name__ == '__main__':
    unittest.main()

#!/usr/bin/env python3
"""Named launchers and scoped installers; never contact services or clean caches."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[2]
PATH = '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'
JOBS = {
    'npm-cache-clean': ('Weekly npm Cache Cleanup',
                        ['__REPO_ROOT__/scripts/launchd/clean-npm-caches.sh']),
}


def expected_job(job, home='__HOME__', repo='__REPO_ROOT__'):
    name, arguments = JOBS[job]
    expected = {
        'Label': f'com.d0n9x1n.{job}',
        'ProgramArguments': [f'{home}/.local/libexec/{name}',
                             *(arg.replace('__REPO_ROOT__', repo) for arg in arguments)],
        'EnvironmentVariables': {'PATH': PATH},
        'RunAtLoad': False,
        'StandardOutPath': f'{home}/Library/Logs/{job}.out.log',
        'StandardErrorPath': f'{home}/Library/Logs/{job}.err.log',
        'WorkingDirectory': home,
        'ProcessType': 'Background',
        'StartCalendarInterval': {'Weekday': 0, 'Hour': 3, 'Minute': 17},
    }
    return expected


class LauncherTests(unittest.TestCase):
    def test_exact_template_metadata(self):
        for job in JOBS:
            with self.subTest(job=job):
                path = REPO / f'config/launchd/com.d0n9x1n.{job}.plist'
                self.assertEqual(plistlib.loads(path.read_bytes()), expected_job(job))

    def test_manifest_entries(self):
        manifest = (REPO / 'config/manifest.tsv').read_text().splitlines()
        for name, _ in JOBS.values():
            self.assertIn(f'link\tscripts/launchd/{name}\t.local/libexec/{name}', manifest)

    def test_launchers_preserve_arguments_environment_exit_and_pid(self):
        env = {key: value for key, value in os.environ.items() if key != 'BASH_ENV'}
        env['LAUNCHER_SENTINEL'] = 'unchanged & <value>'
        command = 'printf "%s\\n" "$$" "$BASH" "$LAUNCHER_SENTINEL" "$0" "$@"; exit 23'
        for job, (name, _) in JOBS.items():
            with self.subTest(job=job):
                launcher = REPO / 'scripts/launchd' / name
                self.assertEqual(launcher.read_text(), '#!/bin/bash\nexec /bin/bash "$@"\n')
                self.assertTrue(os.access(launcher, os.X_OK))
                process = subprocess.Popen([
                    str(launcher), '-c', command, 'name with spaces',
                    'argument with spaces', '', '*literal*', '& <xml> "quotes"'],
                    env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                stdout, stderr = process.communicate(timeout=5)
                self.assertEqual(process.returncode, 23, stderr)
                self.assertEqual(stdout.splitlines(), [
                    str(process.pid), '/bin/bash', env['LAUNCHER_SENTINEL'],
                    'name with spaces', 'argument with spaces', '', '*literal*',
                    '& <xml> "quotes"'])


OLD_JOBS = ('com.d0n9x1n.copilot-relay-healthcheck', 'com.d0n9x1n.copilot-relay')
OLD_FILES = [*(f'Library/LaunchAgents/{label}.plist' for label in OLD_JOBS),
             *(f'Library/Logs/{name}.log' for name in (
                 'copilot-relay.out', 'copilot-relay.err', 'copilot-relay-healthcheck',
                 'copilot-relay-healthcheck.out', 'copilot-relay-healthcheck.err')),
             *(f'Library/Caches/copilot-relay-healthcheck.{state}' for state in (
                 'deep', 'ready', 'misses', 'maintenance'))]
NEW_JOB = 'copilot-relay-background'


class ScopedInstallerTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix='launcher-install-')
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.home = self.root / 'home & <space> "double" \'single\' | pipe'
        self.repo = self.root / 'repo & <space> "double" \'single\' | pipe'
        self.home.mkdir()
        self.repo.mkdir()
        files = ['install.sh', 'scripts/apollo-theme.sh', 'config/manifest.tsv',
                 'scripts/launchd/clean-npm-caches.sh']
        for job, (name, _) in JOBS.items():
            files += [f'config/launchd/com.d0n9x1n.{job}.plist', f'scripts/launchd/{name}']
        for relative in files:
            source = REPO / relative
            if source.exists():
                dest = self.repo / relative
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(source, dest)
        (self.home / '.copilot-relay').mkdir()
        (self.home / '.copilot-relay/github_token').write_text('token\n')
        self.events = self.home / 'events.jsonl'
        self.env = {key: value for key, value in os.environ.items() if key != 'BASH_ENV'}
        self.env.update(HOME=str(self.home), PATH='/usr/bin:/bin:/usr/sbin:/sbin',
                        TEST_PYTHON=sys.executable, MISSING_CLI='0', SKIP_NPM_GLOBALS='0',
                        BACKGROUND='1', START_RC='0', RESTART_RC='0', STOP_RC='0', STATUS_RC='0',
                        STUCK_JOB='')
        self.jobs = self.home / 'jobs'
        self.jobs.mkdir()

    def run_installer(self, commands):
        script = '''set -euo pipefail
DOT_CONFIGS_INSTALL_LIB_ONLY=1 source "$1/install.sh"
record() {
    "$TEST_PYTHON" -c 'import json, sys; f = open(sys.argv[1], "a"); f.write(json.dumps(sys.argv[2:]) + "\\n")' "$HOME/events.jsonl" "$@"
}
have_cmd() {
    if [ "$1" = copilot-relay ]; then test "$MISSING_CLI" = 0; else command -v "$1" >/dev/null; fi
}
launchctl() {
    record launchctl "$@"
    local label="${2##*/}"
    case "$1" in
        print) test -f "$HOME/jobs/$label" ;;
        bootout) [ "$STUCK_JOB" = "$label" ] || rm -f "$HOME/jobs/$label" ;;
        bootstrap) label="${3##*/}"; touch "$HOME/jobs/${label%.plist}" ;;
        *) return 98 ;;
    esac
}
sleep() { record sleep "$@"; }
run_with_deadline() { record deadline "$@"; shift; "$@"; }
npm() { record forbidden npm "$@"; return 99; }
curl() { record forbidden curl "$@"; return 99; }
copilot-relay() {
    case "$*" in
        'start --help') [ "$BACKGROUND" = 0 ] || echo '  --background  Run at every login'; return 0 ;;
    esac
    record copilot-relay "$@"
    case "$*" in
        stop) return "$STOP_RC" ;;
        status) return "$STATUS_RC" ;;
        restart)
            # Without its job a real restart would run in the foreground and never return.
            [ -f "$HOME/jobs/copilot-relay-background" ] || { record forbidden restart; return 99; }
            return "$RESTART_RC" ;;
        'start --background')
            # The real command refuses beside another job that names copilot-relay.
            ! grep -ls copilot-relay "$HOME"/Library/LaunchAgents/com.*.plist || { record forbidden beside; return 1; }
            [ "$START_RC" != 0 ] || touch "$HOME/jobs/copilot-relay-background"
            return "$START_RC" ;;
        *) record forbidden copilot-relay "$@"; return 99 ;;
    esac
}
''' + commands
        result = subprocess.run(['/bin/bash', '-c', script, 'test', str(self.repo)],
                                env=self.env, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.calls('forbidden'), [])
        return result

    def calls(self, kind):
        if not self.events.exists():
            return []
        return [row[1:] for row in map(json.loads, self.events.read_text().splitlines())
                if row[0] == kind]

    def assert_installed(self, job):
        name = JOBS[job][0]
        installed = self.home / '.local/libexec' / name
        self.assertTrue(installed.is_symlink())
        self.assertEqual(installed.resolve(), self.repo / 'scripts/launchd' / name)
        self.assertTrue(os.access(installed, os.X_OK))
        plist = self.home / f'Library/LaunchAgents/com.d0n9x1n.{job}.plist'
        self.assertEqual(plistlib.loads(plist.read_bytes()),
                         expected_job(job, str(self.home), str(self.repo)))

    def test_npm_install_twice_bootstraps_only_its_job_without_kickstart(self):
        self.run_installer('''install_npm_cache_clean 501
cp "$HOME/Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist" "$HOME/first.plist"
install_npm_cache_clean 501
cmp "$HOME/first.plist" "$HOME/Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist"
''')
        self.assert_installed('npm-cache-clean')
        label = 'gui/501/com.d0n9x1n.npm-cache-clean'
        plist = str(self.home / 'Library/LaunchAgents/com.d0n9x1n.npm-cache-clean.plist')
        self.assertEqual(self.calls('launchctl'),
                         [['print', label], ['bootout', label], ['print', label],
                          ['bootstrap', 'gui/501', plist]] * 2)
        self.assertEqual(self.calls('curl'), [])
        self.assertEqual(list((self.home / '.local/libexec').glob('*.bak.*')), [])
        self.assertEqual([p.name for p in (self.home / 'Library/LaunchAgents').iterdir()],
                         ['com.d0n9x1n.npm-cache-clean.plist'])

    def add_old_jobs(self):
        for relative in OLD_FILES:
            path = self.home / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('copilot-relay')
        (self.home / 'Library/Caches/copilot-relay-healthcheck.failed').mkdir()
        libexec = self.home / '.local/libexec'
        libexec.mkdir(parents=True)
        for name in ('Copilot Relay', 'Copilot Relay Health Check'):
            (libexec / name).symlink_to(self.repo / 'scripts/launchd' / name)
        for label in OLD_JOBS:
            (self.jobs / label).touch()

    def old_leftovers(self):
        return [path for path in self.home.rglob('*')
                if 'copilot-relay' in path.name.lower().replace(' ', '-')
                and path.name not in ('.copilot-relay', NEW_JOB)]

    def install(self):
        """Run the relay step as install.sh does; True when it reports success."""
        result = self.run_installer(
            'if install_copilot_relay 501; then echo RELAY-OK; else echo RELAY-FAILED; fi\n')
        self.assertIn('RELAY-', result.stdout)
        return 'RELAY-OK' in result.stdout, result

    def test_relay_replaces_the_old_jobs_watchdog_first(self):
        self.add_old_jobs()
        # The old job never wrote this name.
        own = self.home / 'Library/Logs/copilot-relay.log'
        own.write_text('mine')
        ok, _ = self.install()
        self.assertTrue(ok)
        self.assertEqual(own.read_text(), 'mine')
        own.unlink()
        self.assertEqual([call[1] for call in self.calls('launchctl') if call[0] == 'bootout'],
                         [f'gui/501/{label}' for label in OLD_JOBS])
        self.assertEqual(self.calls('copilot-relay'), [['stop'], ['start', '--background'], ['status']])
        self.assertEqual(self.old_leftovers(), [])
        self.assertEqual([path.name for path in self.jobs.iterdir()], [NEW_JOB])

    def test_relay_second_install_restarts_the_same_job(self):
        self.assertTrue(self.install()[0])
        self.events.unlink()
        self.assertTrue(self.install()[0])
        self.assertEqual(self.calls('copilot-relay'), [['restart'], ['status']])

    def test_relay_keeps_files_it_did_not_write(self):
        libexec = self.home / '.local/libexec'
        agents = self.home / 'Library/LaunchAgents'
        libexec.mkdir(parents=True)
        agents.mkdir(parents=True)
        (libexec / 'Copilot Relay').write_text('mine')
        (agents / 'org.example.plist').write_text('mine')
        log = self.home / 'Library/Logs/copilot-relay.out.log'
        log.parent.mkdir(parents=True)
        log.write_text('mine')
        cache = self.home / 'Library/Caches/copilot-relay-healthcheck.mine'
        cache.mkdir(parents=True)
        self.assertTrue(self.install()[0])
        self.assertEqual((libexec / 'Copilot Relay').read_text(), 'mine')
        self.assertTrue((agents / 'org.example.plist').exists())
        self.assertTrue(cache.exists())
        self.assertEqual(log.read_text(), 'mine')

    def test_relay_old_job_that_stays_loaded_fails_without_a_start(self):
        for label in OLD_JOBS:
            with self.subTest(label=label):
                self.env['STUCK_JOB'] = label
                (self.jobs / label).touch()
                ok, result = self.install()
                self.assertFalse(ok)
                self.assertIn(f'could not unload {label}', result.stdout)
                self.assertEqual(self.calls('copilot-relay'), [])
                (self.jobs / label).unlink()

    def test_relay_too_old_for_background_changes_nothing_and_fails(self):
        self.add_old_jobs()
        self.env['BACKGROUND'] = '0'
        ok, result = self.install()
        self.assertFalse(ok)
        self.assertIn('1.0.0', result.stdout)
        self.assertEqual(self.calls('copilot-relay'), [])
        self.assertEqual(self.calls('launchctl'), [])
        self.assertTrue(all((self.home / relative).exists() for relative in OLD_FILES))

    def test_relay_start_or_restart_failure_is_reported(self):
        self.env['START_RC'] = '1'
        ok, result = self.install()
        self.assertFalse(ok)
        self.assertIn('did not start', result.stdout)
        self.env.update(START_RC='0', RESTART_RC='1')
        (self.jobs / NEW_JOB).touch()
        ok, result = self.install()
        self.assertFalse(ok)
        self.assertIn('did not start', result.stdout)

    def test_relay_stop_failure_still_tries_to_start(self):
        # start --background itself refuses while the port is in use.
        self.env['STOP_RC'] = '1'
        self.assertTrue(self.install()[0])
        self.assertEqual(self.calls('copilot-relay'), [['stop'], ['start', '--background'], ['status']])

    def test_relay_that_does_not_answer_after_a_start_fails(self):
        # start --background returns 0 without a check when its job already runs.
        self.env['STATUS_RC'] = '2'
        for loaded in (False, True):
            with self.subTest(loaded=loaded):
                ok, result = self.install()
                self.assertFalse(ok)
                self.assertIn('does not answer', result.stdout)

    def test_relay_commands_have_a_deadline(self):
        self.assertTrue(self.install()[0])
        self.assertTrue(self.install()[0])
        self.assertEqual([call[1:] for call in self.calls('deadline')],
                         [['copilot-relay', 'stop'], ['copilot-relay', 'start', '--background'],
                          ['copilot-relay', 'restart']])

    def test_deadline_ends_a_command_that_stays_in_the_foreground(self):
        script = 'DOT_CONFIGS_INSTALL_LIB_ONLY=1 source "$1/install.sh"; shift; run_with_deadline "$@"'
        for command, expected in ((['1', '/bin/sleep', '30'], 142), (['9', '/bin/sh', '-c', 'exit 3'], 3)):
            result = subprocess.run(['/bin/bash', '-c', script, 'test', str(self.repo), *command],
                                    env=self.env, capture_output=True, timeout=10)
            self.assertEqual(result.returncode, expected)

    def test_relay_cleanup_that_cannot_delete_fails(self):
        self.add_old_jobs()
        for relative in ('Library/Logs', 'Library/LaunchAgents', '.local/libexec'):
            with self.subTest(relative=relative):
                folder = self.home / relative
                folder.chmod(0o500)
                self.addCleanup(folder.chmod, 0o700)
                self.assertFalse(self.install()[0])
                self.assertEqual(self.calls('copilot-relay'), [])
                folder.chmod(0o700)
        # The next run finishes what the failed ones left.
        self.assertTrue(self.install()[0])
        self.assertEqual(self.old_leftovers(), [])

    def test_relay_missing_cli_fails_unless_npm_was_skipped(self):
        self.env['MISSING_CLI'] = '1'
        self.add_old_jobs()
        for skip, expected in (('0', False), ('1', True)):
            with self.subTest(skip=skip):
                self.env['SKIP_NPM_GLOBALS'] = skip
                ok, result = self.install()
                self.assertEqual(ok, expected)
                self.assertIn('not on PATH', result.stdout)
                self.assertEqual(self.old_leftovers(), [])
                self.assertEqual(list(self.jobs.iterdir()), [])

    def test_relay_missing_auth_fails_and_never_starts_a_sign_in(self):
        self.add_old_jobs()
        token = self.home / '.copilot-relay/github_token'
        token.write_text(' \n')
        self.assertFalse(self.install()[0])
        token.unlink()
        ok, result = self.install()
        self.assertFalse(ok)
        self.assertEqual(self.calls('copilot-relay'), [])
        self.assertEqual(self.old_leftovers(), [])
        self.assertIn('ACTION REQUIRED', result.stderr)
        self.assertIn('copilot-relay auth', result.stderr)

    def test_install_ends_non_zero_when_the_relay_failed(self):
        text = (REPO / 'install.sh').read_text()
        self.assertIn('install_copilot_relay "$uid" || relay_failed=1\n', text)
        end = text[text.index('install_step "done"'):]
        for failed, code in (('0', 0), ('1', 1)):
            with self.subTest(failed=failed):
                result = subprocess.run(
                    ['/bin/bash', '-ec', f'install_step() {{ :; }}; relay_failed={failed}\n{end}'],
                    capture_output=True, text=True, timeout=5)
                self.assertEqual(result.returncode, code)
                self.assertEqual('Error: copilot-relay' in result.stdout, failed == '1')


if __name__ == '__main__':
    unittest.main()

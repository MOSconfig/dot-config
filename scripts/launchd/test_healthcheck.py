#!/usr/bin/env python3
import json
import os
import plistlib
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest


SCRIPT = Path(__file__).with_name('copilot-relay-healthcheck.sh')
LAUNCHER = SCRIPT.with_name('Copilot Relay Health Check')
REPO = SCRIPT.parents[2]
# The fake relay PID is 9912345: above any PID macOS or Linux assigns. With a lower one, a real
# helper process could get the same PID, and the script's cleanup of it would look like a relay kill.


def lstart(seconds):
    return ' '.join(time.strftime('%a %b %e %H:%M:%S %Y', time.localtime(seconds)).split())


def stub(kind):
    root = Path(os.environ['WATCHDOG_TEST_ROOT'])
    fixture = json.loads((root / 'fixture.json').read_text())
    events = root / 'events'
    previous = events.read_text().splitlines() if events.exists() else []
    if kind == 'kill' and sys.argv[-1] != fixture.get('pid', '9912345'):
        raise SystemExit(3)
    with events.open('a') as log:
        log.write(json.dumps([kind, *sys.argv[3:]]) + '\n')
    with (root / 'times').open('a') as log:
        log.write(json.dumps([time.monotonic(), kind, *sys.argv[3:]]) + '\n')
    if kind == 'curl':
        time.sleep(fixture.get('curl_sleep', 0))
        count = sum(json.loads(line)[0] == 'curl' for line in previous)
        codes = fixture['health']
        print(codes[min(count, len(codes) - 1)], end='')
        raise SystemExit(fixture.get('curl_rc', 0))
    elif kind == 'probe':
        (root / 'probe.pid').write_text(str(os.getpid()))
        if fixture.get('hang'):
            time.sleep(30)
        time.sleep(fixture.get('probe_sleep', 0))
        print(fixture.get('output', '{}'))
        raise SystemExit(fixture['rc'])
    elif kind == 'launchctl':
        if sys.argv[3] == 'print':
            raise SystemExit(0 if fixture.get('loaded', True) else 1)
        if sys.argv[3] == 'list':
            time.sleep(fixture.get('launchctl_sleep', 0))
            if fixture.get('launchctl_rc'):
                raise SystemExit(fixture['launchctl_rc'])
        if sys.argv[3] == 'list' and fixture.get('loaded', True):
            pid = fixture.get('pid', '9912345')
            if killed(previous, fixture) and fixture.get('after_term') == 'replaced':
                pid = '45678'
            print(f'{pid}\t{fixture.get("last_exit", 0)}\t'
                  'com.d0n9x1n.copilot-relay')
        if sys.argv[3] in ('kickstart', 'bootstrap'):
            raise SystemExit(fixture.get('restart_rc', 0))
    elif kind == 'lsof':
        time.sleep(fixture.get('lsof_sleep', 0))
        if fixture.get('marker_at') == 'lsof':
            touch_marker(root)
        count = sum(json.loads(line)[0] == 'curl' for line in previous)
        code = fixture['health'][min(max(count - 1, 0), len(fixture['health']) - 1)]
        owners = fixture.get('owners', [fixture.get('pid', '9912345')] if code == '200' else [])
        if fixture.get('owners_after_first') is not None and any(
                json.loads(line)[0] == 'lsof' for line in previous):
            owners = fixture['owners_after_first']
        if killed(previous, fixture) and fixture.get('after_term', 'gone') == 'gone':
            owners = []
        for pid in owners:
            print(f'p{pid}')
        raise SystemExit(0 if owners else 1)
    elif kind == 'ps':
        time.sleep(fixture.get('ps_sleep', 0))
        inspected = any(json.loads(line)[0] == 'ps' for line in previous)
        if fixture.get('ps_rc') or (inspected and fixture.get('ps_rc_after_first')):
            raise SystemExit(fixture.get('ps_rc') or fixture['ps_rc_after_first'])
        signals = [json.loads(line)[1] for line in previous if json.loads(line)[0] == 'kill']
        after = fixture.get('after_term', 'gone')
        if '-KILL' in signals or (signals and after == 'gone'):
            raise SystemExit(1)
        print(fixture['generation'])
    elif kind == 'kill':
        if fixture.get('marker_at') == 'kill':
            touch_marker(root)
    elif kind == 'osascript':
        raise SystemExit(fixture.get('notification_rc', 0))
    else:
        raise AssertionError(kind)


def touch_marker(root):
    marker = root / 'Library/Caches/copilot-relay-healthcheck.maintenance'
    marker.parent.mkdir(parents=True, exist_ok=True)
    marker.touch()


def killed(previous, fixture):
    return any(json.loads(line)[0] == 'kill' for line in previous)


class LauncherTests(unittest.TestCase):
    def test_template_keeps_job_identity_and_schedule(self):
        template = REPO / 'config/launchd/com.d0n9x1n.copilot-relay-healthcheck.plist'
        job = plistlib.loads(template.read_bytes())
        self.assertEqual(job['Label'], 'com.d0n9x1n.copilot-relay-healthcheck')
        self.assertEqual(job['ProgramArguments'], [
            '__HOME__/.local/libexec/Copilot Relay Health Check',
            '__REPO_ROOT__/scripts/launchd/copilot-relay-healthcheck.sh'])
        self.assertEqual(job['StartInterval'], 15)
        self.assertIs(job['RunAtLoad'], True)
        self.assertEqual(job['EnvironmentVariables']['PATH'],
                         '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin')
        self.assertEqual(job['WorkingDirectory'], '__HOME__')
        self.assertEqual(job['ProcessType'], 'Standard')
        for key, suffix in [('StandardOutPath', 'out'), ('StandardErrorPath', 'err')]:
            self.assertEqual(job[key], f'__HOME__/Library/Logs/copilot-relay-healthcheck.{suffix}.log')
        self.assertIn('link\tscripts/launchd/Copilot Relay Health Check\t'
                      '.local/libexec/Copilot Relay Health Check\n',
                      (REPO / 'config/manifest.tsv').read_text())

    def test_relay_template_runs_at_interactive_priority(self):
        template = REPO / 'config/launchd/com.d0n9x1n.copilot-relay.plist'
        job = plistlib.loads(template.read_bytes())
        self.assertEqual(job['ProcessType'], 'Interactive')
        self.assertNotIn('Nice', job)

    def test_launcher_preserves_bash_arguments_exit_and_pid(self):
        env = {k: v for k, v in os.environ.items() if k != 'BASH_ENV'}
        process = subprocess.Popen([
            str(LAUNCHER), '-c', 'printf "%s\\n" "$$" "$BASH" "$0" "$@"; exit 23',
            'name with spaces', 'argument with spaces', '', '*literal*'],
            env=env, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        stdout, stderr = process.communicate(timeout=5)
        self.assertEqual(process.returncode, 23, stderr)
        self.assertEqual(stdout.splitlines(), [str(process.pid), '/bin/bash',
                         'name with spaces', 'argument with spaces', '', '*literal*'])

    def test_scoped_install_twice_touches_only_healthcheck(self):
        with tempfile.TemporaryDirectory(prefix='healthcheck-install-') as root:
            home = Path(root) / 'home & space'
            home.mkdir()
            (home / '.copilot-relay').mkdir()
            (home / '.copilot-relay/github_token').touch()
            script = '''set -euo pipefail
DOT_CONFIGS_INSTALL_LIB_ONLY=1 source "$1/install.sh"
have_cmd() { return 0; }
launchctl() {
    printf '%s\\n' "$*" >>"$HOME/calls"
    case "$1" in
        print) test -f "$HOME/loaded" ;;
        bootout) rm -f "$HOME/loaded" ;;
        bootstrap) touch "$HOME/loaded" ;;
        kickstart) return 0 ;;
        *) return 1 ;;
    esac
}
install_copilot_relay_healthcheck 501
install_copilot_relay_healthcheck 501
'''
            result = subprocess.run(['/bin/bash', '-c', script, 'test', str(REPO)],
                                    env=dict(os.environ, HOME=str(home)), capture_output=True,
                                    text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stderr)
            installed = home / '.local/libexec/Copilot Relay Health Check'
            self.assertTrue(installed.is_symlink())
            self.assertEqual(installed.resolve(), LAUNCHER.resolve())
            self.assertTrue(os.access(installed, os.X_OK))
            job = plistlib.loads((home / 'Library/LaunchAgents/'
                                  'com.d0n9x1n.copilot-relay-healthcheck.plist').read_bytes())
            self.assertEqual(job['ProgramArguments'], [str(installed), str(SCRIPT)])
            calls = (home / 'calls').read_text().splitlines()
            self.assertEqual(sum(call.startswith('bootstrap ') for call in calls), 2)
            self.assertEqual(sum(call.startswith('kickstart ') for call in calls), 0)
            for call in calls:
                self.assertIn('com.d0n9x1n.copilot-relay-healthcheck', call)


class WatchdogTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='watchdog-test-')
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.events = self.root / 'events'
        self.log = self.root / 'health.log'
        self.stamp = self.root / 'deep.stamp'
        bootstrap = self.root / 'stubs.bash'
        bootstrap.write_text('''curl() { "$WATCHDOG_PYTHON" "$WATCHDOG_STUB" stub curl "$@"; }
launchctl() { "$WATCHDOG_PYTHON" "$WATCHDOG_STUB" stub launchctl "$@"; }
lsof() { "$WATCHDOG_PYTHON" "$WATCHDOG_STUB" stub lsof "$@"; }
ps() { "$WATCHDOG_PYTHON" "$WATCHDOG_STUB" stub ps "$@"; }
osascript() { "$WATCHDOG_PYTHON" "$WATCHDOG_STUB" stub osascript "$@"; }
copilot-relay() { exec "$WATCHDOG_PYTHON" "$WATCHDOG_STUB" stub probe "$@"; }
kill() {
    local rc=0
    "$WATCHDOG_PYTHON" "$WATCHDOG_STUB" stub kill "$@" || rc=$?
    [ "$rc" = 3 ] || return "$rc"
    builtin kill "$@"
}
''')
        self.env = dict(os.environ, HOME=str(self.root), BASH_ENV=str(bootstrap),
                        WATCHDOG_TEST_ROOT=str(self.root), WATCHDOG_PYTHON=sys.executable,
                        WATCHDOG_STUB=str(Path(__file__).resolve()),
                        COPILOT_RELAY_HEALTH_LOG=str(self.log),
                        COPILOT_RELAY_DEEP_STAMP=str(self.stamp),
                        COPILOT_RELAY_DEEP_INTERVAL='900', COPILOT_RELAY_DEEP_MAX_TIME='5',
                        COPILOT_RELAY_HEALTH_FAILURES='1',
                        COPILOT_RELAY_PLIST=str(self.root / 'relay.plist'))
        Path(self.env['COPILOT_RELAY_PLIST']).touch()
        (self.root / '.copilot-relay').mkdir()
        (self.root / '.copilot-relay/github_token').touch()
        self.fresh = lstart(time.time())
        self.work = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(120)'])
        self.addCleanup(self.stop_work)

    def stop_work(self):
        self.work.terminate()
        self.work.wait(timeout=5)

    def run_watchdog(self, rc=2, health=None, expected_rc=0, timeout=15, **extra):
        fixture = dict(rc=rc, health=health or ['200'], **extra)
        fixture.setdefault('generation', self.fresh)
        (self.root / 'fixture.json').write_text(json.dumps(fixture))
        result = subprocess.run([str(LAUNCHER), str(SCRIPT)], env=self.env, text=True,
                                capture_output=True, timeout=timeout)
        self.assertEqual(result.returncode, expected_rc, result.stderr)
        self.assertIsNone(self.work.poll(), 'in-flight work was terminated')
        return self.log.read_text() if self.log.exists() else ''

    def calls(self, kind):
        if not self.events.exists():
            return []
        rows = [json.loads(line) for line in self.events.read_text().splitlines()]
        return [row[1:] for row in rows if row[0] == kind]

    def recovery_calls(self):
        return [call for call in self.calls('launchctl') if call[0] not in ('list', 'print')]

    def kills(self):
        return [call[0] for call in self.calls('kill')]

    def mark_ready(self, generation=None):
        generation = generation or self.fresh
        state = self.root / 'Library/Caches/copilot-relay-healthcheck.ready'
        state.parent.mkdir(parents=True, exist_ok=True)
        state.write_text(f'9912345 {generation}\n')

    def test_healthy_relay_survives_every_deep_result(self):
        for rc in (0, 1, 2, 124, 9):
            with self.subTest(rc=rc):
                self.stamp.unlink(missing_ok=True)
                self.events.unlink(missing_ok=True)
                log = self.run_watchdog(rc)
                self.assertEqual(self.recovery_calls(), [])
                self.assertEqual(len(self.calls('probe')), 1)
                self.assertEqual(len(self.calls('curl')), 3)
                if rc:
                    self.assertIn(f'exit {rc}', log)
                    self.assertIn('leaving', log)

    def test_failure_is_stamped_and_not_repeated(self):
        self.run_watchdog(2)
        self.assertTrue(self.stamp.exists())
        self.run_watchdog(2)
        self.assertEqual(len(self.calls('probe')), 1)
        self.assertEqual(self.recovery_calls(), [])

    def test_disabled_deep_check(self):
        self.env['COPILOT_RELAY_DEEP_INTERVAL'] = '0'
        self.run_watchdog()
        self.assertEqual(self.calls('probe'), [])
        self.assertFalse(self.stamp.exists())

    def test_crashed_service_uses_keepalive_without_duplicate_start(self):
        log = self.run_watchdog(health=['000'], pid='-', last_exit=1)
        self.assertEqual(self.calls('probe'), [])
        self.assertEqual(self.recovery_calls(), [])
        self.assertIn('KeepAlive', log)
        self.assertEqual(len(self.calls('osascript')), 1)

    def test_service_dies_during_probe(self):
        for rc in (1, 2, 124, 9):
            with self.subTest(rc=rc):
                self.stamp.unlink(missing_ok=True)
                self.events.unlink(missing_ok=True)
                self.run_watchdog(rc, health=['200', '000'])
                self.assertEqual(self.kills(), ['-TERM'])
                self.assertEqual(self.recovery_calls(), [])
                self.assertEqual(len(self.calls('probe')), 1)

    def test_unloaded_service_bootstraps(self):
        self.run_watchdog(health=['000', '200'], loaded=False)
        self.assertEqual([call[0] for call in self.recovery_calls()], ['bootstrap'])

    def test_timeout_only_stops_diagnostic(self):
        self.env['COPILOT_RELAY_DEEP_MAX_TIME'] = '1'
        log = self.run_watchdog(hang=True)
        self.assertIn('exit 124', log)
        self.assertEqual(self.recovery_calls(), [])
        self.assertTrue(self.stamp.exists())
        with self.assertRaises(ProcessLookupError):
            os.kill(int((self.root / 'probe.pid').read_text()), 0)
        self.run_watchdog()
        self.assertEqual(len(self.calls('probe')), 1)

    def test_safe_diagnostics_only(self):
        output = json.dumps({'running': True, 'config': {'token': 'SECRET_TOKEN'},
                             'health': {'ok': True, 'ms': 4.9, 'detail': 'private prompt'},
                             'deep': {'ok': False, 'ms': 120, 'detail': 'http 503: SECRET_TOKEN\nforged log'}})
        log = self.run_watchdog(output=output)
        self.assertIn('"running":true', log)
        self.assertIn('"health_ok":true', log)
        self.assertIn('"health_ms":4', log)
        self.assertIn('"deep_ok":false', log)
        self.assertIn('"deep_http":503', log)
        for secret in ('SECRET_TOKEN', 'private prompt', 'forged log', 'config'):
            self.assertNotIn(secret, log)
        self.assertLess(len(log), 512)
        self.assertEqual(self.calls('probe'), [['status', '--deep', '--json']])
        self.assertEqual(self.recovery_calls(), [])

    def test_untrusted_field_types_are_discarded(self):
        output = json.dumps({'running': True, 'health': {'ok': 'SECRET_TOKEN', 'ms': -1},
                             'deep': {'ok': [], 'ms': 9999999999, 'detail': 'SECRET_TOKEN' * 1000}})
        log = self.run_watchdog(output=output)
        for field in ('health_ok', 'health_ms', 'deep_ok', 'deep_ms', 'deep_http'):
            self.assertIn(f'"{field}":null', log)
        self.assertNotIn('SECRET_TOKEN', log)
        self.assertLess(len(log), 512)
        self.assertEqual(self.recovery_calls(), [])

    def test_multiple_diagnostic_documents_are_rejected(self):
        output = '{"running":true,"health":{"ok":true}}\n{"running":true,"health":{"ok":false}}'
        log = self.run_watchdog(output=output)
        self.assertIn('diagnostic=unavailable', log)
        self.assertNotIn('"running"', log)
        self.assertEqual(self.recovery_calls(), [])

    def test_missing_or_invalid_running_is_rejected(self):
        for output in ('{}', '{"running":"true"}', '{"running":1}', '[]'):
            with self.subTest(output=output):
                self.stamp.unlink(missing_ok=True)
                self.log.unlink(missing_ok=True)
                log = self.run_watchdog(output=output)
                self.assertIn('diagnostic=unavailable', log)
                self.assertEqual(self.recovery_calls(), [])

    def test_malformed_diagnostic_is_not_logged(self):
        log = self.run_watchdog(output='SECRET_TOKEN\n\x1b[31m private prompt')
        self.assertNotIn('SECRET_TOKEN', log)
        self.assertNotIn('private prompt', log)
        self.assertIn('diagnostic=unavailable', log)
        self.assertEqual(self.recovery_calls(), [])

    def test_foreign_listener_notifies_once_without_starting(self):
        self.run_watchdog(health=['000', '200'], loaded=False, owners=['777'])
        self.run_watchdog(health=['200'], loaded=False, owners=['777'])
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(len(self.calls('osascript')), 1)
        self.assertIn('Another process is using the relay port.', self.calls('osascript')[0][1])

    def test_managed_recovery_rearms_failure_notification(self):
        self.run_watchdog(health=['000'], pid='-', last_exit=1)
        self.run_watchdog(health=['200'])
        self.run_watchdog(health=['000'], pid='-', last_exit=1)
        self.assertEqual(len(self.calls('osascript')), 2)

    def test_fresh_start_and_stale_exit_status_are_not_restarted(self):
        self.run_watchdog(health=['000'], last_exit=1)
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(self.calls('osascript'), [])

    def test_pid_reuse_does_not_kill_a_new_start(self):
        self.mark_ready(lstart(time.time() - 86400))
        self.run_watchdog(health=['000'])
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(self.kills(), [])

    def test_startup_warning_grace_does_not_reset_with_pid(self):
        state = self.root / 'Library/Caches/copilot-relay-healthcheck.starting'
        state.parent.mkdir(parents=True)
        state.write_text(f'{int(time.time()) - 31}\n')
        self.run_watchdog(health=['000'], pid='23456')
        self.run_watchdog(health=['000'], pid='34567')
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(len(self.calls('osascript')), 1)
        self.assertIn('taking longer than expected', self.calls('osascript')[0][1])

    def test_successful_probe_still_rechecks_local_health(self):
        self.run_watchdog(0, health=['200', '000'])
        self.assertEqual(self.kills(), ['-TERM'])

    def test_notification_failure_is_logged_and_does_not_repeat(self):
        log = self.run_watchdog(health=['000'], pid='-', last_exit=1, notification_rc=1)
        self.assertIn('notification failed', log)
        self.run_watchdog(health=['000'], pid='-', last_exit=1, notification_rc=1)
        self.assertEqual(len(self.calls('osascript')), 1)

    def test_local_checks_continue_during_hung_deep_probe(self):
        self.env['COPILOT_RELAY_DEEP_MAX_TIME'] = '20'
        self.run_watchdog(health=['200', '000'], hang=True, timeout=30)
        events = [json.loads(line) for line in (self.root / 'times').read_text().splitlines()]
        began = next(row[0] for row in events if row[1] == 'curl')
        dispatched = next(row[0] for row in events if row[1:3] == ['kill', '-TERM'])
        self.assertLess(dispatched - began, 15)
        with self.assertRaises(ProcessLookupError):
            os.kill(int((self.root / 'probe.pid').read_text()), 0)

    def test_probe_success_between_polls_detects_health_loss(self):
        self.run_watchdog(0, health=['200', '000'], probe_sleep=0.3)
        self.assertEqual(self.kills(), ['-TERM'])

    def test_multiple_listeners_are_not_restarted(self):
        self.run_watchdog(health=['000'], owners=['9912345', '777'])
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(len(self.calls('osascript')), 1)

    def test_foreign_takeover_before_restart_is_left_untouched(self):
        self.mark_ready()
        self.run_watchdog(health=['000'], owners=[], owners_after_first=['777'])
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(len(self.calls('osascript')), 1)

    def test_relay_ignoring_term_is_killed_after_grace(self):
        self.mark_ready()
        log = self.run_watchdog(health=['000'], after_term='same')
        self.assertEqual(self.kills(), ['-TERM', '-KILL'])
        self.assertIn('recovery requested', log)
        self.assertEqual(self.recovery_calls(), [])

    def test_replacement_during_grace_is_never_killed(self):
        self.mark_ready()
        self.run_watchdog(health=['000'], after_term='replaced')
        self.assertEqual(self.kills(), ['-TERM'])

    def test_replacement_check_uses_a_live_new_generation(self):
        self.mark_ready()
        self.run_watchdog(health=['000'], after_term='replaced')
        pids = [call[1] for call in self.calls('ps')]
        self.assertIn('45678', pids)

    def test_uu_starting_mid_run_stops_recovery_silently(self):
        self.mark_ready()
        log = self.run_watchdog(health=['000'], marker_at='lsof')
        self.assertEqual(self.kills(), [])
        self.assertEqual(self.calls('osascript'), [])
        self.assertNotIn('recovery requested', log)
        self.assertFalse((self.root / 'Library/Caches/copilot-relay-healthcheck.failed').exists())

    def test_uu_starting_mid_run_prevents_bootstrap(self):
        self.run_watchdog(health=['000'], loaded=False, marker_at='lsof')
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(self.calls('osascript'), [])

    def test_uu_starting_during_grace_prevents_kill(self):
        self.mark_ready()
        self.run_watchdog(health=['000'], after_term='same', marker_at='kill')
        self.assertEqual(self.kills(), ['-TERM'])

    def test_failed_curl_logs_one_000_code(self):
        self.mark_ready()
        log = self.run_watchdog(health=['000'], curl_rc=7)
        self.assertIn('local health 000;', log)
        self.assertNotIn('000000', log)

    def test_stalled_200_is_not_healthy(self):
        self.mark_ready()
        log = self.run_watchdog(health=['200'], curl_rc=28)
        self.assertEqual(self.kills(), ['-TERM'])
        self.assertNotIn('recovered', log)
        self.assertIn('local health 000;', log)

    def test_bound_relay_that_never_became_healthy_is_recovered(self):
        log = self.run_watchdog(health=['000'], owners=['9912345'])
        self.assertEqual(self.kills(), ['-TERM'])
        self.assertIn('never became healthy', log)
        self.assertEqual(len(self.calls('osascript')), 1)

    def test_unbound_relay_gets_the_preflight_budget_before_recovery(self):
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 1000))
        self.assertEqual(self.kills(), [])
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 1021))
        self.assertEqual(self.kills(), ['-TERM'])
        self.assertEqual(self.recovery_calls(), [])

    def test_unbound_deadline_follows_relay_config(self):
        config = self.root / '.copilot-relay/config.yaml'
        config.write_text('logRetentionDays: 1\nupstreamTimeoutSeconds: 30\n')
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 140))
        self.assertEqual(self.kills(), [])
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 151))
        self.assertEqual(self.kills(), ['-TERM'])
        self.events.unlink()
        config.write_text('upstreamTimeoutSeconds: 0\n')
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 86400))
        self.assertEqual(self.kills(), [])

    def test_fresh_maintenance_marker_pauses_recovery(self):
        marker = self.root / 'Library/Caches/copilot-relay-healthcheck.maintenance'
        marker.parent.mkdir(parents=True, exist_ok=True)
        marker.touch()
        log = self.run_watchdog(health=['000'], loaded=False)
        self.assertEqual(self.recovery_calls(), [])
        self.assertIn('restart by uu in progress', log)
        old = time.time() - 121
        os.utime(marker, (old, old))
        self.run_watchdog(health=['000'], loaded=False)
        self.assertEqual([call[0] for call in self.recovery_calls()], ['bootstrap'])

    def test_bootstrap_failure_is_not_reported_as_success(self):
        log = self.run_watchdog(health=['000'], loaded=False, restart_rc=7, expected_rc=1)
        self.assertIn('bootstrap failed', log)
        self.assertEqual([call[0] for call in self.recovery_calls()], ['bootstrap'])
        self.assertEqual(len(self.calls('osascript')), 1)

    def misses_file(self):
        return self.root / 'Library/Caches/copilot-relay-healthcheck.misses'

    def test_probe_and_inspections_allow_five_seconds(self):
        self.run_watchdog(lsof_sleep=2)
        self.assertIn(['--max-time', '5'], [call[i:i + 2] for call in self.calls('curl')
                                            for i in range(len(call) - 1)])
        self.assertTrue((self.root / 'Library/Caches/copilot-relay-healthcheck.ready').exists())

    def test_slow_relay_is_recovered_only_after_three_failed_runs(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        log = self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), [])
        self.assertIn('slow: local health 000 (1/3); waiting', log)
        self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), [])
        log = self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), ['-TERM'])
        self.assertIn('recovery requested', log)
        self.assertEqual(len(self.calls('osascript')), 1)
        self.assertFalse(self.misses_file().exists())

    def test_waiting_runs_do_not_notify(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.run_watchdog(health=['000'])
        self.run_watchdog(health=['000'])
        self.assertEqual(self.calls('osascript'), [])

    def test_healthy_run_resets_the_count(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.run_watchdog(health=['000'])
        self.run_watchdog(health=['000'])
        self.run_watchdog(health=['200'])
        self.assertFalse(self.misses_file().exists())
        log = self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), [])
        self.assertIn('(1/3)', log)

    def test_new_generation_resets_the_count(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.misses_file().write_text(f'2 {int(time.time())} 9912345 {lstart(time.time() - 86400)}\n')
        log = self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), [])
        self.assertIn('(1/3)', log)

    def test_stale_or_malformed_count_restarts(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        for content in (f'2 {int(time.time()) - 61} 9912345 {self.fresh}\n', 'garbage\n'):
            with self.subTest(content=content):
                self.misses_file().write_text(content)
                log = self.run_watchdog(health=['000'])
                self.assertEqual(self.kills(), [])
                self.assertIn('(1/3)', log.splitlines()[-1])

    def test_staleness_is_measured_from_the_run_start(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.misses_file().write_text(f'2 {int(time.time()) - 58} 9912345 {self.fresh}\n')
        self.run_watchdog(health=['000'], curl_sleep=3, timeout=30)
        self.assertEqual(self.kills(), ['-TERM'])

    def test_inconclusive_run_keeps_the_count(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.run_watchdog(health=['000'])
        self.run_watchdog(health=['000'])
        log = self.run_watchdog(health=['000'], owners=['9912345', '777'])
        self.assertEqual(self.kills(), [])
        self.assertNotIn('(3/3)', log)
        self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), ['-TERM'])

    def test_invalid_threshold_falls_back_to_three(self):
        for value in ('0', 'x'):
            with self.subTest(value=value):
                self.misses_file().unlink(missing_ok=True)
                self.env['COPILOT_RELAY_HEALTH_FAILURES'] = value
                self.mark_ready()
                log = self.run_watchdog(health=['000'])
                self.assertIn('(1/3)', log.splitlines()[-1])

    def test_failed_inspection_keeps_the_count_within_five_seconds(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.run_watchdog(health=['000'])
        self.run_watchdog(health=['000'])
        log = self.run_watchdog(health=['000'], lsof_sleep=6, timeout=40, expected_rc=1)
        self.assertIn('inspection failed (lsof timed out); local health 000; no recovery requested', log)
        self.assertEqual(self.misses_file().read_text().split()[0], '2')
        self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), ['-TERM'])

    def blind_file(self):
        return self.root / 'Library/Caches/copilot-relay-healthcheck.blind'

    def test_slow_inspection_of_a_healthy_relay_only_logs(self):
        for _ in range(2):
            log = self.run_watchdog(lsof_sleep=6, timeout=40, expected_rc=1)
            self.assertIn('inspection failed (lsof timed out); local health 200; no recovery requested',
                          log.splitlines()[-1])
        self.assertEqual(self.blind_file().read_text().split()[0], '2')
        self.assertEqual(self.calls('osascript'), [])
        self.assertEqual(self.recovery_calls(), [])
        self.assertEqual(self.kills(), [])
        self.run_watchdog()
        self.assertFalse(self.blind_file().exists())

    def test_failed_inspection_names_the_command(self):
        cases = ((dict(launchctl_sleep=6), 'launchctl timed out'), (dict(launchctl_rc=7), 'launchctl exit 7'),
                 (dict(pid='abc'), 'launchctl unexpected output'), (dict(lsof_sleep=6), 'lsof timed out'),
                 (dict(owners=['abc']), 'lsof unexpected output'), (dict(ps_sleep=6), 'ps timed out'),
                 (dict(ps_rc=7), 'ps exit 7'), (dict(generation=''), 'ps unexpected output'))
        for fixture, reason in cases:
            with self.subTest(reason=reason):
                log = self.run_watchdog(timeout=40, expected_rc=1, **fixture)
                self.assertIn(f'inspection failed ({reason}); local health 200;', log.splitlines()[-1])
        self.assertEqual(self.calls('osascript'), [])

    def test_failed_recovery_inspection_notifies_only_without_health(self):
        self.mark_ready()
        for code, banners in (('200', 0), ('000', 1)):
            with self.subTest(code=code):
                self.events.unlink(missing_ok=True)
                log = self.run_watchdog(health=['000', code], ps_rc_after_first=7, expected_rc=1)
                self.assertIn(f'recovery inspection failed (ps exit 7); local health {code};', log.splitlines()[-1])
                self.assertEqual(len(self.calls('osascript')), banners)
                self.assertEqual(self.kills(), [])

    def test_inspection_failing_for_twenty_healthy_runs_notifies_once(self):
        for count, banners in ((18, 0), (19, 1), (20, 1)):
            with self.subTest(count=count):
                self.blind_file().parent.mkdir(parents=True, exist_ok=True)
                self.blind_file().write_text(f'{count} {int(time.time())}\n')
                self.run_watchdog(lsof_sleep=6, timeout=40, expected_rc=1)
                self.assertEqual(len(self.calls('osascript')), banners)

    def test_stale_or_malformed_inspection_count_restarts(self):
        self.blind_file().parent.mkdir(parents=True, exist_ok=True)
        for content in (f'19 {int(time.time()) - 61}\n', 'garbage\n'):
            with self.subTest(content=content):
                self.blind_file().write_text(content)
                self.run_watchdog(lsof_sleep=6, timeout=40, expected_rc=1)
                self.assertEqual(self.calls('osascript'), [])
                self.assertEqual(self.blind_file().read_text().split()[0], '1')

    def test_failed_inspection_of_an_unresponsive_relay_notifies_at_once(self):
        log = self.run_watchdog(health=['000'], lsof_sleep=6, timeout=40, expected_rc=1)
        self.assertIn('inspection failed (lsof timed out); local health 000', log)
        self.assertEqual(len(self.calls('osascript')), 1)

    def test_uu_starting_mid_run_keeps_the_count(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.run_watchdog(health=['000'])
        self.run_watchdog(health=['000'], marker_at='lsof')
        self.assertEqual(self.misses_file().read_text().split()[0], '1')
        self.assertEqual(self.kills(), [])

    def test_bound_relay_that_never_became_healthy_waits_for_three_runs(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        for expected in ([], [], ['-TERM']):
            self.run_watchdog(health=['000'], owners=['9912345'])
            self.assertEqual(self.kills(), expected)

    def test_recheck_200_at_threshold_keeps_the_relay(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.misses_file().write_text(f'2 {int(time.time())} 9912345 {self.fresh}\n')
        log = self.run_watchdog(health=['000', '200'])
        self.assertEqual(self.kills(), [])
        self.assertNotIn('recovery requested', log)
        self.assertFalse(self.misses_file().exists())

    def test_out_of_range_values_never_shorten_the_wait(self):
        self.mark_ready()
        for threshold, misses in (('00', None), ('99999999999999999999', None),
                                  ('3', f'9223372036854775807 {int(time.time())} 9912345 {self.fresh}')):
            with self.subTest(threshold=threshold, misses=misses):
                self.env['COPILOT_RELAY_HEALTH_FAILURES'] = threshold
                self.misses_file().unlink(missing_ok=True)
                if misses:
                    self.misses_file().write_text(misses + '\n')
                log = self.run_watchdog(health=['000'])
                self.assertEqual(self.kills(), [])
                self.assertIn('(1/3)', log.splitlines()[-1])

    def test_padded_preflight_budget_is_decimal(self):
        config = self.root / '.copilot-relay/config.yaml'
        config.write_text('upstreamTimeoutSeconds: 090\n')
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 200))
        self.assertEqual(self.kills(), [])
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 220))
        self.assertEqual(self.kills(), ['-TERM'])

    def test_recheck_200_with_unverified_listener_sends_no_signal(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.misses_file().write_text(f'2 {int(time.time())} 9912345 {self.fresh}\n')
        log = self.run_watchdog(health=['000', '200'], owners_after_first=[], expected_rc=1)
        self.assertEqual(self.kills(), [])
        self.assertIn('ownership could not be verified', log)

    def test_inconclusive_recheck_at_threshold_keeps_the_count(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.misses_file().write_text(f'2 {int(time.time())} 9912345 {self.fresh}\n')
        log = self.run_watchdog(health=['000'], owners_after_first=['abc'], expected_rc=1)
        self.assertIn('recovery inspection failed', log)
        self.assertEqual(self.kills(), [])
        self.assertEqual(self.misses_file().read_text().split()[0], '2')

    def test_huge_preflight_budget_keeps_a_new_relay(self):
        config = self.root / '.copilot-relay/config.yaml'
        config.write_text('upstreamTimeoutSeconds: 9223372036854775807\n')
        self.run_watchdog(health=['000'], owners=[])
        self.assertEqual(self.kills(), [])

    def test_future_miss_time_starts_a_new_count(self):
        del self.env['COPILOT_RELAY_HEALTH_FAILURES']
        self.mark_ready()
        self.misses_file().write_text(f'2 {int(time.time()) + 3600} 9912345 {self.fresh}\n')
        log = self.run_watchdog(health=['000'])
        self.assertEqual(self.kills(), [])
        self.assertIn('(1/3)', log)

    def test_zero_padded_long_preflight_budget_is_not_capped(self):
        config = self.root / '.copilot-relay/config.yaml'
        config.write_text('upstreamTimeoutSeconds: 0000000090\n')
        self.run_watchdog(health=['000'], owners=[], generation=lstart(time.time() - 220))
        self.assertEqual(self.kills(), ['-TERM'])


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] == 'stub':
        stub(sys.argv[2])
    else:
        unittest.main()

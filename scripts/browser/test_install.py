#!/usr/bin/env python3
"""Offline installer checks; never download or change the real HOME."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).with_name('install.sh')

class InstallTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.home = self.root / 'home'
        self.bin = self.root / 'bin'
        self.bin.mkdir()
        self.home.mkdir()
        self.payload = self.root / 'payload'
        self.payload.write_text('#!/bin/sh\necho 1.0.8\n')
        self.digest = hashlib.sha256(self.payload.read_bytes()).hexdigest()
        self.pins = self.root / 'versions.tsv'
        self.pins.write_text(f'lightpanda\t1.0.8\tDarwin\tarm64\tlightpanda-aarch64-macos\t{self.digest}\n' + 'mcp\t0.0.87\t-\t-\t-\t-\n')
        self.executable('uname', '#!/bin/sh\ncase "$1" in -s) echo Darwin;; -m) echo arm64;; esac\n')
        self.executable('curl', '#!/bin/sh\nwhile [ "$#" -gt 0 ]; do if [ "$1" = "-o" ]; then shift; cp "$PAYLOAD" "$1"; exit; fi; shift; done\nexit 1\n')
        self.executable('npm', '''#!/bin/sh
printf 'npm\n' >> "$CALLS"
while [ "$#" -gt 0 ]; do if [ "$1" = "--prefix" ]; then shift; prefix="$1"; fi; shift; done
mkdir -p "$prefix/node_modules/@playwright/mcp"
printf '{"version":"0.0.87"}\n' > "$prefix/node_modules/@playwright/mcp/package.json"
printf '// test fixture\n' > "$prefix/node_modules/@playwright/mcp/cli.js"
''')
        self.env = {**os.environ, 'HOME': str(self.home), 'PATH': str(self.bin)+os.pathsep+os.environ['PATH'], 'PAYLOAD': str(self.payload), 'CALLS': str(self.root/'calls')}

    def tearDown(self):
        self.temp.cleanup()

    def executable(self, name, text):
        path = self.bin/name
        path.write_text(text)
        path.chmod(0o755)

    def run_install(self):
        return subprocess.run(['bash', str(SCRIPT), str(self.pins)], env=self.env, text=True, capture_output=True)

    def test_installs_verified_runtime_and_second_run_is_offline(self):
        first = self.run_install()
        self.assertEqual(first.returncode, 0, first.stderr)
        current = self.home/'.local/share/dot-configs/lightpanda/current'
        self.assertTrue(current.is_symlink())
        self.assertEqual((current/'lightpanda').read_bytes(), self.payload.read_bytes())
        self.executable('curl', '#!/bin/sh\nexit 99\n')
        second = self.run_install()
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertEqual((self.root/'calls').read_text(), 'npm\n')

    def test_damaged_runtime_is_preserved_and_refused(self):
        self.assertEqual(self.run_install().returncode, 0)
        current = self.home/'.local/share/dot-configs/lightpanda/current'
        (current/'lightpanda').write_text('damaged')
        result = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((current/'lightpanda').read_text(), 'damaged')
        self.assertIn('failed verification', result.stderr)

    def test_other_installer_lock_is_preserved(self):
        lock = self.home/'.local/share/dot-configs/lightpanda/.install-lock'
        lock.mkdir(parents=True)
        (lock/'owner').write_text('other')
        result = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('lock', result.stderr.lower())
        self.assertEqual((lock/'owner').read_text(), 'other')
        self.assertFalse((self.root/'calls').exists())

    def test_failed_package_install_cleans_stage_without_activation(self):
        self.executable('npm', '#!/bin/sh\nexit 42\n')
        result = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        base = self.home/'.local/share/dot-configs/lightpanda'
        self.assertFalse((base/'current').exists())
        self.assertEqual(list(base.glob('.stage.*')), [])

    def test_existing_current_directory_is_not_deleted(self):
        current = self.home/'.local/share/dot-configs/lightpanda/current'
        current.mkdir(parents=True)
        (current/'user-file').write_text('keep')
        self.assertNotEqual(self.run_install().returncode, 0)
        self.assertEqual((current/'user-file').read_text(), 'keep')

    def test_bad_digest_never_activates_or_runs_payload(self):
        self.pins.write_text(self.pins.read_text().replace(self.digest, '0'*64))
        result = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('checksum mismatch', result.stderr)
        self.assertFalse((self.home/'.local/share/dot-configs/lightpanda/current').exists())
        self.assertFalse((self.root/'calls').exists())
        base = self.home/'.local/share/dot-configs/lightpanda'
        self.assertEqual(list(base.glob('.stage.*')), [])

    def test_unsupported_platform_fails_without_fallback(self):
        self.executable('uname', '#!/bin/sh\necho unsupported\n')
        result = self.run_install()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('unsupported', result.stderr.lower())
        self.assertFalse((self.root/'calls').exists())

    def test_failed_upgrade_keeps_previous_runtime(self):
        self.assertEqual(self.run_install().returncode, 0)
        current = self.home/'.local/share/dot-configs/lightpanda/current'
        old = current.resolve()
        self.pins.write_text(self.pins.read_text().replace('1.0.8', '1.0.9').replace(self.digest, '0'*64))
        self.assertNotEqual(self.run_install().returncode, 0)
        self.assertEqual(current.resolve(), old)

if __name__ == '__main__':
    unittest.main()

#!/usr/bin/env python3
"""Opt-in real Lightpanda smoke; loopback only, isolated HOME, no model calls."""
import argparse
import json
import os
from pathlib import Path
import queue
import socket
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

class Page(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        body = b'''<!doctype html><title>Lightpanda test</title><h1>Local test</h1>
<label>Name <input id="name"></label><button id="greet">Greet</button><p id="result">Ready</p>
<script>document.getElementById('greet').onclick=()=>{
document.getElementById('result').textContent='Hello '+document.getElementById('name').value;};</script>'''
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.end_headers()
        self.wfile.write(body)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime', type=Path, default=Path.home()/'.local/share/dot-configs/lightpanda/current')
    args = parser.parse_args()
    runtime = args.runtime.resolve(strict=True)
    if not (runtime/'lightpanda').is_file():
        parser.error('install the pinned runtime first')
    # macOS Unix-domain socket paths are limited to 104 bytes.
    with tempfile.TemporaryDirectory(prefix='lp-', dir='/tmp') as name:
        root = Path(name)
        home = root/'home'
        base = home/'.local/share/dot-configs/lightpanda'
        base.mkdir(parents=True)
        (base/'current').symlink_to(runtime, target_is_directory=True)
        server = ThreadingHTTPServer(('127.0.0.1', 0), Page)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        env = {**os.environ, 'HOME': str(home), 'XDG_CACHE_HOME': str(home/'.cache')}
        process = subprocess.Popen([sys.executable, '-I', '-B', str(Path(__file__).with_name('lightpanda-mcp.py'))],
                                   cwd=root, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.PIPE, text=True, start_new_session=True)
        messages = queue.Queue()
        errors = []
        reader = threading.Thread(target=lambda: [messages.put(json.loads(line)) for line in process.stdout], daemon=True)
        err_reader = threading.Thread(target=lambda: errors.extend(process.stderr), daemon=True)
        reader.start(); err_reader.start()
        serial = 0

        def request(method, params):
            nonlocal serial
            serial += 1
            process.stdin.write(json.dumps({'jsonrpc':'2.0','id':serial,'method':method,'params':params})+'\n')
            process.stdin.flush()
            deadline = time.monotonic() + 100
            while True:
                if time.monotonic() >= deadline:
                    raise RuntimeError('Tool timed out: ' + method)
                try:
                    msg = messages.get(timeout=1)
                except queue.Empty:
                    if process.poll() is not None:
                        raise RuntimeError('Supervisor exited: ' + ''.join(errors))
                    continue
                if msg.get('id') == serial:
                    assert 'error' not in msg, msg
                    result = msg['result']
                    assert not result.get('isError'), result
                    return result
                # The fixture doesn't advertise roots, so no client requests are expected.
                assert 'method' not in msg or 'id' not in msg, msg

        def browser_children():
            rows = subprocess.check_output(['ps', '-ax', '-o', 'pid=,ppid=,comm='], text=True)
            return [int(parts[0]) for row in rows.splitlines()
                    if len(parts := row.strip().split(None, 2)) == 3
                    and parts[1] == str(process.pid) and Path(parts[2]).name == 'lightpanda']

        def tool(name, arguments=None):
            return request('tools/call', {'name': name, 'arguments': arguments or {}})

        def text(result):
            return '\n'.join(item.get('text','') for item in result.get('content', []))

        try:
            request('initialize', {'protocolVersion':'2024-11-05','capabilities':{},'clientInfo':{'name':'local-smoke','version':'1'}})
            process.stdin.write('{"jsonrpc":"2.0","method":"notifications/initialized"}\n');process.stdin.flush()
            assert any(t['name']=='browser_navigate' for t in request('tools/list', {})['tools'])
            assert not browser_children(), 'browser started before first tool'
            url = f'http://127.0.0.1:{server.server_port}/'
            tool('browser_navigate', {'url':url})
            snapshot = text(tool('browser_snapshot'))
            import re
            textbox = re.search(r'textbox "Name".*?\[ref=([^\]]+)\]', snapshot).group(1)
            button = re.search(r'button "Greet".*?\[ref=([^\]]+)\]', snapshot).group(1)
            tool('browser_fill_form', {'fields':[{'name':'Name','type':'textbox','target':textbox,'value':'Tester'}]})
            tool('browser_click', {'target':button})
            assert 'Hello Tester' in text(tool('browser_snapshot'))
            assert 'Lightpanda test' in text(tool('browser_evaluate', {'function':'() => document.title'}))
            tool('browser_take_screenshot', {'type':'png','filename':'keep.png'})
            assert (root/'keep.png').read_bytes().startswith(b'\x89PNG\r\n\x1a\n')
            tool('browser_close')
            assert not browser_children(), 'browser process survived browser_close'
            assert (root/'keep.png').is_file(), 'explicit output was removed'
            tool('browser_navigate', {'url':url})
            assert 'Ready' in text(tool('browser_snapshot')), 'old browser state survived close'
            tool('browser_evaluate', {'function':'() => localStorage.setItem("job", "old")'})
            # Native hooks send the same barrier; verify external cleanup reconnects too.
            controls = list((home/'.cache/lightpanda-mcp').glob('*/control.sock'))
            assert len(controls) == 1, controls
            with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as control:
                control.sendto(b'cleanup', str(controls[0]))
            until = time.monotonic() + 5
            while browser_children() and time.monotonic() < until:
                time.sleep(.02)
            assert not browser_children(), 'cleanup barrier left browser alive'
            tool('browser_navigate', {'url':url})
            assert 'Ready' in text(tool('browser_snapshot'))
            assert 'null' in text(tool('browser_evaluate', {'function':'() => localStorage.getItem("job")'}))
            serial += 1
            cancelled_id = serial
            process.stdin.write(json.dumps({'jsonrpc':'2.0','id':cancelled_id,'method':'tools/call',
                'params':{'name':'browser_evaluate','arguments':{'function':'() => new Promise(() => {})'}}})+'\n')
            process.stdin.flush()
            time.sleep(.2)
            process.stdin.write(json.dumps({'jsonrpc':'2.0','method':'notifications/cancelled',
                                           'params':{'requestId':cancelled_id}})+'\n')
            process.stdin.flush()
            tool('browser_navigate', {'url':url})
            assert 'Ready' in text(tool('browser_snapshot')), 'cancel prevented reconnection'
            tool('browser_close')
            assert not browser_children(), 'reopened browser survived close'
            process.stdin.close()
            assert process.wait(timeout=10) == 0, ''.join(errors)
            print('Lightpanda real smoke: navigate, snapshot, JS, fill/click, PNG, close/reopen, retained output, EOF PASS')
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, 9)
                    process.wait()
            server.shutdown(); server.server_close(); thread.join()
            reader.join(timeout=2); err_reader.join(timeout=2)
            for stream in (process.stdin, process.stdout, process.stderr):
                if stream and not stream.closed:
                    stream.close()

if __name__ == '__main__':
    main()

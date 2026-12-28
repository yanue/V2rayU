import contextlib
import http.server
import json
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time


HOST = '127.0.0.1'
PASSWORD = '12345678-1234-1234-1234-123456789abc'
PROTOCOLS = ['vless', 'vmess', 'trojan', 'shadowsocks', 'socks', 'http']


class Origin(http.server.BaseHTTPRequestHandler):
    requests = 0

    def do_GET(self):
        if self.path == '/probe':
            self.send_response(204)
            self.end_headers()
            return
        Origin.requests += 1
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'loopback-ok')

    def log_message(self, *args):
        pass


def ports(count):
    with contextlib.ExitStack() as stack:
        sockets = [stack.enter_context(socket.socket()) for _ in range(count)]
        for sock in sockets:
            sock.bind((HOST, 0))
        return [sock.getsockname()[1] for sock in sockets]


@contextlib.contextmanager
def running(binary, config, port, folder):
    path = folder / 'run.json'
    path.write_text(json.dumps(config))
    with (folder / 'run.log').open('w+') as log:
        process = subprocess.Popen([binary, 'run', '-c', path], cwd=folder, stdout=log, stderr=log)
        try:
            for _ in range(150):
                if process.poll() is not None:
                    raise RuntimeError('core exited')
                try:
                    with socket.create_connection((HOST, port), timeout=0.1):
                        break
                except OSError:
                    time.sleep(0.02)
            else:
                raise RuntimeError('listener timeout')
            yield
        except Exception:
            print((folder / 'run.log').read_text(errors='replace')[-1000:], flush=True)
            raise
        finally:
            process.terminate()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def upstream(listeners):
    login = {'username': 'alice', 'password': PASSWORD}
    settings = [{'users': [{'uuid': PASSWORD}]}, {'users': [{'uuid': PASSWORD}]},
                {'users': [{'password': PASSWORD}]}, {'method': 'aes-128-gcm', 'password': PASSWORD},
                {'users': [login]}, {'users': [login]}]
    return {'inbounds': [dict(options, type=proto, tag=proto, listen=HOST, listen_port=port)
                         for proto, port, options in zip(PROTOCOLS, listeners, settings)]}


def check(folder, upstream_ports, origin):
    binary = folder / 'core'
    xray = folder.name.startswith('xray-')
    version = folder.name.split('-v')[1]
    actual = subprocess.check_output([binary, 'version'], timeout=5).decode().splitlines()[0]
    if version not in actual.split():
        raise ValueError(actual)
    if not xray:
        subprocess.run([binary, 'check', '-c', folder / 'tun.json'], check=True, timeout=10)
    config = json.loads((folder / 'protocols.json').read_text())
    outbounds = config['outbounds']
    targets = [item['tag'] for item in outbounds]
    routes = []
    listeners = ports(len(targets) + 2)
    inbounds = []
    for port, tag in zip(listeners, targets):
        inbound = dict(tag='in-' + tag, listen=HOST)
        if xray:
            inbound.update(protocol='socks', port=port, settings={'auth': 'noauth'})
            routes.append(dict(type='field', inboundTag=[inbound['tag']], outboundTag=tag))
        else:
            inbound.update(type='socks', listen_port=port)
            routes.append(dict(inbound=[inbound['tag']], outbound=tag))
        inbounds.append(inbound)
    for mode, port in zip(['chain', 'balance'], listeners[-2:]):
        group = json.loads((folder / (mode + '.json')).read_text())
        inbound = group['inbounds'][0]
        inbound['listen'] = HOST
        inbound['port' if xray else 'listen_port'] = port
        inbound['tag'] = mode
        inbounds.append(inbound)
        outbounds.extend(item for item in group['outbounds'] if item['tag'].startswith('combo-'))
        rules = group['routing' if xray else 'route']['rules']
        key = 'inboundTag' if xray else 'inbound'
        rule = next(item for item in rules if any(tag.startswith('combo-in-') for tag in item.get(key, [])))
        rule[key] = [mode]
        routes.append(rule)
        if xray and mode == 'balance':
            balancers = group['routing']['balancers']
            observatory = group['observatory']
            observatory['probeUrl'] = f'http://{HOST}:{origin}/probe'
            observatory['probeInterval'] = '1h'
    for item in outbounds:
        settings = item.get('settings', item)
        server = (settings.get('vnext') or settings.get('servers') or [settings])[0]
        key = 'port' if xray else 'server_port'
        if key in server:
            server[key] = upstream_ports[server[key] - 20000]
    client = dict(inbounds=inbounds, outbounds=outbounds)
    if xray:
        client['routing'] = dict(rules=routes, balancers=balancers)
        client['observatory'] = observatory
    else:
        client['route'] = dict(rules=routes)
    with running(binary, client, listeners[0], folder):
        for tag, port in zip(targets + ['chain', 'balance'], listeners):
            before = Origin.requests
            log = folder.parent / 'run.log'
            offset = log.stat().st_size
            response = subprocess.run(['/usr/bin/curl', '-q', '-sS', '-w', '%{http_code}', '--max-time', '4', '--noproxy', '',
                                       '--socks5', f'{HOST}:{port}', f'http://{HOST}:{origin}/'], capture_output=True)
            if tag == 'block':
                if Origin.requests != before or response.stdout != b'403':
                    raise RuntimeError(f'block: {response.stdout!r} {response.stderr!r}')
            elif response.returncode or response.stdout != b'loopback-ok200' or Origin.requests != before + 1:
                raise RuntimeError(f'{tag}: {response.stderr!r}')
            with log.open('rb') as stream:
                stream.seek(offset)
                trace = stream.read().decode(errors='replace')
            expected = ['socks', 'trojan'] if tag == 'chain' else [tag]
            if tag == 'balance':
                if not any(f'[{proto}]' in trace for proto in ['vless', 'vmess']):
                    raise RuntimeError('balance bypassed both nodes')
            elif tag != 'block' and not all(f'[{proto}]' in trace for proto in expected):
                raise RuntimeError(f'{tag} missing upstream hop: {trace[-500:]}')


def main(root, server):
    folders = sorted(path for path in root.iterdir() if path.is_dir())
    failures = []
    listeners = ports(len(PROTOCOLS))
    with running(server, upstream(listeners), listeners[0], root), http.server.HTTPServer((HOST, 0), Origin) as origin:
        threading.Thread(target=origin.serve_forever, daemon=True).start()
        for folder in folders:
            try:
                check(folder, listeners, origin.server_port)
                print('PASS', folder.name, flush=True)
            except Exception as error:
                print('FAIL', folder.name, error, flush=True)
                failures.append(folder.name)
    print(f'{len(folders)} versions, {len(failures)} failures', flush=True)
    return int(bool(failures) or not folders)


if __name__ == '__main__':
    sys.exit(main(Path(sys.argv[1]), sys.argv[2]))

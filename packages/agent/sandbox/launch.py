import base64
import json
import os
import queue
import secrets
import selectors
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
from contextlib import contextmanager
from pathlib import Path


class LaunchError(Exception):
    pass


def snapshot(workspace, destination, launch_directory):
    files = subprocess.check_output(['git', 'ls-files', '--cached', '-z'], cwd=workspace)
    destination.mkdir()
    for filename in set(files.split(b'\0')) - {b''}:
        relative = Path(os.fsdecode(filename))
        if relative.is_absolute() or '..' in relative.parts or '.git' in relative.parts:
            continue
        if any(
            relative.parts[index:index + 2] == ('.agents', 'environment')
            for index in range(len(relative.parts) - 1)
        ):
            continue
        source = workspace / relative
        if source.parent.resolve() != source.parent:
            continue
        target = destination / relative
        if source.is_symlink():
            link = source.readlink()
            if link.is_absolute() or not source.resolve().is_relative_to(workspace):
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.symlink_to(link)
        elif source.is_file():
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(source, target)
            target.chmod(0o755 if source.stat().st_mode & 0o111 else 0o644)
    (destination / launch_directory).mkdir(parents=True, exist_ok=True)


def fill_proxy_template(template, private, proxy_port):
    policy = template['policy']
    policy['proxy']['tunnel_listen'] = f'127.0.0.1:{proxy_port}'
    policy['tls'].update(ca_cert=str(private / 'ca.crt'), ca_key=str(private / 'ca.key'))
    injections = next(transform['config']['secrets'] for transform in policy['transforms']
                      if transform['name'] == 'secrets')
    file_injections = (item for item in injections if item['source']['type'] == 'file')
    for index, (credential, injection) in enumerate(zip(template['keyring'], file_injections, strict=True)):
        attributes = sorted(credential['lookup'].items())
        arguments = [field for pair in attributes for field in pair]
        result = subprocess.run(['secret-tool', 'lookup', *arguments], capture_output=True)
        value = result.stdout.rstrip(b'\r\n')
        if result.returncode or not value or b'\n' in value or b'\r' in value:
            lookup = ', '.join(f'{name}={value}' for name, value in attributes)
            raise LaunchError(f"{credential['name']}: required keyring item unavailable ({lookup})")
        if credential['encoding'] == 'github-basic':
            value = base64.b64encode(b'x-access-token:' + value)
        filename = private / f'credential-{index}'
        filename.write_bytes(value)
        injection['source']['path'] = str(filename)
    return policy


def proxy_environment(environment, roots, private):
    # Host credential tools need the session bus and config paths, not tokens
    # or iron-proxy settings inherited from the shell.
    result = {name: environment[name] for name in (
        'HOME', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME', 'XDG_RUNTIME_DIR',
        'XDG_STATE_HOME', 'DBUS_SESSION_BUS_ADDRESS', 'GH_CONFIG_DIR', 'PUP_CONFIG_DIR',
    ) if name in environment}
    result.update(PATH=environment['AGENT_CREDENTIAL_COMMAND_PATH'],
                  SSL_CERT_FILE=str(roots), SSL_CERT_DIR=str(private))
    return result


@contextmanager
def running(command, **options):
    process = subprocess.Popen(command, **options)
    try:
        yield process
    finally:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def require_denied_connect(proxy, port):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline and proxy.poll() is None:
        try:
            with socket.create_connection(('127.0.0.1', port), timeout=1) as connection:
                connection.sendall(b'CONNECT readiness.invalid:443 HTTP/1.1\r\n'
                                   b'Host: readiness.invalid:443\r\n\r\n')
                if connection.recv(1024).split()[:2] == [b'HTTP/1.1', b'403']:
                    return
                raise LaunchError('proxy did not deny an unconfigured endpoint')
        except OSError:
            time.sleep(0.1)
    raise LaunchError('iron-proxy did not start or did not enforce its policy')


def forward(client, proxy_port):
    try:
        with client, socket.create_connection(('127.0.0.1', proxy_port)) as upstream:
            with selectors.DefaultSelector() as streams:
                streams.register(client, selectors.EVENT_READ, upstream)
                streams.register(upstream, selectors.EVENT_READ, client)
                while streams.get_map():
                    for ready, _ in streams.select():
                        data = ready.fileobj.recv(65536)
                        if data:
                            ready.data.sendall(data)
                        else:
                            streams.unregister(ready.fileobj)
                            ready.data.shutdown(socket.SHUT_WR)
    except OSError:
        pass


def relay(listener, guest_cid, proxy_port):
    capacity = threading.BoundedSemaphore(64)

    def serve(client):
        try:
            forward(client, proxy_port)
        finally:
            capacity.release()

    try:
        while True:
            client, peer = listener.accept()
            if peer[0] != guest_cid or not capacity.acquire(blocking=False):
                client.close()
                continue
            threading.Thread(target=serve, args=(client,), daemon=True).start()
    except OSError:
        pass


def collect_status(listener, guest_cid, result):
    try:
        while True:
            client, peer = listener.accept()
            with client:
                if peer[0] != guest_cid:
                    continue
                client.settimeout(1)
                status = int(client.makefile('rb').readline(5))
                if 0 <= status <= 255:
                    result.put(status)
                    return
    except (OSError, ValueError):
        pass


def vsock_listener():
    listener = socket.socket(socket.AF_VSOCK, socket.SOCK_STREAM)
    try:
        listener.bind((socket.VMADDR_CID_ANY, socket.VMADDR_PORT_ANY))
        listener.listen(32)
    except OSError:
        listener.close()
        raise
    return listener


def launch(policy_path, runner, iron_proxy, ca_bundle, upstream_ca, arguments):
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        raise LaunchError('microVM sessions require a terminal')
    directory = Path(os.environ['AGENT_LAUNCH_DIRECTORY']).resolve(strict=True)
    definition = Path(os.environ['AGENT_DEFINITION_DIRECTORY']).resolve(strict=True)
    repository = subprocess.run(['git', 'rev-parse', '--show-toplevel'], cwd=directory,
                                capture_output=True, text=True)
    workspace = (definition if repository.returncode
                 else Path(repository.stdout.rstrip('\n')).resolve(strict=True))
    if not workspace.is_relative_to(definition):
        workspace = definition
    relative_directory = directory.relative_to(workspace)
    for device in ('/dev/kvm', '/dev/vhost-vsock'):
        if not os.access(device, os.R_OK | os.W_OK):
            raise LaunchError(f'read/write access to {device} is required')
    template = json.loads(Path(policy_path).read_text())
    for endpoint in template['endpoints']:
        print(f"agent: {endpoint['name']}: {endpoint['host']}:{endpoint['port']}", file=sys.stderr)

    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix='agent-', dir=os.environ.get('XDG_RUNTIME_DIR')) as work:
        work = Path(work)
        private, public = work / 'private', work / 'public'
        private.mkdir()
        public.mkdir(mode=0o755)
        public.chmod(0o755)
        if repository.returncode:
            (public / 'project' / relative_directory).mkdir(parents=True)
        else:
            snapshot(workspace, public / 'project', relative_directory)
        terminal = os.get_terminal_size(0)
        (public / 'session.json').write_text(json.dumps({
            'directory': str(relative_directory), 'arguments': arguments,
            'terminalSize': [terminal.columns or 80, terminal.lines or 24],
        }))
        (public / 'session.json').chmod(0o644)
        with socket.socket() as reservation:
            reservation.bind(('127.0.0.1', 0))
            proxy_port = reservation.getsockname()[1]
        policy = fill_proxy_template(template, private, proxy_port)
        config = private / 'proxy.json'
        config.write_text(json.dumps(policy))
        subprocess.run([
            'openssl', 'req', '-new', '-x509', '-newkey', 'rsa:2048', '-noenc', '-days', '1',
            '-subj', '/CN=Pi microVM session CA', '-addext', 'basicConstraints=critical,CA:TRUE',
            '-addext', 'keyUsage=critical,keyCertSign,cRLSign', '-keyout', str(private / 'ca.key'),
            '-out', str(private / 'ca.crt'),
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        shutil.copyfile(private / 'ca.crt', public / 'ca.crt')
        roots = private / 'upstream.crt'
        roots.write_bytes(Path(ca_bundle).read_bytes() + (
            b'\n' + Path(upstream_ca).read_bytes() if upstream_ca else b''))

        guest_cid = 3 + secrets.randbelow(2**30)
        with vsock_listener() as listener, vsock_listener() as result_listener:
            (public / 'vsock-port').write_text(f'{listener.getsockname()[1]}\n')
            (public / 'vsock-result-port').write_text(f'{result_listener.getsockname()[1]}\n')
            result = queue.SimpleQueue()
            threading.Thread(target=collect_status, args=(result_listener, guest_cid, result),
                             daemon=True).start()
            with running([iron_proxy, '-config', str(config)],
                         env=proxy_environment(os.environ, roots, private),
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as proxy:
                require_denied_connect(proxy, proxy_port)
                threading.Thread(target=relay, args=(listener, guest_cid, proxy_port),
                                 daemon=True).start()
                with running([runner], cwd=work, env={**os.environ,
                             'AGENT_GUEST_CID': str(guest_cid)}) as vm:
                    while vm.poll() is None:
                        if proxy.poll() is not None:
                            raise LaunchError('iron-proxy exited; stopping the VM')
                        time.sleep(0.2)
                    if vm.returncode:
                        return vm.returncode if vm.returncode > 0 else 128 - vm.returncode
                    try:
                        return result.get(timeout=1)
                    except queue.Empty:
                        raise LaunchError('VM shut down without a Pi exit status') from None


def terminate(_signal, _frame):
    raise KeyboardInterrupt


if __name__ == '__main__':
    signal.signal(signal.SIGTERM, terminate)
    signal.signal(signal.SIGHUP, terminate)
    try:
        sys.exit(launch(*sys.argv[1:6], sys.argv[6:]))
    except KeyboardInterrupt:
        sys.exit(130)
    except LaunchError as error:
        print(f'agent: {error}', file=sys.stderr)
        sys.exit(1)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f'agent: sandbox setup failed ({type(error).__name__}): '
              f'{getattr(error, "strerror", None) or "check the workspace, KVM and vsock"}',
              file=sys.stderr)
        sys.exit(1)

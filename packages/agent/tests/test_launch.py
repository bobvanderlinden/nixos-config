import base64
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'sandbox'))
from launch import LaunchError, fill_proxy_template, proxy_environment, snapshot


def proxy_template(encoding=None):
    return {
        'keyring': [{'name': 'git', 'lookup': {'host': 'github.com', 'service': 'git'},
                     'encoding': encoding}],
        'policy': {
            'proxy': {}, 'tls': {},
            'transforms': [{'name': 'secrets', 'config': {'secrets': [{'source': {'type': 'file'}}]}}],
        },
    }


class LaunchTests(unittest.TestCase):
    def test_snapshot_uses_working_files_without_metadata_or_launcher(self):
        with tempfile.TemporaryDirectory() as work:
            workspace = Path(work) / 'source'
            workspace.mkdir()
            subprocess.run(['git', 'init', '--quiet'], cwd=workspace, check=True)
            definition = workspace / '.agents/environment'
            definition.mkdir(parents=True)
            (definition / 'default.nix').write_text('trusted host launcher')
            (workspace / 'source.txt').write_text('indexed')
            (workspace / 'outside').symlink_to('/etc/passwd')
            subprocess.run(['git', 'add', '--all'], cwd=workspace, check=True)
            (workspace / 'source.txt').write_text('local edit')
            (workspace / 'untracked').write_text('private')
            destination = Path(work) / 'guest'

            snapshot(workspace, destination, Path('empty/subdirectory'))

            self.assertEqual((destination / 'source.txt').read_text(), 'local edit')
            self.assertTrue((destination / 'empty/subdirectory').is_dir())
            for path in ('.git', '.agents/environment', 'untracked', 'outside'):
                self.assertFalse((destination / path).exists(), path)
                self.assertFalse((destination / path).is_symlink(), path)

    def test_credentials_are_files_not_config_values(self):
        with tempfile.TemporaryDirectory() as work:
            with patch('launch.subprocess.run') as lookup:
                lookup.return_value = subprocess.CompletedProcess([], 0, stdout=b'test-token\n')
                policy = fill_proxy_template(proxy_template('github-basic'), Path(work), 17123)
            lookup.assert_called_once_with(
                ['secret-tool', 'lookup', 'host', 'github.com', 'service', 'git'], capture_output=True)
            self.assertEqual(policy['proxy']['tunnel_listen'], '127.0.0.1:17123')
            credential = policy['transforms'][0]['config']['secrets'][0]
            self.assertEqual(Path(credential['source']['path']).read_bytes(),
                             base64.b64encode(b'x-access-token:test-token'))
            self.assertNotIn('test-token', repr(policy))

    def test_command_source_is_left_for_iron_proxy(self):
        template = proxy_template()
        entries = template['policy']['transforms'][0]['config']['secrets']
        command = {'type': 'exec', 'command': '/tools/token', 'args': ['show']}
        entries.insert(0, {'source': command})
        with tempfile.TemporaryDirectory() as work:
            with patch('launch.subprocess.run') as lookup:
                lookup.return_value = subprocess.CompletedProcess([], 0, stdout=b'test-token\n')
                fill_proxy_template(template, Path(work), 17123)
            lookup.assert_called_once()
            self.assertEqual(entries[0]['source'], command)
            self.assertEqual(Path(entries[1]['source']['path']).read_bytes(), b'test-token')

    def test_proxy_inherits_only_required_host_settings(self):
        environment = {
            'AGENT_CREDENTIAL_COMMAND_PATH': '/tools',
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/session/bus',
            'HOME': '/host/home',
            'PATH': '/untrusted/tools',
            'GH_TOKEN': 'not inherited',
            'DD_ACCESS_TOKEN': 'not inherited',
            'IRON_PROXY_TOKEN': 'not inherited',
        }
        self.assertEqual(proxy_environment(environment, Path('/private/roots.crt'), Path('/private')), {
            'HOME': '/host/home',
            'DBUS_SESSION_BUS_ADDRESS': 'unix:path=/session/bus',
            'PATH': '/tools',
            'SSL_CERT_FILE': '/private/roots.crt',
            'SSL_CERT_DIR': '/private',
        })

    def test_missing_credential_stops_setup(self):
        with tempfile.TemporaryDirectory() as work:
            with patch('launch.subprocess.run') as lookup:
                lookup.return_value = subprocess.CompletedProcess([], 1, stdout=b'')
                with self.assertRaisesRegex(LaunchError, r'required keyring item unavailable .*host=github\.com'):
                    fill_proxy_template(proxy_template(), Path(work), 17123)


if __name__ == '__main__':
    unittest.main()

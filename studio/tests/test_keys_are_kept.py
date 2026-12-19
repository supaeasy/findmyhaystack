"""Private keys exist only once. Nothing may overwrite them by accident."""
import base64
import builtins
import hashlib
import json
import os
import subprocess
import sys

import pytest
from cryptography.hazmat.primitives.asymmetric import ec

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
sys.path[:0] = [os.path.join(ROOT, 'studio'), ROOT]
import patch_firmware  # noqa: E402
from fmh_studio import flasher  # noqa: E402
from fmh_studio.api import Api  # noqa: E402
from fmh_studio.store import TagStore  # noqa: E402


def test_a_locked_file_does_not_cost_the_other_tags(tmp_path, monkeypatch):
    store = TagStore(str(tmp_path))
    store.save({'id': 'a', 'created': 1})
    original = builtins.open

    def locked(path, *args, **kwargs):
        if str(path) == store.path:
            raise PermissionError('used by another program')
        return original(path, *args, **kwargs)

    with monkeypatch.context() as m:
        m.setattr(builtins, 'open', locked)
        with pytest.raises(RuntimeError, match='used by another program'):
            store.save({'id': 'b', 'created': 2})
    assert [t['id'] for t in store.all()] == ['a']


def test_editing_while_flashing(tmp_path, monkeypatch):
    api = Api()
    api._store = TagStore(str(tmp_path))
    api._store.save({'id': 't', 'name': 'Old', 'hardware': 'nrf51', 'apple': {'keys': []}})
    monkeypatch.setattr(flasher, 'flash_nrf', lambda tag, log: api.edit_tag('t', {'name': 'New'}))
    monkeypatch.setattr(api, '_task', lambda kind, work: work(lambda line: None))
    api.flash_tag('t')
    tag = api._store.get('t')
    assert tag['name'] == 'New' and tag['flashed'] and tag['flashedPower']['appleInterval'] == 5000


def _generate(folder, *args):
    return subprocess.run([sys.executable, os.path.join(ROOT, 'generate_keys.py'), *args], cwd=folder,
                          capture_output=True, text=True)


def test_generate_keys_keeps_the_keys_of_the_tag_before(tmp_path):
    assert _generate(tmp_path, '-p', 'ONE').returncode == 0
    first = (tmp_path / 'output' / 'ONE.keys').read_text()
    assert _generate(tmp_path, '-p', 'TWO').returncode == 0
    assert _generate(tmp_path, '-p', 'ONE').returncode != 0  # the same name again
    assert (tmp_path / 'output' / 'ONE.keys').read_text() == first


def test_generated_files_belong_together(tmp_path):
    assert _generate(tmp_path, '-p', 'X', '-n', '3', '-tinfs', 'i_agree', '-y', 'list').returncode == 0
    out = tmp_path / 'output'
    tag, = json.loads((out / 'X_devices.json').read_text())
    public = patch_firmware.read_apple_keyfile(str(out / 'X_keyfile'))
    private = [*tag['additionalKeys'], tag['privateKey']]
    assert len(public) == 3
    for secret, expected in zip(private, public):
        number = int.from_bytes(base64.b64decode(secret), 'big')
        assert ec.derive_private_key(number, ec.SECP224R1()).public_key().public_numbers().x == int.from_bytes(expected, 'big')
    assert base64.b64encode(hashlib.sha256(public[0]).digest()).decode() in (out / 'X.keys').read_text()
    assert (out / 'X_list.yaml').read_text().count('- "') == 3

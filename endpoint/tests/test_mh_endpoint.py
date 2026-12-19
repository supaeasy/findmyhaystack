"""The HTTP side of the endpoint: password, CORS, sorting and HTTPS. No network access needed."""
import base64
import datetime
import json
import os
import socket
import ssl
import sys
import threading
import time
import types

import pytest
import requests

sys.path[:0] = [os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))),
                os.path.dirname(os.path.dirname(os.path.abspath(__file__)))]

import mh_endpoint  # noqa: E402

LOGIN = ('me', 'secret')


@pytest.fixture
def start(monkeypatch, tmp_path):
    """start(password=True, cert=None) returns the address of a running endpoint."""
    servers = []

    def run(password=True, cert=None):
        config = mh_endpoint.mh_config
        monkeypatch.setattr(config, 'getEndpointUser', lambda: LOGIN[0] if password else '')
        monkeypatch.setattr(config, 'getEndpointPass', lambda: LOGIN[1] if password else '')
        monkeypatch.setattr(config, 'getBindingAddress', lambda: '127.0.0.1')
        monkeypatch.setattr(config, 'getPort', lambda: 0)
        monkeypatch.setattr(config, 'getCertFile', lambda: cert or str(tmp_path / 'none.pem'))
        monkeypatch.setattr(config, 'getKeyFile', lambda: str(tmp_path / 'none.pem'))
        monkeypatch.setattr(config, 'isAppleEnabled', lambda: True)
        server = mh_endpoint.create_server()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        servers.append(server)
        return f"{'https' if cert else 'http'}://127.0.0.1:{server.server_address[1]}"

    yield run
    for server in servers:
        server.shutdown()
        server.server_close()


@pytest.fixture
def reports(monkeypatch):
    """Apple answers with one report for each (id, age in seconds)."""
    def answer(*entries):
        def payload(age):
            return base64.b64encode(int(time.time() - 978307200 - age).to_bytes(4, 'big') + bytes(84)).decode()
        content = json.dumps({'results': [{'id': i, 'payload': payload(age)} for i, age in entries]}).encode()
        monkeypatch.setattr(mh_endpoint.apple_auth, 'fetch_reports', lambda ids: types.SimpleNamespace(content=content))
    return answer


@pytest.mark.parametrize('method, path', [('GET', '/'), ('POST', '/'), ('GET', '/google/status'), ('POST', '/google/reports')])
@pytest.mark.parametrize('auth', [None, ('me', 'wrong'), ('', '')])
def test_nothing_without_the_password(start, reports, method, path, auth):
    reports(('a', 60))
    response = requests.request(method, start() + path, auth=auth, json={'ids': ['a']}, timeout=5)
    assert response.status_code == 401 and response.text == ''


def test_reports_newest_first_also_from_the_same_second(start, reports):
    reports(('old', 8 * 86400), ('a', 600), ('b', 60), ('c', 60))
    response = requests.post(start(), auth=LOGIN, json={'ids': ['a'], 'days': 7}, timeout=5)
    assert response.status_code == 200
    assert [r['id'] for r in response.json()['results']] == ['b', 'c', 'a']


@pytest.mark.parametrize('password, origin, allowed', [
    (False, 'https://evil.example', None),
    (False, 'https://supaeasy.github.io.evil.example', None),
    (False, 'https://supaeasy.github.io', 'https://supaeasy.github.io'),
    (False, 'http://localhost:8080', 'http://localhost:8080'),
    (True, 'https://my-own-web-app.example', '*'),
])
def test_other_websites_cannot_read_an_open_endpoint(start, password, origin, allowed):
    response = requests.get(start(password), auth=LOGIN, headers={'Origin': origin}, timeout=5)
    assert response.headers.get('Access-Control-Allow-Origin') == allowed


def _certificate(path):
    from cryptography import x509
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(x509.NameOID.COMMON_NAME, 'test')])
    now = datetime.datetime.now(datetime.timezone.utc)
    cert = x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key()) \
        .serial_number(1).not_valid_before(now - datetime.timedelta(1)).not_valid_after(now + datetime.timedelta(1)) \
        .sign(key, hashes.SHA256())
    path.write_bytes(cert.public_bytes(serialization.Encoding.PEM) + key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()))
    return str(path)


def test_a_silent_client_does_not_block_https(start, tmp_path):
    url = start(cert=_certificate(tmp_path / 'cert.pem'))
    port = int(url.rsplit(':', 1)[1])
    with socket.create_connection(('127.0.0.1', port)):
        time.sleep(0.2)
        context = ssl._create_unverified_context()
        with context.wrap_socket(socket.create_connection(('127.0.0.1', port), 5)) as client:
            client.sendall(b'GET / HTTP/1.0\r\n\r\n')
            assert client.recv(100).startswith(b'HTTP/1.0 401')

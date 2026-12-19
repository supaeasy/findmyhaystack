"""Round-trip tests for the Google Find Hub service (no network access needed).

Run from the repository root:  python -m pytest endpoint/tests
"""
import hashlib
import os
import sys
import time

import pytest

ENDPOINT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..')
sys.path.insert(0, ENDPOINT)

import google_service  # noqa: E402

google_service.prepare_environment(os.path.join(ENDPOINT, 'tests', 'unused_secrets.json'), headless=True)


def _location_bytes(lat, lon):
    from ProtoDecoders import DeviceUpdate_pb2
    loc = DeviceUpdate_pb2.Location()
    loc.latitude = int(lat * 1e7)
    loc.longitude = int(lon * 1e7)
    loc.altitude = 412
    return loc.SerializeToString()


@pytest.fixture
def service(tmp_path, monkeypatch):
    eik = os.urandom(32)
    import NovaApi.ExecuteAction.LocateTracker.decrypt_locations as dl
    monkeypatch.setattr(dl, 'retrieve_identity_key', lambda registration: eik)
    svc = google_service.GoogleFindMyService(str(tmp_path / 's.json'), str(tmp_path / 'h.json'))
    svc.test_eik = eik
    return svc


def _device_update(eik, foreign=True, mcu=True):
    from FMDNCrypto.eid_generator import generate_eid
    from FMDNCrypto.foreign_tracker_cryptor import encrypt
    from KeyBackup.cloud_key_decryptor import encrypt_aes_gcm
    from ProtoDecoders import DeviceUpdate_pb2
    from SpotApi.CreateBleDevice.config import mcu_fast_pair_model_id

    update = DeviceUpdate_pb2.DeviceUpdate()
    info = update.deviceMetadata.information
    if mcu:
        info.deviceRegistration.fastPairModelId = mcu_fast_pair_model_id
    rl = info.locationInformation.reports.recentLocationAndNetworkLocations

    # report of a foreign Android phone, encrypted with the static EID of the tag
    eid = generate_eid(eik, 0)
    encrypted, sx = encrypt(_location_bytes(47.3456, 8.7123), os.urandom(20), eid)
    report = rl.networkLocations.add()
    report.status = 2  # CROWDSOURCED
    report.geoLocation.encryptedReport.publicKeyRandom = sx
    report.geoLocation.encryptedReport.encryptedLocation = encrypted
    report.geoLocation.accuracy = 25
    rl.networkLocationTimestamps.add().seconds = int(time.time()) - 60

    # own report (AES-GCM with sha256(EIK))
    rl.recentLocation.geoLocation.encryptedReport.encryptedLocation = encrypt_aes_gcm(
        hashlib.sha256(eik).digest(), _location_bytes(47.5, 8.5))
    rl.recentLocation.geoLocation.encryptedReport.isOwnReport = True
    rl.recentLocation.status = 1  # LAST_KNOWN
    rl.recentLocationTimestamp.seconds = int(time.time())
    return update


def test_decrypts_foreign_and_own_reports(service):
    reports = service._decrypt('cid', _device_update(service.test_eik))
    assert len(reports) == 2
    foreign = [r for r in reports if not r['own']][0]
    own = [r for r in reports if r['own']][0]
    assert foreign['lat'] == pytest.approx(47.3456, abs=1e-6)
    assert foreign['lon'] == pytest.approx(8.7123, abs=1e-6)
    assert foreign['accuracy'] == 25
    assert own['lat'] == pytest.approx(47.5)
    assert all(r['network'] == 'google' for r in reports)


def test_history_deduplicates_and_filters(service):
    reports = service._decrypt('cid', _device_update(service.test_eik))
    assert service._store('cid', reports) == 2
    assert service._store('cid', reports) == 0
    old = dict(reports[0], timestamp=int(time.time()) - 3 * 86400)
    service._store('cid', [old])
    results, errors = service.get_reports(['cid'], days=1, refresh=False)
    assert len(results) == 2 and errors == {}
    results, _ = service.get_reports(['cid'], days=7, refresh=False)
    assert len(results) == 3
    assert results[0]['timestamp'] >= results[-1]['timestamp']


def test_fcm_answer_is_routed_to_waiting_request(service):
    import threading
    from ProtoDecoders import DeviceUpdate_pb2
    pending = {'event': threading.Event(), 'result': None}
    service._pending['uuid-1'] = pending
    update = DeviceUpdate_pb2.DeviceUpdate()
    update.fcmMetadata.requestUuid = 'uuid-1'
    service._on_fcm_message(update.SerializeToString().hex())
    assert pending['event'].is_set()
    assert pending['result'].fcmMetadata.requestUuid == 'uuid-1'


def test_semantic_reports_are_skipped(service):
    from ProtoDecoders import DeviceUpdate_pb2
    update = DeviceUpdate_pb2.DeviceUpdate()
    rl = update.deviceMetadata.information.locationInformation.reports.recentLocationAndNetworkLocations
    rl.recentLocation.semanticLocation.locationName = 'Home'
    rl.recentLocationTimestamp.seconds = 1
    assert service._decrypt('cid', update) == []


def test_not_configured(service):
    assert not service.is_configured()
    with pytest.raises(google_service.GoogleNotConfigured):
        service.list_devices()


# ---------------------------------------------------------------------- rolling EIDs

def test_precomputed_eids_static_and_rolling():
    from FMDNCrypto.eid_generator import generate_eid
    eik = os.urandom(32)
    pair = 1_700_000_000
    static = google_service.precomputed_eids(eik, pair, pair + 5000, 4 * 1024, rolling=False)
    assert len({t for t, _ in static}) == len(static)
    assert {e for _, e in static} == {generate_eid(eik, 0)[:10]}
    rolling = google_service.precomputed_eids(eik, pair, pair + 5000, 4 * 1024, rolling=True)
    assert [t for t, _ in rolling] == [t for t, _ in static]
    for timestamp, truncated in rolling:
        assert (timestamp - pair) % 1024 == 0
        assert truncated == generate_eid(eik, timestamp - pair)[:10]
    assert rolling[0][0] <= pair + 5000 < rolling[1][0]


def test_precomputed_eids_start_before_pairing():
    # look-back of a tag paired a minute ago: must not compute EIDs for negative tag times
    from FMDNCrypto.eid_generator import generate_eid
    eik = os.urandom(32)
    pair = 1_700_000_000
    for rolling in (False, True):
        eids = google_service.precomputed_eids(eik, pair, pair + 60 - 24 * 3600, 24 * 3600 + 4 * 1024, rolling)
        assert eids[0] == (pair, generate_eid(eik, 0)[:10])
        assert all(t >= pair for t, _ in eids)
        assert eids[-1][0] >= pair + 60 + 4 * 1024 - 1024


def test_advertised_eids_for_the_app(service, monkeypatch):
    from FMDNCrypto.eid_generator import generate_eid
    from ProtoDecoders import DeviceUpdate_pb2
    from SpotApi.CreateBleDevice.config import mcu_fast_pair_model_id
    import NovaApi.ListDevices.nbe_list_devices as nbe
    now = int(time.time())
    devices = DeviceUpdate_pb2.DevicesList()
    for canonic_id, model, fast_pair, pair_date in [
            ('static', 'DIY tag', mcu_fast_pair_model_id, now - 9_000_000),
            ('rolling', google_service.ROLLING_MODEL_NAME, mcu_fast_pair_model_id, now - 600_000),
            ('new', google_service.ROLLING_MODEL_NAME, mcu_fast_pair_model_id, now - 60),
            ('bought', 'Pebblebee', 'abcdef', now - 600_000),
            ('other', 'DIY tag', mcu_fast_pair_model_id, now - 600_000)]:
        device = devices.deviceMetadata.add()
        device.identifierInformation.canonicIds.canonicId.add().id = canonic_id
        registration = device.information.deviceRegistration
        registration.model, registration.fastPairModelId, registration.pairDate = model, fast_pair, pair_date
    monkeypatch.setattr(service, '_require_configured', lambda: None)
    monkeypatch.setattr(nbe, 'request_device_list', lambda: devices.SerializeToString().hex())

    tags = service.advertised_eids(['static', 'rolling', 'new', 'bought', 'unknown'], days=2)

    eik = service.test_eik
    assert set(tags) == {'static', 'rolling', 'new'}
    assert tags['static'] == {'rolling': False, 'validUntil': None, 'eids': [generate_eid(eik, 0).hex()]}
    rolling = tags['rolling']
    assert rolling['rolling'] and abs(rolling['validUntil'] - now - 2 * 86400) < 5
    for seconds in (-86400, 0, 2 * 86400 - 10):  # lagging clock, now, last moment
        assert generate_eid(eik, 600_000 + seconds).hex() in rolling['eids']
    assert len(rolling['eids']) == len(set(rolling['eids'])) and len(rolling['eids']) < 260
    assert tags['new']['eids'][0] == generate_eid(eik, 0).hex()


def _rolling_update(eik, pair_date, report_time, tag_offset):
    from FMDNCrypto.eid_generator import generate_eid
    from FMDNCrypto.foreign_tracker_cryptor import encrypt
    from ProtoDecoders import DeviceUpdate_pb2
    from SpotApi.CreateBleDevice.config import mcu_fast_pair_model_id

    update = DeviceUpdate_pb2.DeviceUpdate()
    registration = update.deviceMetadata.information.deviceRegistration
    registration.fastPairModelId = mcu_fast_pair_model_id
    registration.model = google_service.ROLLING_MODEL_NAME
    registration.pairDate = pair_date
    rl = update.deviceMetadata.information.locationInformation.reports.recentLocationAndNetworkLocations
    encrypted, sx = encrypt(_location_bytes(46.95, 7.44), os.urandom(20), generate_eid(eik, tag_offset))
    report = rl.networkLocations.add()
    report.status = 2
    report.geoLocation.encryptedReport.publicKeyRandom = sx
    report.geoLocation.encryptedReport.encryptedLocation = encrypted
    rl.networkLocationTimestamps.add().seconds = report_time
    return update


@pytest.mark.parametrize('lag_windows', [0, 1, 7, 60])
def test_rolling_report_is_decrypted_even_if_the_tag_clock_lags(service, lag_windows):
    pair = int(time.time()) - 10 * 86400
    now = int(time.time())
    tag_offset = now - pair - lag_windows * 1024 - 300
    reports = service._decrypt('rolling-cid', _rolling_update(service.test_eik, pair, now, tag_offset))
    assert len(reports) == 1
    assert reports[0]['lat'] == pytest.approx(46.95, abs=1e-6)


def test_rolling_report_from_unrelated_window_is_dropped(service):
    pair = int(time.time()) - 10 * 86400
    now = int(time.time())
    reports = service._decrypt('rolling-cid', _rolling_update(service.test_eik, pair, now, 5 * 1024))
    assert reports == []


def test_rolling_flag_from_local_registry(service):
    from ProtoDecoders import DeviceUpdate_pb2
    registration = DeviceUpdate_pb2.DeviceUpdate().deviceMetadata.information.deviceRegistration
    assert not service._is_rolling(registration, 'cid-1')
    service._remember_rolling('cid-1')
    assert service._is_rolling(registration, 'cid-1')
    registration.model = google_service.ROLLING_MODEL_NAME
    assert service._is_rolling(registration, 'other')


def test_login_starts_the_interactive_flow_without_existing_secrets(service, monkeypatch):
    """The first login must not require secrets (regression: it refused to open Chrome)."""
    import json
    import NovaApi.ListDevices.nbe_list_devices as nbe
    import SpotApi.GetEidInfoForE2eeDevices.get_owner_key as gok
    calls = []

    def fake_device_list():
        calls.append('device_list')
        with open(service.secrets_file, 'w') as f:  # what the Chrome login and FCM registration store
            json.dump({'aas_token': 'x', 'fcm_credentials': {'fcm': {}}, 'owner_key': '00', 'username': 'a@b.c'}, f)
        return ''

    monkeypatch.setattr(nbe, 'request_device_list', fake_device_list)
    monkeypatch.setattr(gok, 'get_owner_key', lambda: calls.append('owner_key'))
    monkeypatch.setattr(service, 'list_devices', lambda force=False: calls.append('list') or [])
    assert not service.is_configured()
    assert service.login() == []
    assert calls == ['device_list', 'owner_key', 'list']


def test_login_reports_an_incomplete_flow(service, monkeypatch):
    import NovaApi.ListDevices.nbe_list_devices as nbe
    import SpotApi.GetEidInfoForE2eeDevices.get_owner_key as gok
    monkeypatch.setattr(nbe, 'request_device_list', lambda: '')
    monkeypatch.setattr(gok, 'get_owner_key', lambda: None)
    with pytest.raises(google_service.GoogleNotConfigured):
        service.login()


def test_half_finished_login_is_not_configured(service):
    """Login without the PIN step (no owner key) must not count as signed in."""
    import json
    with open(service.secrets_file, 'w') as f:
        json.dump({'aas_token': 'x', 'fcm_credentials': {'fcm': {}}, 'username': 'a@b.c'}, f)
    assert not service.is_configured()


# ---------------------------------------------------------------------- one problem must not stop the rest

def test_an_unreadable_tracker_does_not_stop_the_others(service, monkeypatch):
    from ProtoDecoders import DeviceUpdate_pb2
    from SpotApi.CreateBleDevice.config import mcu_fast_pair_model_id
    import NovaApi.ExecuteAction.LocateTracker.decrypt_locations as dl
    import NovaApi.ListDevices.nbe_list_devices as nbe
    import SpotApi.spot_request as spot
    devices = DeviceUpdate_pb2.DevicesList()
    for canonic_id in ('old', 'good'):
        device = devices.deviceMetadata.add()
        device.identifierInformation.canonicIds.canonicId.add().id = canonic_id
        registration = device.information.deviceRegistration
        registration.model, registration.fastPairModelId = canonic_id, mcu_fast_pair_model_id
        registration.pairDate = int(time.time()) - 9000

    def identity_key(registration):
        if registration.model == 'old':
            raise RuntimeError('Tracker was encrypted with an outdated owner key')
        return service.test_eik

    uploads = []
    monkeypatch.setattr(dl, 'retrieve_identity_key', identity_key)
    monkeypatch.setattr(nbe, 'request_device_list', lambda: devices.SerializeToString().hex())
    monkeypatch.setattr(spot, 'spot_request', lambda scope, payload: uploads.append(payload))
    monkeypatch.setattr(service, '_require_configured', lambda: None)

    assert [d['id'] for d in service.list_devices()] == ['old', 'good']
    request = DeviceUpdate_pb2.UploadPrecomputedPublicKeyIdsRequest.FromString(uploads[0])
    assert [d.canonicId.id for d in request.deviceEids] == ['good']
    assert set(service.advertised_eids(['old', 'good'])) == {'good'}


def test_silent_trackers_are_asked_at_the_same_time(service, monkeypatch):
    import threading
    together = threading.Barrier(4, timeout=5)  # breaks if they come one after the other

    def locate(canonic_id):
        together.wait()
        raise TimeoutError('silent')

    monkeypatch.setattr(service, 'is_configured', lambda: True)
    monkeypatch.setattr(service, 'locate', locate)
    _, errors = service.get_reports(list('abcd'), days=7)
    assert errors == dict.fromkeys('abcd', 'silent')


@pytest.mark.parametrize('minutes, located, pause', [(0, [], 3600), (15, ['tag'], 900)])
def test_ids_are_announced_also_without_polling(service, monkeypatch, minutes, located, pause):
    calls, pauses = [], []

    def sleep(seconds):
        pauses.append(seconds)
        if len(pauses) == 2:
            raise SystemExit

    service.poll_minutes = minutes
    monkeypatch.setattr(google_service.time, 'sleep', sleep)
    monkeypatch.setattr(service, 'is_configured', lambda: True)
    monkeypatch.setattr(service, 'list_devices', lambda: calls.append('list') or [{'id': 'tag', 'kind': 'custom', 'name': 't'}])
    monkeypatch.setattr(service, 'locate', calls.append)
    with pytest.raises(SystemExit):
        service._poll_loop()
    assert calls == ['list', *located] and pauses[1] == pause


def test_an_unreadable_history_is_kept(service):
    with open(service.history_file, 'w') as f:
        f.write('{"cid": [')
    assert service._load_history() == {}
    assert os.path.exists(service.history_file + '.broken')


def test_requests_to_google_have_a_timeout(monkeypatch):
    import gpsoauth
    import requests
    import Auth.token_retrieval  # noqa: F401
    import NovaApi.nova_request as nova
    seen = []

    def send(self, request, **kwargs):
        seen.append(kwargs['timeout'])
        raise requests.ConnectionError

    monkeypatch.setattr(requests.adapters.HTTPAdapter, 'send', send)
    monkeypatch.setattr(nova, 'get_adm_token', lambda username: 'token')
    with pytest.raises(requests.ConnectionError):
        nova.nova_request('scope', '00')
    with pytest.raises(requests.ConnectionError):
        gpsoauth.perform_oauth('a@b.c', 'token', '0', 'service', 'app', 'sig')
    assert seen == [30, 30]


def test_the_push_client_can_start_again_after_a_failed_connection():
    import asyncio
    from Auth.firebase_messaging import FcmPushClient
    from Auth.firebase_messaging.fcmpushclient import FcmPushClientConfig, FcmPushClientRunState

    async def run():
        config = FcmPushClientConfig(start_seconds_before_retry_connect=0, monitor_interval=0.01)
        client = FcmPushClient(lambda *_: None, None, {}, config=config)

        async def no_connection():
            return False

        client._connect = no_connection
        await client.start()
        await asyncio.wait(client.tasks, timeout=5)
        return client.run_state

    assert asyncio.run(run()) == FcmPushClientRunState.STOPPING  # what ensure_listening() looks for


def test_the_listener_is_restarted_only_once():
    import asyncio
    import threading
    from Auth.fcm_receiver import FcmReceiver
    from Auth.firebase_messaging.fcmpushclient import FcmPushClientRunState
    starts = []

    class Client:
        run_state = FcmPushClientRunState.STOPPING

        async def start(self):
            await asyncio.sleep(0.1)
            starts.append(1)
            self.run_state = FcmPushClientRunState.STARTING_TASKS

    receiver = object.__new__(FcmReceiver)
    receiver._listening, receiver._loop, receiver.pc = True, asyncio.new_event_loop(), Client()
    threading.Thread(target=receiver._loop.run_forever, daemon=True).start()
    receiver.ensure_listening()
    receiver.ensure_listening()
    receiver._loop.call_soon_threadsafe(receiver._loop.stop)
    assert len(starts) == 1

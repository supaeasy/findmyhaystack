"""
Google Find Hub (formerly "Find My Device Network") support for findmyhaystack.

The heavy lifting (authentication, Nova/Spot API, FCM push channel, FMDN crypto) is
done by the vendored GoogleFindMyTools by Leon Böttger (GPLv3, see google_findmy/LICENSE).
This module turns it into a long running service:

* lists the trackers of the Google account,
* requests locations (the answer arrives asynchronously via Firebase Cloud Messaging),
* decrypts them and keeps a local history, because Google only returns the latest reports,
* polls all trackers periodically,
* registers new custom (microcontroller) trackers and keeps their EIDs announced.

Google only ever returns the most recent locations of a tracker, so the history the app
shows for Google is the history this service collected while it was running.
"""

import hashlib
import json
import logging
import os
import secrets
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor

logger = logging.getLogger(__name__)

_GOOGLE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'google_findmy')

# How often the EIDs of custom trackers are announced in advance (Google accepts 4 days)
_CUSTOM_TRACKER_REFRESH_SECONDS = 12 * 60 * 60
_DEVICE_LIST_CACHE_SECONDS = 5 * 60

# Custom trackers with rotating EIDs are registered with this model name. The tag computes its
# EIDs itself from the identity key and its own clock, so its EIDs must be announced per window.
ROLLING_MODEL_NAME = 'DIY tag (rolling EID)'
# Announced EIDs reach back this far, so a tag whose clock lags behind (e.g. after a battery
# change) is still recognized. Static tags use the 3 hours of GoogleFindMyTools.
_STATIC_LOOKBACK_SECONDS = 3 * 60 * 60
_ROLLING_LOOKBACK_SECONDS = 24 * 60 * 60
# The app recognizes rolling tags nearby by their upcoming EIDs; it gets them for this long
ADVERTISED_EIDS_MAX_DAYS = 30
# Report decryption of rolling tags tries the EID windows around the report time
_ROLLING_WINDOWS_BEHIND = 100  # ~28 hours of clock lag
_ROLLING_WINDOWS_AHEAD = 4


def is_rolling_registration(registration):
    """True if a custom tracker was registered with rotating EIDs (see ROLLING_MODEL_NAME)."""
    return 'rolling' in (getattr(registration, 'model', '') or '').lower()


def precomputed_eids(eik, pair_date, start, duration_seconds, rolling):
    """
    (timestamp, 10 byte truncated EID) for every rotation window from start to start + duration.
    Windows before the pairing date do not exist (the tag's clock starts there), so a start
    before it, e.g. the look-back for a tag paired minutes ago, begins at the pairing date.
    """
    from FMDNCrypto.eid_generator import ROTATION_PERIOD, generate_eid
    static_eid = None if rolling else generate_eid(eik, 0)
    offset = max(0, start - pair_date)
    offset -= offset % ROTATION_PERIOD
    end = start - pair_date + int(duration_seconds)
    result = []
    while offset <= end:
        eid = generate_eid(eik, offset) if rolling else static_eid
        result.append((pair_date + offset, eid[:10]))
        offset += ROTATION_PERIOD
    return result


def prepare_environment(secrets_file, headless):
    """Must be called before anything from google_findmy is imported."""
    os.environ['GOOGLE_FINDMY_SECRETS'] = secrets_file
    if headless:
        os.environ['GOOGLE_FINDMY_HEADLESS'] = '1'
    if _GOOGLE_DIR not in sys.path:
        sys.path.insert(0, _GOOGLE_DIR)


class GoogleNotConfigured(Exception):
    pass


class GoogleFindMyService:

    def __init__(self, secrets_file, history_file, poll_minutes=15, history_days=30,
                 refresh_age_seconds=300, locate_timeout=30):
        self.secrets_file = secrets_file
        self.history_file = history_file
        self.poll_minutes = poll_minutes
        self.history_days = history_days
        self.refresh_age_seconds = refresh_age_seconds
        self.locate_timeout = locate_timeout

        self._history_lock = threading.RLock()
        self._pending_lock = threading.Lock()
        self._fcm_lock = threading.Lock()
        self._pending = {}  # request uuid -> {'event': Event, 'result': DeviceUpdate}
        self._fcm_registered = False
        self._last_locate = {}  # canonic id -> unix time of last successful locate
        self._device_cache = (0, [])
        self._last_custom_refresh = 0
        self._last_error = None
        self._rolling_lag = {}  # canonic id -> last seen clock lag of a rolling tag (seconds)
        self._rolling_file = os.path.join(os.path.dirname(os.path.abspath(history_file)), 'google_rolling.json')
        self._history = self._load_history()

    # ------------------------------------------------------------------ status

    def is_configured(self):
        """Complete login: account token, push registration and the end-to-end owner key (PIN step)."""
        if not os.path.isfile(self.secrets_file):
            return False
        try:
            with open(self.secrets_file, 'r') as f:
                data = json.load(f)
            return all(data.get(key) for key in ('aas_token', 'fcm_credentials', 'owner_key'))
        except (OSError, ValueError):
            return False

    def status(self):
        account = None
        if self.is_configured():
            from Auth.token_cache import get_cached_value
            account = get_cached_value('username')
        return {
            'configured': self.is_configured(),
            'account': account,
            'pollMinutes': self.poll_minutes,
            'lastError': self._last_error,
        }

    def _require_configured(self):
        if not self.is_configured():
            raise GoogleNotConfigured(
                'Google Find Hub is not set up. Run endpoint/google_setup.py and copy '
                'google_secrets.json into the data folder of the endpoint.')

    def login(self):
        """
        First, interactive login on a desktop computer (google_setup.py, FindMyHaystack Studio):
        Chrome login, Firebase registration and the end-to-end keys (Android screen lock PIN).
        Only works with prepare_environment(..., headless=False).
        """
        from NovaApi.ListDevices.nbe_list_devices import request_device_list
        from SpotApi.GetEidInfoForE2eeDevices.get_owner_key import get_owner_key
        request_device_list()  # Chrome login; registers with Firebase on the way (fcm_credentials)
        get_owner_key()        # second Chrome window: screen lock PIN unlocks the end-to-end keys
        if not self.is_configured():
            raise GoogleNotConfigured('The Google login did not complete. Please try again.')
        self._last_error = None
        return self.list_devices(force=True)

    # ------------------------------------------------------------------ devices

    def list_devices(self, force=False):
        self._require_configured()
        cached_at, cached = self._device_cache
        if not force and time.time() - cached_at < _DEVICE_LIST_CACHE_SECONDS:
            return cached

        from NovaApi.ListDevices.nbe_list_devices import request_device_list
        from ProtoDecoders.decoder import parse_device_list_protobuf
        from ProtoDecoders import DeviceUpdate_pb2
        from NovaApi.ExecuteAction.LocateTracker.decrypt_locations import is_mcu_tracker

        device_list = parse_device_list_protobuf(request_device_list())
        devices = []
        for device in device_list.deviceMetadata:
            if device.identifierInformation.type == DeviceUpdate_pb2.IDENTIFIER_ANDROID:
                canonic_ids = device.identifierInformation.phoneInformation.canonicIds.canonicId
                kind = 'android'
            else:
                canonic_ids = device.identifierInformation.canonicIds.canonicId
                kind = 'custom' if is_mcu_tracker(device.information.deviceRegistration) else 'tracker'
            for canonic_id in canonic_ids:
                devices.append({'id': canonic_id.id, 'name': device.userDefinedDeviceName, 'kind': kind})

        self._device_cache = (time.time(), devices)
        self._refresh_custom_trackers(device_list, devices)
        return devices

    def advertised_eids(self, canonic_ids, days=ADVERTISED_EIDS_MAX_DAYS):
        """
        The full EIDs the given tags send by Bluetooth, so the app can tell whether a tag is near the
        phone. Only for custom trackers: commercial ones count from a clock that is not known here.

        Returns {canonic id: {'rolling', 'validUntil' (unix time, None if static), 'eids' (hex)}}.
        """
        self._require_configured()
        from FMDNCrypto.eid_generator import ROTATION_PERIOD, generate_eid
        from NovaApi.ExecuteAction.LocateTracker.decrypt_locations import is_mcu_tracker
        from NovaApi.ListDevices.nbe_list_devices import request_device_list
        from ProtoDecoders.decoder import parse_device_list_protobuf

        wanted = set(canonic_ids)
        now = int(time.time())
        end = now + max(1, min(ADVERTISED_EIDS_MAX_DAYS, int(days))) * 86400
        result = {}
        for device in parse_device_list_protobuf(request_device_list()).deviceMetadata:
            registration = device.information.deviceRegistration
            ids = {c.id for c in device.identifierInformation.canonicIds.canonicId} & wanted
            if not ids or not is_mcu_tracker(registration):
                continue
            canonic_id = ids.pop()
            eik = self._identity_key(registration, canonic_id)
            if eik is None:
                continue
            if not self._is_rolling(registration, canonic_id):
                result[canonic_id] = {'rolling': False, 'validUntil': None, 'eids': [generate_eid(eik, 0).hex()]}
                continue
            # The clock of the tag may lag behind after a battery change
            start = max(0, now - _ROLLING_LOOKBACK_SECONDS - registration.pairDate)
            start -= start % ROTATION_PERIOD
            eids = [generate_eid(eik, offset).hex()
                    for offset in range(start, end - registration.pairDate, ROTATION_PERIOD)]
            result[canonic_id] = {'rolling': True, 'validUntil': end, 'eids': eids}
        return result

    @staticmethod
    def _identity_key(registration, canonic_id):
        """None if it cannot be decrypted, e.g. after the end-to-end encrypted data was reset. The other tags go on."""
        from NovaApi.ExecuteAction.LocateTracker.decrypt_locations import retrieve_identity_key
        try:
            return retrieve_identity_key(registration)
        except Exception as e:
            logger.warning(f'Skipping the Google tracker {canonic_id}: {e}')
            return None

    def _refresh_custom_trackers(self, device_list, devices, force=False):
        """Google must know the EIDs of custom trackers in advance (max. 4 days)."""
        if not any(d['kind'] == 'custom' for d in devices):
            return
        if not force and time.time() - self._last_custom_refresh < _CUSTOM_TRACKER_REFRESH_SECONDS:
            return
        from NovaApi.ExecuteAction.LocateTracker.decrypt_locations import is_mcu_tracker
        from ProtoDecoders.DeviceUpdate_pb2 import UploadPrecomputedPublicKeyIdsRequest, PublicKeyIdList
        from SpotApi.CreateBleDevice.config import max_truncated_eid_seconds_server
        from SpotApi.spot_request import spot_request

        request = UploadPrecomputedPublicKeyIdsRequest()
        now = int(time.time())
        rolling_count = 0
        for device in device_list.deviceMetadata:
            registration = device.information.deviceRegistration
            if not is_mcu_tracker(registration):
                continue
            canonic_id = device.identifierInformation.canonicIds.canonicId[0].id
            eik = self._identity_key(registration, canonic_id)
            if eik is None:
                continue
            rolling = self._is_rolling(registration, canonic_id)
            rolling_count += rolling
            lookback = _ROLLING_LOOKBACK_SECONDS if rolling else _STATIC_LOOKBACK_SECONDS
            ids = UploadPrecomputedPublicKeyIdsRequest.DevicePublicKeyIds()
            ids.pairDate = registration.pairDate
            ids.canonicId.id = canonic_id
            for timestamp, truncated in precomputed_eids(eik, registration.pairDate, now - lookback,
                                                         max_truncated_eid_seconds_server, rolling):
                info = PublicKeyIdList.PublicKeyIdInfo()
                info.timestamp.seconds = timestamp
                info.publicKeyId.truncatedEid = truncated
                ids.clientList.publicKeyIdInfo.append(info)
            request.deviceEids.append(ids)

        if len(request.deviceEids):
            spot_request('UploadPrecomputedPublicKeyIds', request.SerializeToString())
        self._last_custom_refresh = time.time()
        logger.info(f'Announced upcoming EIDs of {len(request.deviceEids)} custom Google tracker(s) '
                    f'({rolling_count} with rolling EIDs)')

    # ------------------------------------------------------------------ rolling EIDs

    def _load_rolling_ids(self):
        try:
            with open(self._rolling_file, 'r') as f:
                return set(json.load(f))
        except (OSError, ValueError):
            return set()

    def _remember_rolling(self, canonic_id):
        ids = self._load_rolling_ids()
        ids.add(canonic_id)
        with open(self._rolling_file, 'w') as f:
            json.dump(sorted(ids), f)

    def _is_rolling(self, registration, canonic_id):
        return is_rolling_registration(registration) or canonic_id in self._load_rolling_ids()

    def register_custom_tracker(self, name, rolling=False):
        """
        Registers a new microcontroller tracker in the Google account.

        Static (default): returns its fixed advertisement key ('eid'), which is flashed onto the tag.
        Rolling: returns the identity key ('eik') and pairing date ('pairDate'); the tag computes
        a new EID every 1024 seconds from them (findmyhaystack nRF firmware).
        """
        self._require_configured()
        from FMDNCrypto.key_derivation import FMDNOwnerOperations
        from FMDNCrypto.eid_generator import ROTATION_PERIOD, generate_eid
        from KeyBackup.cloud_key_decryptor import encrypt_aes_gcm
        from ProtoDecoders.DeviceUpdate_pb2 import (DeviceComponentInformation, SpotDeviceType,
                                                     RegisterBleDeviceRequest, PublicKeyIdList)
        from SpotApi.CreateBleDevice.config import mcu_fast_pair_model_id, max_truncated_eid_seconds_server
        from SpotApi.CreateBleDevice.util import flip_bits
        from SpotApi.GetEidInfoForE2eeDevices.get_owner_key import get_owner_key
        from SpotApi.spot_request import spot_request

        name = (name or 'findmyhaystack tag').strip()[:60]
        owner_key = get_owner_key()
        eik = secrets.token_bytes(32)
        eid = generate_eid(eik, 0)
        pair_date = int(time.time())
        # the tag's clock counts from the pairing date, the first window starts there

        request = RegisterBleDeviceRequest()
        request.fastPairModelId = mcu_fast_pair_model_id
        request.description.userDefinedName = name
        request.description.deviceType = SpotDeviceType.DEVICE_TYPE_BEACON
        component = DeviceComponentInformation()
        component.imageUrl = 'https://raw.githubusercontent.com/supaeasy/findmyhaystack/main/images/tag.png'
        request.description.deviceComponentsInformation.append(component)
        request.capabilities.isAdvertising = True
        request.capabilities.trackableComponents = 1
        request.capabilities.capableComponents = 1
        request.e2eePublicKeyRegistration.rotationExponent = 10
        request.e2eePublicKeyRegistration.pairingDate = pair_date
        secrets_ = request.e2eePublicKeyRegistration.encryptedUserSecrets
        # Flipped bits: Android must not try to use this key for a Fast Pair device
        secrets_.encryptedIdentityKey = flip_bits(encrypt_aes_gcm(owner_key, eik), True)
        secrets_.encryptedAccountKey = secrets.token_bytes(44)
        secrets_.encryptedSha256AccountKeyPublicAddress = secrets.token_bytes(60)
        secrets_.ownerKeyVersion = 1
        secrets_.creationDate.seconds = pair_date

        for timestamp, truncated in precomputed_eids(eik, pair_date, pair_date,
                                                     max_truncated_eid_seconds_server - ROTATION_PERIOD, rolling):
            info = PublicKeyIdList.PublicKeyIdInfo()
            info.publicKeyId.truncatedEid = truncated
            info.timestamp.seconds = timestamp
            request.e2eePublicKeyRegistration.publicKeyIdList.publicKeyIdInfo.append(info)

        request.manufacturerName = 'findmyhaystack'
        request.modelName = ROLLING_MODEL_NAME if rolling else 'DIY tag'
        owner_ops = FMDNOwnerOperations()
        owner_ops.generate_keys(identity_key=eik)
        request.ringKey = owner_ops.ringing_key
        request.recoveryKey = owner_ops.recovery_key
        request.unwantedTrackingKey = owner_ops.tracking_key

        spot_request('CreateBleDevice', request.SerializeToString())
        logger.info(f'Registered custom Google tracker "{name}"')

        # Find the canonic id of the new tracker
        canonic_id = None
        for _ in range(5):
            devices = self.list_devices(force=True)
            matches = [d for d in devices if d['kind'] == 'custom' and d['name'] == name]
            if matches:
                canonic_id = matches[-1]['id']
                break
            time.sleep(2)

        if rolling:
            if canonic_id:
                self._remember_rolling(canonic_id)
            return {'id': canonic_id, 'name': name, 'rolling': True, 'eik': eik.hex(), 'pairDate': pair_date}
        return {'id': canonic_id, 'name': name, 'rolling': False, 'eid': eid.hex(), 'eidBase64': _b64(eid)}

    # ------------------------------------------------------------------ locating

    def _ensure_fcm(self):
        with self._fcm_lock:
            from Auth.fcm_receiver import FcmReceiver
            if self._fcm_registered:
                FcmReceiver().ensure_listening()
                return
            self._fcm_token = FcmReceiver().register_for_location_updates(self._on_fcm_message)
            self._fcm_registered = True

    def _on_fcm_message(self, hex_string):
        try:
            from ProtoDecoders.decoder import parse_device_update_protobuf
            update = parse_device_update_protobuf(hex_string)
            request_uuid = update.fcmMetadata.requestUuid
            with self._pending_lock:
                pending = self._pending.get(request_uuid)
            if pending is not None:
                pending['result'] = update
                pending['event'].set()
            else:
                logger.debug(f'Ignoring FCM message for unknown request {request_uuid}')
        except Exception as e:
            logger.error(f'Could not parse FCM message: {e}', exc_info=True)

    def locate(self, canonic_id):
        """Asks Google for the current locations of one tracker, stores and returns them."""
        self._require_configured()
        self._ensure_fcm()
        from Auth.fcm_receiver import FcmReceiver
        from NovaApi.ExecuteAction.LocateTracker.location_request import create_location_request
        from NovaApi.nova_request import nova_request
        from NovaApi.scopes import NOVA_ACTION_API_SCOPE
        from NovaApi.util import generate_random_uuid

        request_uuid = generate_random_uuid()
        pending = {'event': threading.Event(), 'result': None}
        with self._pending_lock:
            self._pending[request_uuid] = pending
        try:
            fcm_token = FcmReceiver().credentials['fcm']['registration']['token']
            nova_request(NOVA_ACTION_API_SCOPE, create_location_request(canonic_id, fcm_token, request_uuid))
            if not pending['event'].wait(self.locate_timeout):
                raise TimeoutError(f'No answer from Google for {canonic_id} within {self.locate_timeout}s')
            reports = self._decrypt(canonic_id, pending['result'])
        finally:
            with self._pending_lock:
                self._pending.pop(request_uuid, None)

        self._last_locate[canonic_id] = time.time()
        added = self._store(canonic_id, reports)
        logger.info(f'Google: {len(reports)} location(s) for {canonic_id}, {added} new')
        return reports

    def _decrypt(self, canonic_id, device_update):
        from FMDNCrypto.foreign_tracker_cryptor import decrypt
        from KeyBackup.cloud_key_decryptor import decrypt_aes_gcm
        from NovaApi.ExecuteAction.LocateTracker.decrypt_locations import retrieve_identity_key, is_mcu_tracker
        from ProtoDecoders import Common_pb2, DeviceUpdate_pb2

        registration = device_update.deviceMetadata.information.deviceRegistration
        identity_key = retrieve_identity_key(registration)
        is_mcu = is_mcu_tracker(registration)
        rolling = is_mcu and self._is_rolling(registration, canonic_id)
        locations = device_update.deviceMetadata.information.locationInformation.reports.recentLocationAndNetworkLocations

        entries = list(zip(locations.networkLocations, locations.networkLocationTimestamps))
        if locations.HasField('recentLocation'):
            entries.append((locations.recentLocation, locations.recentLocationTimestamp))

        reports = []
        for loc, timestamp in entries:
            if loc.status == Common_pb2.Status.SEMANTIC and not loc.HasField('geoLocation'):
                continue  # semantic locations ("Home") carry no coordinates
            encrypted = loc.geoLocation.encryptedReport
            try:
                if encrypted.publicKeyRandom == b'':  # own report
                    plain = decrypt_aes_gcm(hashlib.sha256(identity_key).digest(), encrypted.encryptedLocation)
                elif rolling:
                    plain = self._decrypt_rolling(canonic_id, identity_key, encrypted, registration.pairDate,
                                                  int(timestamp.seconds), loc.geoLocation.deviceTimeOffset)
                else:
                    offset = 0 if is_mcu else loc.geoLocation.deviceTimeOffset
                    plain = decrypt(identity_key, encrypted.encryptedLocation, encrypted.publicKeyRandom, offset)
                location = DeviceUpdate_pb2.Location()
                location.ParseFromString(plain)
            except Exception as e:
                logger.warning(f'Could not decrypt a Google report of {canonic_id}: {e}')
                continue
            reports.append({
                'id': canonic_id,
                'lat': location.latitude / 1e7,
                'lon': location.longitude / 1e7,
                'alt': location.altitude,
                'accuracy': loc.geoLocation.accuracy,
                'timestamp': int(timestamp.seconds),
                'own': bool(encrypted.isOwnReport),
                'network': 'google',
            })
        return reports

    def _decrypt_rolling(self, canonic_id, identity_key, encrypted, pair_date, report_time, device_time_offset):
        """
        A rolling tag encrypts with the EID of the window its own clock was in. That clock may lag
        behind (battery change), so the windows before the report time are tried as well; the
        AES-EAX tag tells which one is right.
        """
        from FMDNCrypto.eid_generator import ROTATION_PERIOD
        from FMDNCrypto.foreign_tracker_cryptor import decrypt

        base = report_time - pair_date
        base -= base % ROTATION_PERIOD
        lag = self._rolling_lag.get(canonic_id, 0)
        candidates = []
        for offset in ([device_time_offset] if device_time_offset else []) + [base - lag] + \
                [base - i * ROTATION_PERIOD for i in range(-_ROLLING_WINDOWS_AHEAD, _ROLLING_WINDOWS_BEHIND + 1)]:
            if offset >= 0 and offset not in candidates:
                candidates.append(offset)
        for offset in candidates:
            try:
                plain = decrypt(identity_key, encrypted.encryptedLocation, encrypted.publicKeyRandom, offset)
            except Exception:
                continue
            self._rolling_lag[canonic_id] = base - (offset - offset % ROTATION_PERIOD)
            return plain
        raise ValueError('no EID window matches this report')

    # ------------------------------------------------------------------ history

    def _load_history(self):
        try:
            with open(self.history_file, 'r') as f:
                return json.load(f)
        except FileNotFoundError:
            return {}
        except (OSError, ValueError) as e:
            # Kept aside, the next location would overwrite it
            logger.error(f'Cannot read the Google history, moved it to {self.history_file}.broken: {e}')
            os.replace(self.history_file, self.history_file + '.broken')
            return {}

    def _store(self, canonic_id, reports):
        with self._history_lock:
            entries = self._history.setdefault(canonic_id, [])
            known = {(e['timestamp'], round(e['lat'], 6), round(e['lon'], 6)) for e in entries}
            added = 0
            for r in reports:
                key = (r['timestamp'], round(r['lat'], 6), round(r['lon'], 6))
                if key not in known:
                    entries.append(r)
                    known.add(key)
                    added += 1
            limit = time.time() - self.history_days * 86400
            entries[:] = sorted((e for e in entries if e['timestamp'] >= limit),
                                key=lambda e: e['timestamp'], reverse=True)
            tmp = self.history_file + '.tmp'
            with open(tmp, 'w') as f:
                json.dump(self._history, f)
            os.replace(tmp, self.history_file)
            return added

    def get_reports(self, canonic_ids, days, refresh=True):
        """Returns the stored reports (newest first); refreshes trackers not located recently."""
        errors = {}

        def locate(canonic_id):
            try:
                self.locate(canonic_id)
            except Exception as e:
                logger.error(f'Google locate for {canonic_id} failed: {e}')
                errors[canonic_id] = str(e)

        if refresh and self.is_configured():
            outdated = [i for i in canonic_ids
                        if time.time() - self._last_locate.get(i, 0) >= self.refresh_age_seconds]
            # At the same time, the app does not wait long enough for several silent trackers in a row
            with ThreadPoolExecutor(max_workers=8) as pool:
                list(pool.map(locate, outdated))
        limit = time.time() - days * 86400
        with self._history_lock:
            results = [r for cid in canonic_ids for r in self._history.get(cid, []) if r['timestamp'] >= limit]
        results.sort(key=lambda r: r['timestamp'], reverse=True)
        return results, errors

    # ------------------------------------------------------------------ poller

    def start_poller(self):
        thread = threading.Thread(target=self._poll_loop, name='google-poller', daemon=True)
        thread.start()

    def _poll_loop(self):
        time.sleep(10)
        while True:
            if self.is_configured():
                try:
                    devices = self.list_devices()
                    for device in devices:
                        if device['kind'] == 'android' or self.poll_minutes <= 0:
                            continue
                        try:
                            self.locate(device['id'])
                        except Exception as e:
                            logger.warning(f'Polling {device["name"]} failed: {e}')
                    self._last_error = None
                except Exception as e:
                    self._last_error = str(e)
                    logger.error(f'Google polling failed: {e}')
            # Also without polling: list_devices() announces the IDs of the DIY tags, else Google forgets them
            time.sleep((self.poll_minutes if self.poll_minutes > 0 else 60) * 60)


def _b64(data):
    import base64
    return base64.b64encode(data).decode()

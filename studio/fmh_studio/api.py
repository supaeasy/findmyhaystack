"""
The bridge between the web UI (ui/app.js) and Python.

Every public method is callable from JavaScript as window.pywebview.api.<name>(...) and returns
JSON. Long running work (Google login, flashing) runs in a thread and reports through events:
window.fmhEvent({type, ...}).
"""
import json
import logging
import re
import sys
import threading
import time
import traceback
import uuid
import webbrowser

from . import flasher, google, keys, paths
from .store import TagStore

logger = logging.getLogger(__name__)



def _read_version():
    import os
    for folder in (paths.resource_dir(), paths.REPO_DIR):
        try:
            with open(os.path.join(folder, 'version'), encoding='utf-8') as f:
                return f.read().strip()
        except OSError:
            continue
    return 'dev'


VERSION = _read_version()
HARDWARE = {
    'nrf51': 'nRF51 (iBeacon)',
    'nrf52810': 'nRF52810',
    'nrf52': 'nRF52832',
    'esp32': 'ESP32',
}


class _PrintCapture:
    """Forwards print() output of the Google code into the UI log of the running task."""

    def __init__(self, original):
        self.original = original  # None in windowed builds
        self.local = threading.local()

    def write(self, text):
        if self.original is not None:
            self.original.write(text)
        sink = getattr(self.local, 'sink', None)
        for line in text.splitlines():
            if line.strip() and sink:
                sink(line.strip())

    def flush(self):
        if self.original is not None:
            self.original.flush()


class Api:

    def __init__(self):
        self._window = None
        self._store = TagStore(paths.data_dir())
        self._busy = threading.Lock()
        # the Google code reports its progress with print(); show it in the UI log as well
        if not isinstance(sys.stdout, _PrintCapture):
            sys.stdout = _PrintCapture(sys.stdout)
        self._capture = sys.stdout

    # ------------------------------------------------------------------ plumbing

    def _emit(self, event):
        if self._window is not None:
            self._window.evaluate_js(f'window.fmhEvent && window.fmhEvent({json.dumps(event)})')

    def _task(self, kind, work, *args):
        """Runs work(log, *args) in a thread; emits {type: kind, state: running|log|done|error}."""
        if not self._busy.acquire(blocking=False):
            return {'ok': False, 'error': 'Another task is still running.'}

        def log(line):
            self._emit({'type': kind, 'state': 'log', 'line': line})

        def run():
            self._capture.local.sink = log
            try:
                result = work(log, *args)
                self._emit({'type': kind, 'state': 'done', 'result': result})
            except Exception as e:  # reported to the UI, the app keeps running
                logger.debug(traceback.format_exc())
                self._emit({'type': kind, 'state': 'error', 'error': _message(e)})
            finally:
                self._capture.local.sink = None
                self._busy.release()

        self._emit({'type': kind, 'state': 'running'})
        threading.Thread(target=run, daemon=True).start()
        return {'ok': True}

    def _save_dialog(self, filename, file_types):
        import webview
        dialog = getattr(getattr(webview, 'FileDialog', None), 'SAVE', None) or webview.SAVE_DIALOG
        result = self._window.create_file_dialog(dialog, save_filename=filename, file_types=file_types)
        if not result:
            return None
        return result if isinstance(result, str) else result[0]

    # ------------------------------------------------------------------ state

    def get_state(self):
        try:
            google_status = google.status()
        except Exception as e:
            google_status = {'signedIn': False, 'account': None, 'error': _message(e)}
        return {
            'version': VERSION,
            'platform': sys.platform,
            'hardware': HARDWARE,
            'batteries': flasher.BATTERIES,
            'googleIntervals': flasher.GOOGLE_INTERVALS_MS,
            'appleIntervals': flasher.APPLE_INTERVALS_MS,
            'networkIntervals': flasher.NETWORK_INTERVALS_S,
            'firmware': flasher.firmware_status(),
            'google': google_status,
            'tags': [_public_tag(t) for t in self._store.all()],
            'dataDir': paths.data_dir(),
        }

    def open_url(self, url):
        if url.startswith('https://'):
            webbrowser.open(url)

    # ------------------------------------------------------------------ Google

    def google_login(self):
        def work(log):
            log('Opening Google Chrome – sign in with your Google account.')
            devices = google.login()
            log(f'Signed in. {len(devices)} device(s) in Find Hub.')
            return google.status()
        return self._task('google-login', work)

    def google_logout(self):
        google.logout()
        return google.status()

    def google_export_secrets(self):
        if not google.status()['signedIn']:
            return {'ok': False, 'error': 'Sign in to Google first.'}
        target = self._save_dialog('google_secrets.json', ('JSON (*.json)',))
        if not target:
            return {'ok': False}
        google.export_secrets(target)
        return {'ok': True, 'path': target}

    # ------------------------------------------------------------------ tags

    def create_tag(self, options):
        """
        options: {name, color, hardware, apple: {enabled, rolling, count, interval},
                  google: {enabled, rolling}}
        """
        def work(log):
            name = (options.get('name') or '').strip()[:40] or 'My tag'
            hardware = options.get('hardware', 'nrf51')
            if hardware not in HARDWARE:
                raise ValueError('Unknown hardware')
            apple_opts = options.get('apple') or {}
            google_opts = options.get('google') or {}
            if not apple_opts.get('enabled') and not google_opts.get('enabled'):
                raise ValueError('Choose at least one network.')

            tag = {
                'id': uuid.uuid4().hex,
                'appId': keys.new_app_id(),
                'name': name,
                'color': options.get('color') or '#0A84FF',
                'icon': _icon(options.get('icon')) or 'mappin',
                'hardware': hardware,
                'created': int(time.time()),
                'apple': None,
                'google': None,
            }
            if apple_opts.get('enabled'):
                rolling = bool(apple_opts.get('rolling'))
                count = max(2, min(50, int(apple_opts.get('count') or 12))) if rolling else 1
                log(f'Generating {count} Apple Find My key(s) …')
                tag['apple'] = {
                    'keys': keys.generate_apple_keys(count),
                    'rolling': rolling,
                    'interval': int(apple_opts.get('interval') or 30) if rolling else 0,
                }
            if google_opts.get('enabled'):
                rolling = bool(google_opts.get('rolling'))
                if rolling and hardware == 'esp32':
                    raise ValueError('Rolling Google keys are not supported on the ESP32 yet.')
                if not google.status()['signedIn']:
                    raise ValueError('Sign in to Google first (Google account in the sidebar).')
                log('Registering the tag in your Google account …')
                result = google.register(name, rolling)
                tag['google'] = {
                    'id': result.get('id'),
                    'name': result.get('name'),
                    'rolling': bool(result.get('rolling')),
                    'eid': result.get('eid'),
                    'eik': result.get('eik'),
                    'pairDate': result.get('pairDate'),
                }
                if not result.get('id'):
                    log('Google did not list the new tag yet – link it later in the app.')
            self._store.save(tag)
            log('Tag created.')
            return _public_tag(tag)
        return self._task('create-tag', work)

    def set_power(self, tag_id, options):
        """
        options: {googleInterval (ms), appleInterval (ms), networkInterval (s), battery}, any of them.
        Takes effect with the next flashing.
        """
        tag = self._store.get(tag_id)
        if not tag:
            return {'ok': False, 'error': 'Tag not found.'}
        power = flasher.power_settings(tag)
        for name, value in options.items():
            if value not in flasher.POWER_CHOICES.get(name, ()):
                return {'ok': False, 'error': 'Unsupported setting.'}
            power[name] = value
        tag['power'] = power
        self._store.save(tag)
        return {'ok': True, 'tag': _public_tag(tag)}

    def delete_tag(self, tag_id):
        self._store.delete(tag_id)
        return {'ok': True}

    def edit_tag(self, tag_id, options):
        """options: any of {name, color, icon}. Only the look; keys and firmware stay the same."""
        tag = self._store.get(tag_id)
        if not tag:
            return {'ok': False, 'error': 'Tag not found.'}
        if 'name' in options:
            name = str(options['name']).strip()[:40]
            if not name:
                return {'ok': False, 'error': 'Enter a name.'}
            tag['name'] = name
        if 'color' in options:
            if not re.fullmatch(r'#[0-9A-Fa-f]{6}', str(options['color'])):
                return {'ok': False, 'error': 'Unknown color.'}
            tag['color'] = options['color']
        if 'icon' in options:
            if not _icon(options['icon']):
                return {'ok': False, 'error': 'Unknown icon.'}
            tag['icon'] = options['icon']
        self._store.save(tag)
        return {'ok': True, 'tag': _public_tag(tag)}

    def export_app_file(self, tag_ids):
        tags = [t for t in self._store.all() if t['id'] in set(tag_ids)]
        if not tags:
            return {'ok': False, 'error': 'No tag selected.'}
        filename = 'findmyhaystack-tags.json' if len(tags) > 1 else f"{_slug(tags[0]['name'])}.json"
        target = self._save_dialog(filename, ('JSON (*.json)',))
        if not target:
            return {'ok': False}
        with open(target, 'w', encoding='utf-8') as f:
            json.dump([keys.app_import_entry(t) for t in tags], f, indent=2)
        return {'ok': True, 'path': target}

    def save_firmware(self, tag_id):
        tag = self._store.get(tag_id)
        if not tag:
            return {'ok': False, 'error': 'Tag not found.'}
        name = 'keys.bin' if tag['hardware'] == 'esp32' else f"{tag['hardware']}_{_slug(tag['name'])}.bin"
        target = self._save_dialog(name, ('Firmware (*.bin)',))
        if not target:
            return {'ok': False}
        try:
            image, lines = flasher.build_firmware(tag)
        except flasher.FlashError as e:
            return {'ok': False, 'error': str(e)}
        with open(target, 'wb') as f:
            f.write(image)
        return {'ok': True, 'path': target, 'log': lines}

    # ------------------------------------------------------------------ flashing

    def serial_ports(self):
        try:
            return flasher.serial_ports()
        except Exception as e:
            return {'error': _message(e)}

    def check_programmer(self, hardware):
        def work(log):
            if hardware == 'esp32':
                ports = flasher.serial_ports()
                for p in ports:
                    log(f"{p['device']}: {p['description']}")
                return {'ok': bool(ports)}
            ok = flasher.check_stlink(hardware, log)
            return {'ok': ok}
        return self._task('check', work)

    def flash_tag(self, tag_id, port=None):
        def work(log):
            tag = self._store.get(tag_id)
            if not tag:
                raise ValueError('Tag not found.')
            if tag['hardware'] == 'esp32':
                if not port:
                    raise ValueError('Choose the serial port of the ESP32.')
                flasher.flash_esp32(tag, port, log)
            else:
                flasher.flash_nrf(tag, log)
            sent = flasher.sent_settings(tag)
            tag = self._store.get(tag_id) or tag  # it may have been edited meanwhile
            tag['flashed'] = int(time.time())
            tag['flashedPower'] = sent
            self._store.save(tag)
            log('Done – the tag is advertising now.')
            return _public_tag(tag)
        return self._task('flash', work)


def _public_tag(tag):
    """The tag as the UI sees it: no private keys."""
    apple = tag.get('apple') or None
    google_ = tag.get('google') or None
    return {
        'id': tag['id'],
        'name': tag['name'],
        'color': tag.get('color'),
        'icon': tag.get('icon') or 'mappin',
        'hardware': tag['hardware'],
        'created': tag.get('created'),
        'flashed': tag.get('flashed'),
        'power': flasher.power_settings(tag),
        'defaultPower': flasher.default_power(tag),
        'flashedPower': flasher.flashed_settings(tag),
        'apple': apple and {
            'count': len(apple['keys']),
            'rolling': apple.get('rolling', False),
            'interval': apple.get('interval', 0),
            'keys': [{'public': k['public'], 'hashed': k['hashed']} for k in apple['keys']],
        },
        'google': google_ and {
            'id': google_.get('id'),
            'rolling': google_.get('rolling', False),
            'eid': google_.get('eid'),
            'pairDate': google_.get('pairDate'),
        },
    }


def _icon(name):
    """The icon name if it looks like one (the list itself lives in ui/icons.js), else None."""
    return name if isinstance(name, str) and re.fullmatch(r'[a-z0-9.]{1,40}', name) else None


def _slug(name):
    return ''.join(c if c.isalnum() else '-' for c in name).strip('-').lower() or 'tag'


def _message(e):
    text = str(e) or e.__class__.__name__
    return text if len(text) < 400 else text[:400] + ' …'

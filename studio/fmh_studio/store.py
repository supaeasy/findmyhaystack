"""Tags created with the Studio, kept in the user's data folder (tags.json)."""
import json
import os
import threading


class TagStore:

    def __init__(self, folder):
        self.path = os.path.join(folder, 'tags.json')
        self._lock = threading.Lock()

    def all(self):
        try:
            with open(self.path, 'r', encoding='utf-8') as f:
                return json.load(f)
        except FileNotFoundError:
            return []
        except (OSError, ValueError) as e:
            # Not an empty list: saving the next tag would overwrite the keys of all others
            raise RuntimeError(f'Cannot read your tags, nothing was changed. Close programs that use {self.path} and try '
                               f'again. ({e})') from e

    def get(self, tag_id):
        return next((t for t in self.all() if t['id'] == tag_id), None)

    def save(self, tag):
        with self._lock:
            tags = [t for t in self.all() if t['id'] != tag['id']]
            tags.append(tag)
            tags.sort(key=lambda t: t.get('created', 0))
            self._write(tags)
        return tag

    def delete(self, tag_id):
        with self._lock:
            self._write([t for t in self.all() if t['id'] != tag_id])

    def _write(self, tags):
        tmp = self.path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as f:
            json.dump(tags, f, indent=2)
        os.replace(tmp, self.path)

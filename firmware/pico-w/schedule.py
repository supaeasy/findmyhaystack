# Runs in the pinned endpoint image with networking disabled. The EIK arrives
# on stdin and never appears in command arguments or generated firmware.
import base64
import json
import sys

sys.path.insert(0, "/app/endpoint/google_findmy")
from FMDNCrypto.eid_generator import generate_eid

request = json.load(sys.stdin)
key = bytes.fromhex(request["key"])
first = int(request["counter"]) & ~1023
windows = int(request["windows"])
if len(key) != 32 or not 0 < windows <= 62000 or not 0 <= first <= 2**32 - windows * 1024:
    raise ValueError("Invalid schedule")
data = b"".join(generate_eid(key, first + i * 1024) for i in range(windows))
print(base64.b64encode(data).decode("ascii"))

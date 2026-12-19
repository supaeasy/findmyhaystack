#!/usr/bin/env python3
"""
Creates Apple Find My keys in the folder 'output':

    PREFIX_keyfile        for patch_firmware.py
    PREFIX_devices.json   for the import in the app
    PREFIX.keys           all keys as text
"""
import argparse
import base64
import hashlib
import json
import os
import secrets
import string

from cryptography.hazmat.primitives.asymmetric import ec

OUTPUT_FOLDER = 'output'


def b64(data):
    return base64.b64encode(data).decode('ascii')


def generate_key():
    """(private key, advertisement key, hashed advertisement key), all Base64."""
    while True:
        key = ec.generate_private_key(ec.SECP224R1())
        private = key.private_numbers().private_value.to_bytes(28, 'big')
        public = key.public_key().public_numbers().x.to_bytes(28, 'big')
        hashed = b64(hashlib.sha256(public).digest())
        if '/' not in hashed[:7]:  # used in file names by other tools
            return b64(private), b64(public), hashed


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('-n', '--nkeys', help='number of keys to generate', type=int, default=1)
    parser.add_argument('-p', '--prefix', help='prefix of the keyfiles')
    parser.add_argument('-y', '--yaml', help='yaml file where to write the list of generated keys')
    parser.add_argument('-v', '--verbose', help='print keys as they are generated', action='store_true')
    parser.add_argument('-tinfs', '--thisisnotforstalking', help=argparse.SUPPRESS)
    args = parser.parse_args()

    max_keys = 50 if args.thisisnotforstalking == 'i_agree' else 1
    if not 1 <= args.nkeys <= max_keys:
        parser.error(f'Number of keys out of range (between 1 and {max_keys})')
    prefix = args.prefix or ''.join(secrets.choice(string.ascii_uppercase + string.digits) for _ in range(6))

    os.makedirs(OUTPUT_FOLDER, exist_ok=True)
    base = os.path.join(OUTPUT_FOLDER, prefix)
    if os.path.exists(base + '_keyfile'):
        parser.error(f'{base}_keyfile exists already, choose another prefix')

    keys = [generate_key() for _ in range(args.nkeys)]
    text = ''.join(f'Private key: {private}\nAdvertisement key: {public}\nHashed adv key: {hashed}\n'
                   for private, public, hashed in keys)
    with open(base + '_keyfile', 'wb') as f:
        f.write(bytes([len(keys)]) + b''.join(base64.b64decode(public) for _, public, _ in keys))
    with open(base + '.keys', 'w') as f:
        f.write(text)
    with open(base + '_devices.json', 'w') as f:
        json.dump([{
            'id': secrets.randbelow(10_000_000),
            'colorComponents': [0, 1, 0, 1],
            'name': prefix,
            'privateKey': keys[-1][0],  # the last one is the leading one
            'icon': '',
            'isActive': True,
            'additionalKeys': [private for private, _, _ in keys[:-1]],
        }], f, indent=2)
    if args.yaml:
        with open(f'{base}_{args.yaml}.yaml', 'w') as f:
            f.write('  keys:\n' + ''.join(f'    - "{public}"\n' for _, public, _ in keys))

    if args.verbose:
        print(text, end='')
    print(f'Output: {base}_keyfile, {base}_devices.json, {base}.keys')


if __name__ == '__main__':
    main()

"""Provision the pinned Tiny smoke baseline; does not change AGP settings."""
import argparse
import json
from pathlib import Path
import re

from prepare_icsi_pilot import obtain


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', type=Path, required=True)
    parser.add_argument('--download', action='store_true')
    args = parser.parse_args()
    manifest = json.loads(Path(__file__).with_name('icsi_tiny_model.json').read_text(encoding='utf-8'))
    directory = args.directory.resolve()
    directory.mkdir(parents=True, exist_ok=True)
    prefix = f'https://huggingface.co/{manifest["repository"]}/resolve/{manifest["revision"]}/'
    for asset in manifest['files']:
        name = asset['file']
        if not re.fullmatch(r'[A-Za-z0-9_.-]+', name) or name in ('.', '..'):
            raise ValueError('Invalid model artifact name')
        destination = directory/name
        obtain(prefix+name, destination, asset['sha256'], args.download, allowed_prefix=prefix)
        if destination.stat().st_size != asset['size']:
            raise ValueError('Model artifact size mismatch')
    (directory/'provision.json').write_text(json.dumps(manifest, indent=2)+'\n', encoding='utf-8')
    print('Verified pinned multilingual Tiny baseline. No application settings changed.')


if __name__ == '__main__':
    main()

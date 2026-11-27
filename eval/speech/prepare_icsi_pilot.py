"""Verify/download three complete public ICSI recordings and build reference files."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import urllib.request
import wave
import zipfile

from icsi_reference import prepare_reference


def sha256(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        while block := stream.read(1024*1024):
            digest.update(block)
    return digest.hexdigest()


def obtain(url, destination, expected, download,
           allowed_prefix='https://groups.inf.ed.ac.uk/ami/'):
    if not destination.exists():
        if not download:
            raise FileNotFoundError(f'{destination.name}: supply source files or use --download')
        if not url.startswith(allowed_prefix):
            raise ValueError('Unrecognized artifact distributor URL')
        partial = destination.with_suffix(destination.suffix + '.partial')
        try:
            with urllib.request.urlopen(url, timeout=120) as source, partial.open('wb') as output:
                while block := source.read(1024*1024):
                    output.write(block)
            if sha256(partial) != expected:
                raise ValueError('Downloaded corpus hash mismatch')
            partial.replace(destination)
        finally:
            partial.unlink(missing_ok=True)
    if sha256(destination) != expected:
        raise ValueError(f'Corpus hash mismatch: {destination.name}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data-dir', type=Path, required=True)
    parser.add_argument('--download', action='store_true')
    args = parser.parse_args()
    manifest_path = Path(__file__).with_name('icsi_pilot.json')
    manifest = json.loads(manifest_path.read_text(encoding='utf-8'))
    data = args.data_dir.resolve()
    data.mkdir(parents=True, exist_ok=True)
    references = data / 'references'
    references.mkdir(exist_ok=True)
    archive = data / 'ICSI_original_transcripts.zip'
    obtain(manifest['annotations']['url'], archive, manifest['annotations']['sha256'], args.download)
    prepared = []
    with zipfile.ZipFile(archive) as source:
        for meeting in manifest['meetings']:
            identity = meeting['id']
            if not re.fullmatch(r'[A-Za-z][A-Za-z0-9_-]+', identity):
                raise ValueError('Invalid meeting identity')
            wav = data / f'{identity}.interaction.wav'
            obtain(meeting['url'], wav, meeting['sha256'], args.download)
            with wave.open(str(wav), 'rb') as stream:
                if (stream.getnchannels(), stream.getsampwidth(), stream.getframerate(), stream.getnframes()) != (1, 2, meeting['sample_rate'], meeting['frames']):
                    raise ValueError('Corpus WAV format mismatch')
                duration = stream.getnframes()/stream.getframerate()
            entry = source.getinfo(f'transcripts/{identity}.mrt')
            if entry.file_size > 2*1024*1024:
                raise ValueError('Unexpected MRT size')
            xml = source.read(entry)
            reference = prepare_reference(xml, identity, duration, meeting['extra_exclusions'])
            reference['source_mrt_sha256'] = hashlib.sha256(xml).hexdigest()
            (references/f'{identity}.json').write_text(json.dumps(reference, ensure_ascii=False, indent=2)+'\n', encoding='utf-8')
            prepared.append(dict(id=identity, duration_seconds=duration,
                                 **reference['statistics']))
    (data/'preparation.json').write_text(json.dumps(dict(manifest_sha256=sha256(manifest_path),
                                                      meetings=prepared), indent=2)+'\n', encoding='utf-8')
    print(json.dumps(prepared, indent=2))


if __name__ == '__main__':
    main()

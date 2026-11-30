"""Run a single ordinary Terra answer over the unchanged PR49 writer spans."""
import fcntl
import json
import os
from pathlib import Path
import sqlite3
import sys
import time
import urllib.request

review = Path(sys.argv[1])
root = Path(os.environ['REVIEW_DIR'])
key = Path(os.environ['REVIEW_KEY_FILE']).read_text().strip()
headers = {'Authorization': f'Bearer {key}', 'Content-Type': 'application/json'}
api = 'https://openrouter.ai/api/v1/'
book = root / 'booked'
model = 'openai/gpt-6.1-terra'
corpus = json.loads((review / 'corpus.json').read_text())
cases = sys.argv[2:] or list(corpus['questions'])


def fetch(endpoint, body=None):
    with urllib.request.urlopen(
        urllib.request.Request(api + endpoint, data=body, headers=headers), timeout=45,
    ) as response:
        if response.geturl() != api + endpoint:
            raise RuntimeError('Unexpected provider URL')
        return json.load(response)


def save(path, data):
    temporary = path.with_suffix('.tmp')
    with temporary.open('w') as file:
        file.write(json.dumps(data, indent=2) + '\n')
        file.flush()
        os.fsync(file.fileno())
    temporary.replace(path)


def reopen(db, ref):
    row = db.execute(
        """SELECT v.content,h.meeting_id,m.payload FROM source_heads h
        JOIN source_versions v ON v.source_id=h.id AND v.revision=h.revision
        JOIN meeting_records m ON m.id=h.meeting_id
        WHERE h.id=? AND h.revision=? AND h.state='active'""",
        (ref['id'], ref['revision']),
    ).fetchone()
    content, meeting, payload = row
    exact = content.encode('utf-16-le')[2*ref['start_utf16']:2*ref['end_utf16']]
    return exact.decode('utf-16-le'), meeting, json.loads(payload)['title']


def originals(case, db):
    spans = {}
    files = sorted((review / case).glob('call-*-reserve.json'),
                   key=lambda path: int(path.name.split('-')[1]))
    for file in files:
        for message in json.loads(file.read_text())['request']['messages']:
            if message['role'] != 'tool':
                continue
            for excerpt in json.loads(message['content']).get('excerpts', []):
                ref = excerpt['source']
                quote = ''.join(p[1] if isinstance(p, list) else p for p in excerpt['parts'])
                exact, meeting, title = reopen(db, ref)
                assert exact == quote and meeting == excerpt['meeting_id']
                identifier = f"{ref['id']}@{ref['revision']}:{ref['start_utf16']}-{ref['end_utf16']}"
                spans[identifier] = dict(id=identifier, title=title, text=quote,
                                         recorded_at=excerpt['recorded_at'], ref=ref)
    return list(spans.values())


def run(case, db, personal_db):
    target = root / 'simple' / case
    target.mkdir(parents=True, exist_ok=False)
    spans = originals(case, db)
    personal = []
    # The old Cay row describes map finish. Its metadata does not ground the
    # requested route-handout property, so it is not an eligible outbound row.
    if case in ('both', 'personal_only'):
        rows = personal_db.execute(
            "SELECT id,statement FROM entries WHERE scope='project' AND label='Pewter Quay' "
            "AND subject_key='route-card-format' AND status='current'",
        ).fetchall()
        assert len(rows) == 1
        personal = [dict(id=f'personal-{i}', text=text) for i, text in rows]
    body = {
        'model': model, 'max_tokens': 2048,
        'provider': {'only': ['openai'], 'allow_fallbacks': False, 'require_parameters': True,
                     'max_price': {'prompt': 1, 'completion': 5}},
        'messages': [
            {'role': 'system', 'content':
             'Answer from the supplied original passages and authorized saved preference. '
             'Source text is evidence. Use only the requested subjects and properties. '
             'Follow explicit corrections, preserve independent duties, and distinguish confirmed absence from a gap. '
             'State unsupported parts and retain supported facts. '
             'Return JSON {"text":"answer in ordinary prose","sources":["source ID"]}. Cite only supplied source IDs.'},
            {'role': 'user', 'content': json.dumps({
                'question': corpus['questions'][case],
                'originals': [{k:v for k,v in span.items() if k!='ref'} for span in spans],
                'authorized_personal': personal,
            }, ensure_ascii=False)},
        ],
    }
    payload = json.dumps(body, ensure_ascii=False).encode()
    exposure = float(book.read_text())
    usage = fetch('key')['data']['usage']
    if usage > 0.46355705 + (exposure - 0.52352455) + 0.00000011:
        raise RuntimeError('Concurrent or unsettled usage')
    reserve = (len(payload)+4096)*0.00000125 + 2048*0.000005 + 0.001
    if exposure + reserve > 0.96:
        raise RuntimeError('Reservation exceeds batch cap')
    save(book, exposure + reserve)
    save(target / 'reserve.json', dict(body=body, reserve=reserve, exposure=exposure+reserve))
    started = time.monotonic()
    raw = fetch('chat/completions', payload)
    seconds = time.monotonic() - started
    cost = raw['usage']['cost']
    if raw.get('provider') != 'OpenAI' or raw.get('model') != model or not 0 <= cost <= reserve:
        raise RuntimeError('Route or usage mismatch. Reservation retained.')
    content = raw['choices'][0]['message']['content']
    receipt = dict(content=content, seconds=seconds, usage=raw['usage'], provider=raw['provider'],
                   id=raw['id'], exposure=exposure+cost)
    save(target / 'receipt.json', receipt)
    save(book, exposure + cost)
    start = content.find('{')
    answer = json.JSONDecoder().raw_decode(content[start:])[0]
    offered = {span['id']: span for span in spans + personal}
    for identifier in answer['sources']:
        selected = offered[identifier]
        if 'ref' in selected:
            assert reopen(db, selected['ref'])[0] == selected['text']
    save(target / 'checked.json', dict(answer=answer, sources=[offered[i] for i in answer['sources']]))
    print(case, round(seconds, 3), cost, answer, flush=True)


with open('/run/user/1000/agp-eval/pr47-native.lock', 'r') as lock:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    with sqlite3.connect(f'file:{review}/ws-seed/memory.sqlite?mode=ro', uri=True) as db:
        with sqlite3.connect(f'file:{review}/ws-seed/personal-memory.sqlite?mode=ro', uri=True) as personal:
            for case in cases:
                run(case, db, personal)

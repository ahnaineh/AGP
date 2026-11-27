"""Drive the extracted Linux package in X11 with a seeded synthetic workspace."""

import ctypes as c
import json
import sqlite3
import sys
import time
from pathlib import Path

from PIL import ImageChops, ImageGrab

from verify_desktop_capture import Fixture, NOTEBOOK, OVERLAY, Screen, assert_clean_exit, wait
from verify_desktop_notes import Keyboard, seed_routes


binary, output, runtime = map(Path, sys.argv[1:4])
baseline = '--baseline' in sys.argv[4:]
after_transcript = '--after-transcript' in sys.argv[4:]
after_meeting = '--after-meeting' in sys.argv[4:]
fixture = Fixture(runtime, output)
for name in ('data', 'config', 'cache', 'state'):
    folder = output / name
    folder.mkdir(exist_ok=True)
    fixture.env[f'XDG_{name.upper()}_HOME'] = str(folder)
fixture.media = output / 'data/org.agp.notebook/workspace-v1/media'
workspace = fixture.media.parent
fixture.selection = workspace / 'capture-routes-v1.json'
screen = Screen(output)
keys = Keyboard(screen)
screen.x11.XMoveResizeWindow.argtypes = [
    c.c_void_p, c.c_ulong, c.c_int, c.c_int, c.c_uint, c.c_uint,
]
screen.x11.XMoveWindow.argtypes = [c.c_void_p, c.c_ulong, c.c_int, c.c_int]
source = 'asr/pilot-kickoff/microphone/initial/live/mono/2'


def rows(filename, statement, bindings=()):
    database = workspace / filename
    if not database.exists():
        return []
    with sqlite3.connect(f'file:{database}?mode=ro', uri=True) as db:
        return db.execute(statement, bindings).fetchall()


def launch(label):
    app = fixture.spawn([str(binary)], label)
    window = wait(lambda: screen.window(NOTEBOOK), NOTEBOOK, 45)
    screen.x11.XMoveResizeWindow(screen.display, window, 0, 0, 1440, 900)
    screen.x11.XFlush(screen.display)
    keys.focus(window)
    screen.see('Conversation')
    screen.see('What did we agree on for the first review')
    return app


def close(app):
    screen.close_notebook()
    assert_clean_exit(app)


def open_meetings():
    screen.click_in('Meetings', (70, 0, 550, 95))
    screen.see('Meetings library')


def select_kickoff():
    screen.click_in('Design pilot kickoff', (0, 90, 285, 885))
    screen.see_in('Edit text', (290, 215, 1390, 885))


def primary_button(bounds):
    def locate():
        channels = ImageGrab.grab(bbox=bounds).convert('RGB').split()
        masks = [
            channel.point(lambda value: 255 if abs(value - expected) <= 3 else 0)
            for channel, expected in zip(channels, (0, 104, 91))
        ]
        box = ImageChops.multiply(ImageChops.multiply(*masks[:2]), masks[2]).getbbox()
        if box and box[2] - box[0] > 60 and box[3] - box[1] > 22:
            return bounds[0] + (box[0] + box[2]) // 2, bounds[1] + (box[1] + box[3]) // 2
        return None

    return wait(locate, 'primary action button')


def click_primary(bounds):
    screen.click_at(*primary_button(bounds))


def open_latest_citation():
    screen.click_in('Sources (2)', (330, 450, 1100, 805))
    screen.click_in('Excerpt 1', (440, 640, 1000, 890))


def verify_restart():
    assert rows('memory.sqlite', "SELECT count(*) FROM meeting_records WHERE payload='null'") == [(2,)]
    assert rows('memory.sqlite', "SELECT count(*) FROM meeting_records WHERE payload<>'null'") == [(7,)]
    assert rows('chat.sqlite', 'SELECT count(*) FROM runs WHERE deleted=0') == [(3,)]
    assert rows('meeting-notes.sqlite', 'SELECT count(*) FROM notes') == [(0,)]
    assert rows('meeting-notes.sqlite', 'SELECT count(*) FROM captures') == [(0,)]
    assert not list(fixture.media.rglob('*.wav'))
    wait(lambda: rows('memory.sqlite', 'SELECT count(*) FROM embedding_active') == [(1,)],
         'bundled embedding index after restart')
    assert rows('memory.sqlite', '''
        SELECT count(*) FROM embedding_manifests m
        JOIN source_heads h ON h.id=m.source_id WHERE h.state='deleted'
    ''') == [(0,)]
    screen.screenshot('08-after-restart')
    print('Verified meeting and WAV removal, three preserved chat turns, and the bundled index after restart.')


try:
    fixture.start_graph()
    seed_routes(fixture)
    app = launch('first-launch')
    if not after_transcript and not after_meeting:
        screen.screenshot('01-conversation')
    if after_meeting:
        verify_restart()
    elif not baseline:
        wait(lambda: rows('memory.sqlite', 'SELECT count(*) FROM embedding_active') == [(1,)],
             'bundled E5 activation', 45)
        if not after_transcript:
            open_latest_citation()
            screen.see_in('Transcript evidence', (1129, 53, 1438, 98))
            screen.see_in('Save as assistant note', (1131, 278, 1438, 345))
            screen.screenshot('02-anchored-note')
            screen.click_at(1290, 313)
            if not rows('meeting-notes.sqlite', 'SELECT id FROM notes WHERE meeting_id=?',
                        ('pilot-kickoff',)):
                screen.click_at(1290, 313)  # The anchored write is idempotent.
            screen.screenshot('after-save-note')
            note = wait(
                lambda: rows('meeting-notes.sqlite',
                             'SELECT author, offset_ms, citation FROM notes WHERE meeting_id=?',
                             ('pilot-kickoff',)),
                'anchored assistant note',
            )
            assert len(note) == 1 and note[0][:2] == ('assistant', 43000), note
            assert source in note[0][2], note

            open_meetings()
            select_kickoff()
            screen.see_in('Microphone', (290, 215, 1390, 885))
            screen.screenshot('03-segment-structure')
            bounds = (290, 215, 1390, 885)
            location = wait(lambda: screen.locate('Edit text', 2, bounds=bounds, scale=2),
                            'third transcript segment edit')
            screen.click_at(*location)
            screen.see('Edit transcript text')
            screen.click_at(480, 367)
            keys.type('the review will take forty minutes', replace=True)
            screen.see_in('the review will take forty minutes', (401, 340, 1040, 470))
            x, y = screen.see_in('Correction reason', (400, 480, 1040, 534))
            screen.click_at(x + 35, y)
            keys.type('Correct the duration')
            screen.screenshot('edit-before-commit')
            click_primary((920, 559, 1049, 616))
            wait(lambda: rows('memory.sqlite', 'SELECT revision FROM source_heads WHERE id=?', (source,)) == [(2,)],
                 'revision two written by UI')
            current = rows('memory.sqlite',
                           'SELECT content, payload FROM source_versions WHERE source_id=? AND revision=2',
                           (source,))
            assert current[0][0] == 'the review will take forty minutes', current
            metadata = json.loads(current[0][1])
            assert metadata['speaker_label'] == 'Nora' and metadata['start_ms'] == 43000, metadata
            screen.screenshot('04-transcript-revised')

            # The edited row is selected. Delete the same segment via its visible control.
            delete = wait(lambda: screen.locate('Delete text', 2, bounds=bounds, scale=2),
                          'third transcript segment delete')
            screen.click_at(*delete)
            screen.see('Delete transcript text')
            click_primary((710, 455, 1390, 635))
            wait(lambda: rows('memory.sqlite', 'SELECT state FROM source_heads WHERE id=?', (source,)) == [('deleted',)],
                 'segment tombstone')
            assert rows('memory.sqlite', 'SELECT revision FROM source_versions WHERE source_id=?', (source,)) == []
            assert len(rows('meeting-notes.sqlite', 'SELECT id FROM notes WHERE meeting_id=?', ('pilot-kickoff',))) == 1
        else:
            assert rows('memory.sqlite', 'SELECT state FROM source_heads WHERE id=?', (source,)) == [('deleted',)]
        time.sleep(0.6)
        screen.click_at(158, 24)
        if not screen.locate('Conversation'):
            screen.click_at(158, 24)
        screen.see('Conversation')

        open_latest_citation()
        time.sleep(0.6)
        screen.screenshot('05-citation-unavailable')
        assert screen.locate('Transcript evidence', bounds=(1129, 53, 1438, 98), scale=3) is None

        open_meetings()
        if rows('memory.sqlite', 'SELECT payload FROM meeting_records WHERE id=?',
                ('pilot-kickoff',)) != [('null',)]:
            select_kickoff()
            screen.click('Delete meeting')
            screen.see('Permanently delete meeting')
            screen.screenshot('06-delete-meeting-scope')
            click_primary((710, 455, 1390, 635))
            wait(lambda: rows('memory.sqlite', 'SELECT payload FROM meeting_records WHERE id=?', ('pilot-kickoff',)) == [('null',)],
                 'meeting tombstone')
            wait(lambda: rows('meeting-notes.sqlite', 'SELECT id FROM notes WHERE meeting_id=?', ('pilot-kickoff',)) == [],
                 'meeting note removal')

        # Capture real WAV frames from the private synthetic microphone.
        capture_ids = rows('meeting-notes.sqlite', 'SELECT id FROM captures')
        if not capture_ids:
            time.sleep(0.7)  # Let the delete dialog finish dismissing.
            screen.click_in('Record', (1260, 0, 1438, 50))
            if screen.window(OVERLAY) is None:
                time.sleep(0.8)
                if screen.window(OVERLAY) is None:
                    screen.click_at(1340, 24)
            overlay = wait(lambda: screen.window(OVERLAY), 'recording overlay', 20)
            screen.x11.XMoveWindow(screen.display, overlay, 1050, 465)
            screen.x11.XFlush(screen.display)
            wait(lambda: fixture.nodes('agp-capture-'), 'synthetic microphone capture')
            capture_ids = wait(
                lambda: rows('meeting-notes.sqlite', 'SELECT id FROM captures WHERE ended_at IS NULL'),
                'capture saved in Meetings',
            )
            screen.click_at(1340, 24)
        capture_id = capture_ids[0][0]
        wavs = wait(lambda: list(fixture.media.rglob('*.wav')), 'finalized WAV', 30)
        wait(lambda: rows('meeting-notes.sqlite', 'SELECT id FROM captures WHERE ended_at IS NOT NULL'),
             'recording stopped')
        screen.click_in('Recording saved', (0, 555, 260, 895))
        screen.see('Open audio')
        screen.click('Delete meeting')
        screen.see('Permanently delete meeting')
        click_primary((710, 455, 1390, 635))
        wait(lambda: all(not wav.exists() for wav in wavs), 'recorded WAV deleted')
        assert rows('memory.sqlite', 'SELECT payload FROM meeting_records WHERE id=?', (capture_id,)) == [('null',)]

        time.sleep(0.6)
        close(app)
        app = launch('after-restart')
        verify_restart()
    close(app)
finally:
    fixture.close()

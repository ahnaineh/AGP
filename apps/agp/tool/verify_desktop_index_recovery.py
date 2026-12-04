"""Verify same-process E5 recovery in an isolated copy of a Linux bundle.

Arguments: binary output-dir private-runtime-dir original-onnx held-onnx.
Seed output-dir/data/org.agp.notebook/workspace-v1 before launching this under
private X11/D-Bus. Rename an ONNX artifact only in the disposable bundle copy;
the fixture restores that path before retry and again during cleanup.
"""
import ctypes as c
import json
import sqlite3
import sys
from pathlib import Path
from verify_desktop_capture import Fixture, Screen, NOTEBOOK, assert_clean_exit, wait
from verify_desktop_notes import Keyboard

binary, output, runtime, missing, held = map(Path, sys.argv[1:6])
fixture = Fixture(runtime, output)
for name in ('data', 'config', 'cache', 'state'):
    folder = output / name
    folder.mkdir(exist_ok=True)
    fixture.env[f'XDG_{name.upper()}_HOME'] = str(folder)
screen = Screen(output)
keys = Keyboard(screen)
screen.x11.XMoveResizeWindow.argtypes = [c.c_void_p, c.c_ulong, c.c_int, c.c_int, c.c_uint, c.c_uint]
workspace = output / 'data/org.agp.notebook/workspace-v1'
fixture.start_graph()
try:
    app = fixture.spawn([str(binary)], 'index-recovery-launch')
    window = wait(lambda: screen.window(NOTEBOOK), NOTEBOOK, 45)
    screen.x11.XMoveResizeWindow(screen.display, window, 0, 0, 1440, 900)
    screen.x11.XFlush(screen.display)
    keys.focus(window)
    screen.click_in('Settings', (0, 0, 700, 95))
    screen.click_in('Advanced', (0, 95, 220, 700))
    screen.see('Retry local indexing')
    screen.screenshot('index-needs-attention')
    held.rename(missing)
    screen.click_in('Retry local indexing', (220, 90, 1440, 890))
    def indexed():
        try:
            with sqlite3.connect(f'file:{workspace / "memory.sqlite"}?mode=ro', uri=True) as db:
                active = db.execute("SELECT count(*) FROM embedding_generations WHERE state='active'").fetchone()[0]
                vectors = db.execute('''
                    SELECT count(*) FROM embedding_spans s
                    JOIN embedding_active a ON a.generation_id = s.generation_id
                    WHERE s.vector IS NOT NULL
                ''').fetchone()[0]
                return active == 1 and vectors > 0 and vectors
        except sqlite3.OperationalError:
            return False
    vectors = wait(indexed, 'native E5 recovery and active index chunks', 90)
    wait(lambda: screen.locate('Retry local indexing', scale=2, contrast=True) is None,
         'retry control removed after recovery', 30)
    screen.screenshot('index-recovered')
    screen.close_notebook()
    assert_clean_exit(app)
    (output / 'result.json').write_text(json.dumps({
        'status': 'passed', 'same_process_retry': True, 'active_chunks': vectors,
        'fixture': 'synthetic meetings; isolated bundle missing an ONNX file, then restored',
        'model': 'real bundled E5, local CPU', 'clean_exit': True,
    }, indent=2))
    print('Verified real bundled E5 recovery from the Settings retry action without restart.', flush=True)
finally:
    if held.exists():
        held.rename(missing)
    fixture.close()

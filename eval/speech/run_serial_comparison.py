"""Run complete meeting ASR one process at a time with observed memory use.

Each case gets a fresh directory. Reports distinguish decoder completion,
admission and recognition diagnostics. No reference is supplied to the model.
"""
import argparse
from contextlib import contextmanager
import ctypes
from ctypes import wintypes
import json
import math
import os
from pathlib import Path
import platform
import subprocess
import sys
import time

from icsi_reference import score_raw_words


class ProcessCounters(ctypes.Structure):
    _fields_ = [('cb', wintypes.DWORD), ('PageFaultCount', wintypes.DWORD)] + [
        (name, ctypes.c_size_t) for name in ('PeakWorkingSetSize','WorkingSetSize',
        'QuotaPeakPagedPoolUsage','QuotaPagedPoolUsage','QuotaPeakNonPagedPoolUsage',
        'QuotaNonPagedPoolUsage','PagefileUsage','PeakPagefileUsage','PrivateUsage')]


class MemoryStatus(ctypes.Structure):
    _fields_ = [('dwLength', wintypes.DWORD), ('dwMemoryLoad', wintypes.DWORD)] + [
        (name, ctypes.c_ulonglong) for name in ('ullTotalPhys','ullAvailPhys',
        'ullTotalPageFile','ullAvailPageFile','ullTotalVirtual','ullAvailVirtual','ullAvailExtendedVirtual')]


def memory_sample(pid):
    if os.name != 'nt':
        status = Path(f'/proc/{pid}/status')
        if not status.exists():
            return None
        fields = {line.split(':')[0]: line.split(':')[1].strip() for line in status.read_text().splitlines() if ':' in line}
        available = next(line for line in Path('/proc/meminfo').read_text().splitlines() if line.startswith('MemAvailable:'))
        return dict(peak_resident_bytes=int(fields['VmHWM'].split()[0])*1024,
                    resident_bytes=int(fields['VmRSS'].split()[0])*1024,
                    available_system_bytes=int(available.split()[1])*1024)
    kernel = ctypes.WinDLL('kernel32', use_last_error=True)
    kernel.OpenProcess.restype = wintypes.HANDLE
    kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
    kernel.CloseHandle.argtypes = [wintypes.HANDLE]
    process = kernel.OpenProcess(0x0400 | 0x0010, False, pid)
    if not process:
        return None
    try:
        counters = ProcessCounters()
        counters.cb = ctypes.sizeof(counters)
        psapi = ctypes.WinDLL('psapi', use_last_error=True)
        psapi.GetProcessMemoryInfo.argtypes = [wintypes.HANDLE, ctypes.POINTER(ProcessCounters), wintypes.DWORD]
        if not psapi.GetProcessMemoryInfo(process, ctypes.byref(counters), counters.cb):
            return None
        status = MemoryStatus()
        status.dwLength = ctypes.sizeof(status)
        if not kernel.GlobalMemoryStatusEx(ctypes.byref(status)):
            return None
        return dict(peak_resident_bytes=counters.PeakWorkingSetSize,
                    resident_bytes=counters.WorkingSetSize,
                    peak_commit_bytes=counters.PeakPagefileUsage,
                    available_system_bytes=status.ullAvailPhys)
    finally:
        kernel.CloseHandle(process)


def write_json(path, data):
    temporary = path.with_suffix('.tmp')
    temporary.write_text(json.dumps(data, indent=2)+'\n', encoding='utf-8')
    temporary.replace(path)


@contextmanager
def prevent_idle_sleep(set_state=None, windows=None):
    """Request active computation without changing the display or power plan.

    Windows still permits explicit user sleep. Restore this thread's prior
    request on every exit, including failure and interruption.
    """
    if windows is None:
        windows = os.name == 'nt'
    if not windows:
        yield False
        return
    if set_state is None:
        kernel = ctypes.WinDLL('kernel32', use_last_error=True)
        set_state = kernel.SetThreadExecutionState
        set_state.argtypes = [wintypes.DWORD]
        set_state.restype = wintypes.DWORD
    previous = set_state(0x80000000 | 0x00000001)  # CONTINUOUS | SYSTEM_REQUIRED
    if not previous:
        raise OSError('Windows rejected idle-sleep prevention')
    try:
        yield True
    finally:
        if not set_state(previous):
            raise OSError('Windows could not restore the prior execution state')


def monitor(process, row, timeout, progress, sample_memory=memory_sample):
    """Reap the owned child on timeout, interruption or a monitoring failure."""
    started = last_report = time.monotonic()
    pressure_started = None
    try:
        with prevent_idle_sleep() as requested:
            row['idle_sleep_prevention_requested'] = requested
            while process.poll() is None:
                sample = sample_memory(process.pid)
                now = time.monotonic()
                if sample:
                    row['memory_samples'] += 1
                    row['peak_resident_bytes'] = max(row['peak_resident_bytes'], sample['peak_resident_bytes'])
                    if 'peak_commit_bytes' in sample:
                        row['peak_commit_bytes'] = max(row['peak_commit_bytes'] or 0, sample['peak_commit_bytes'])
                    available = sample['available_system_bytes']
                    previous = row['minimum_available_system_bytes']
                    row['minimum_available_system_bytes'] = available if previous is None else min(previous, available)
                    pressure_started = (now if pressure_started is None else pressure_started) if available < 256*1024*1024 else None
                if now-started > timeout or (pressure_started is not None and now-pressure_started > 60):
                    row['status'] = 'timed-out' if now-started > timeout else 'stopped-for-memory-pressure'
                    process.kill()
                    break
                if now-last_report >= 30:
                    row['wall_seconds'] = now-started
                    progress()
                    last_report = now
                time.sleep(min(1, max(0.01, timeout-(now-started))))
            process.wait()
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        row.update(exit_code=process.returncode, wall_seconds=time.monotonic()-started)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--data-dir', type=Path, required=True)
    parser.add_argument('--models-root', type=Path, required=True)
    parser.add_argument('--output-root', type=Path, required=True)
    parser.add_argument('--models', nargs='+', choices=('tiny','small'), default=['tiny','small'])
    parser.add_argument('--meetings', nargs='+', choices=('Bmr013','Bmr018','Bro021'), default=['Bmr013'])
    parser.add_argument('--timeout-seconds', type=float, default=7200)
    args = parser.parse_args()
    if not math.isfinite(args.timeout_seconds) or args.timeout_seconds <= 0:
        parser.error('--timeout-seconds must be finite and positive')
    if len(set(args.models)) != len(args.models) or len(set(args.meetings)) != len(args.meetings):
        parser.error('Each model and meeting may appear only once')
    if os.name == 'nt' and sys.prefix != sys.base_prefix:
        parser.error('Use the base Python interpreter with the pinned packages on PYTHONPATH. '
                     'Windows venv launchers create an unmeasured interpreter child.')
    output = args.output_root.resolve()
    output.mkdir(parents=True, exist_ok=False)
    data = args.data_dir.resolve()
    models = args.models_root.resolve()
    report = dict(scope='Sequential complete-input Windows ASR comparison; no diarization or Flutter',
                  status='running', sequential=True, sampling_interval_seconds=1,
                  host=dict(os=platform.platform(), python=platform.python_version(),
                            logical_cpus=os.cpu_count()),
                  limitations=['One unseeded run per case; temperature fallback may vary.',
                               'Background desktop activity is not controlled.',
                               'Peak commit is committed virtual memory, not physical RAM.',
                               'Linux implementation is not yet validated.'], cases=[])
    env = {k:os.environ[k] for k in ('SystemRoot','WINDIR','PATH','TEMP','TMP','PYTHONPATH') if k in os.environ}
    env.update(HF_HOME=str(output/'offline-cache'), HF_HUB_OFFLINE='1', TRANSFORMERS_OFFLINE='1',
               HF_HUB_DISABLE_TELEMETRY='1', PYTHONNOUSERSITE='1', OMP_NUM_THREADS='4', MKL_NUM_THREADS='4')
    script = Path(__file__).with_name('run_meeting_asr.py')
    for meeting in args.meetings:
        for model in args.models:
            case_output = output/f'{meeting}-{model}'
            row = dict(id=meeting, model=model, status='running', memory_samples=0,
                       peak_resident_bytes=0, peak_commit_bytes=None, minimum_available_system_bytes=None)
            report['cases'].append(row)
            write_json(output/'comparison.json', report)
            with (output/f'{meeting}-{model}.log').open('x', encoding='utf-8') as log:
                process = subprocess.Popen([sys.executable, '-B', str(script),
                    '--wav', str(data/f'{meeting}.interaction.wav'),
                    '--model', str(models/f'faster-whisper-{model}'), '--output', str(case_output)],
                    stdin=subprocess.DEVNULL, stdout=log, stderr=log, env=env)
                def progress():
                    write_json(output/'comparison.json', report)
                    print(json.dumps({k:row[k] for k in ('id','model','status','wall_seconds','peak_resident_bytes')}),flush=True)
                try:
                    monitor(process, row, args.timeout_seconds, progress)
                except BaseException:
                    row['status'] = 'interrupted'
                    report['status'] = 'incomplete'
                    write_json(output/'comparison.json', report)
                    raise
            run_path = case_output/'run.json'
            if row['status']=='running':
                row['status'] = 'process-complete' if process.returncode==0 else 'failed'
            if run_path.exists():
                run = json.loads(run_path.read_text(encoding='utf-8'))
                row['run'] = run
                if process.returncode == 0 and run['status']=='decoder-complete' and row['status']=='process-complete':
                    segments = [json.loads(line) for line in (case_output/'raw-segments.jsonl').read_text(encoding='utf-8').splitlines()]
                    reference = json.loads((data/'references'/f'{meeting}.json').read_text(encoding='utf-8'))
                    try:
                        row['diagnostics'] = score_raw_words(reference, segments)
                    except ValueError as error:
                        row['diagnostics'] = dict(status='unscorable', reason=str(error))
                    row['real_time_factor'] = run['wall_seconds']/run['duration_seconds']
            write_json(output/'comparison.json', report)
            if row['status'] in ('stopped-for-memory-pressure','timed-out'):
                report['status'] = 'incomplete'
                write_json(output/'comparison.json', report)
                return 1
    complete = all(r['status']=='process-complete' and r.get('run',{}).get('status')=='decoder-complete' for r in report['cases'])
    report['status'] = 'complete' if complete else 'incomplete'
    write_json(output/'comparison.json', report)
    return 0 if complete else 1


if __name__ == '__main__':
    raise SystemExit(main())

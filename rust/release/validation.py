"""Write VALIDATION.json for a published release from check.ps1's results:
the end-to-end streams, protocol checks, display self-test and install.

usage: validation.py --version V --package DIR --work DIR --out FILE [--scope TEXT] [--seconds N]
                     [--real-client FILE] [--installed] [--skipped CASE ...]
"""
import argparse, datetime, hashlib, json, pathlib, re

parser = argparse.ArgumentParser()
parser.add_argument('--version', required=True)
parser.add_argument('--package', required=True, type=pathlib.Path)
parser.add_argument('--work', required=True, type=pathlib.Path)
parser.add_argument('--out', required=True, type=pathlib.Path)
parser.add_argument('--scope', default='')
parser.add_argument('--seconds', type=int, help='how long the host check took')
parser.add_argument('--real-client', type=pathlib.Path, help="the laptop's smoke.ps1 result")
parser.add_argument('--installed', action='store_true')
# Stream cases left out on purpose (check.ps1 -SkipStreams); recorded, never silent.
parser.add_argument('--skipped', action='append', default=[])
args = parser.parse_args()
work, version = args.work, args.version


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


results = sorted(work.glob('e2e-*/result.json'))
streams = [json.loads(p.read_text()) for p in results if not p.parent.name.endswith('-failed')]
# A case faster than the captured display refreshes (hevc-120 on a 60 Hz monitor).
display_skips = [s for s in streams if s.get('skipped')]
streams = [s for s in streams if not s.get('skipped')]
assert streams and all(s['passed'] for s in streams), 'an end-to-end stream failed'
skipped = set(args.skipped)
# (codec, VRR, keyframe requests while the picture moves)
key = lambda s: (s['codec'], s.get('vrr', False), bool(s.get('recovery_requests')))
required = {('h264', False, False), ('hevc', False, False), ('av1', False, False), ('hevc', True, False),
            ('hevc', False, True), ('pyrowave', False, False), ('pyrowave-hdr-444', False, False)}
required -= {(case.removesuffix('-vrr').removesuffix('-recovery'), case.endswith('-vrr'), case.endswith('-recovery'))
             for case in skipped}
assert required <= {key(s) for s in streams}, 'the fixed-rate, VRR, keyframe-request or PyroWave release matrix is incomplete'
cases = {s.get('case') for s in streams + display_skips}
assert 'hevc-120' in skipped or 'hevc-120' in cases, 'the 120 FPS stream is missing'
assert 'hevc-warp' in skipped or 'hevc-warp' in cases, 'the Warp-style stream (launched at 60, asking for 120) is missing'
assert 'hevc-behind' in skipped or 'hevc-behind' in cases, 'the stream with the strip behind a repainting window is missing'
assert ({'pyrowave', 'pyrowave-hdr-444'} - skipped) <= {s['codec'] for s in streams if s.get('mode') == '1920x1080x60' and not s.get('vrr', False)}, '1080p60 SDR and HDR PyroWave results are required'
assert all(s.get('audio_continuous') == 1 and s.get('motion_coverage', 0) >= .95 for s in streams), 'real audio and motion measurements are required'
# A stream that failed once and passed when run again is recorded with both runs.
for failed in (json.loads(p.read_text()) for p in results if p.parent.name.endswith('-failed')):
    case = lambda s: s.get('case') or key(s)
    next(s for s in streams if case(s) == case(failed))['first_attempt_failed'] = failed
protocol = json.loads((work / 'protocol' / 'result.json').read_text())
assert protocol['passed'], 'a protocol check failed'

host_sha256 = sha(args.package / 'butterpollo.exe')
virtual_cases = [s.get('case') or s['codec'] for s in streams if s.get('virtual_display')]
capture = ('WGC captured a virtual display for ' + ', '.join(virtual_cases) + ' and the physical desktop for the other cases.'
           if virtual_cases else 'WGC captured the physical desktop without display mode or HDR changes.')
validation = dict(
    version=version, host_sha256=host_sha256,
    checked_at_utc=datetime.datetime.now(datetime.timezone.utc).isoformat(),
    end_to_end=dict(
        scope='The independent moonlight-common-c client pairs with the isolated packaged host over loopback '
              'using a PIN, launches over encrypted RTSP and decodes video and audio. ' + capture,
        streams=streams, protocol_checks=protocol['checks'], skipped_streams=sorted(skipped),
        skipped_for_display=[dict(case=s['case'], reason=s['skipped']) for s in display_skips]),
    installed=args.installed, check_seconds=args.seconds,
    real_client=json.loads(args.real_client.read_text(encoding='utf-8-sig')) if args.real_client else 'skipped')
if args.installed:
    installed = json.loads((work / 'elevated' / 'installed.json').read_text(encoding='utf-8-sig'))
    expected_version = re.sub(r'-rc\.\d+$', '', version) if str(installed.get('setup', '')).startswith('rubylight-rc-setup-') else version
    assert installed['setup_exit'] == 0 and installed['reported_version'] == expected_version, installed
    assert installed['host_sha256'] == host_sha256, 'the installed host is not this release'
    validation['installation'] = installed
    self_test = work / 'elevated' / 'display-self-test.json'
    if self_test.exists():
        validation['display_self_test'] = json.loads(self_test.read_text(encoding='utf-8-sig'))
if args.scope:
    validation['hardware_scope'] = args.scope
args.out.write_text(json.dumps(validation, indent=2) + '\n', encoding='utf-8')
real = validation['real_client']
print(f'{version}: {len(streams)} streams, protocol checks and {"install" if args.installed else "no install"} passed; '
      f'real-client smoke test {"skipped" if real == "skipped" else "passed" if real["passed"] else "FAILED"}')

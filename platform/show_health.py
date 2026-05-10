import json, sys
from pathlib import Path
envs_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('envs')
logs_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else Path('logs')
files = list(envs_dir.glob('*.json')) if envs_dir.exists() else []
if not files:
    print('  No active environments')
for f in sorted(files):
    try:
        e = json.loads(f.read_text())
        eid = e['id']
        status = e.get('status', '?')
        h = logs_dir / eid / 'health.log'
        last = 'no data yet'
        if h.exists():
            lines = h.read_text().strip().splitlines()
            if lines:
                try:
                    l = json.loads(lines[-1])
                    ok = 'OK' if l.get('ok') else 'FAIL'
                    last = f"{ok} HTTP {l.get('status_code','?')} in {l.get('latency_ms','?')}ms"
                except:
                    last = lines[-1]
        icon = 'UP' if status == 'running' else 'DOWN' if status in ('crashed','degraded') else '??'
        print(f"  [{icon}] {eid} - status={status} - {last}")
    except:
        pass

import json, time, sys
from pathlib import Path
envs_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else Path('envs')
files = list(envs_dir.glob('*.json')) if envs_dir.exists() else []
if not files:
    print('  No active environments')
else:
    now = int(time.time())
    print(f"  {'ID':<34} {'NAME':<16} {'STATUS':<16} {'TTL':>8}")
    print(f"  {'-'*34} {'-'*16} {'-'*16} {'-'*8}")
    for f in sorted(files):
        try:
            e = json.loads(f.read_text())
            rem = max(0, e.get('created_epoch', now) + e.get('ttl', 1800) - now)
            print(f"  {e['id']:<34} {e['name']:<16} {e.get('status','?'):<16} {rem//60}m{rem%60:02d}s")
        except:
            pass

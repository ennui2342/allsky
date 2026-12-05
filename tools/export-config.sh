#!/bin/bash
# Export the Pi's live indi-allsky config, with every secret field blanked on
# the Pi itself, to pi-config/indi-allsky.json for version control. Run from
# the Mac after any config change:
#
#   tools/export-config.sh [ubuntu@indi-allsky.local]
#
# Blanked: any non-empty field whose name contains PASSWORD, APIKEY, API_KEY,
# SECRET, APPLICATIONKEY or MACADDRESS (including the *_E encrypted copies).
set -euo pipefail
PI=${1:-ubuntu@indi-allsky.local}
OUT=$(cd "$(dirname "$0")/.." && pwd)/pi-config/indi-allsky.json
mkdir -p "$(dirname "$OUT")"

ssh "$PI" 'cd ~/indi-allsky && ./config.py dump 2>/dev/null | python3 -c "
import json, re, sys
secret = re.compile(r\"PASSWORD|APIKEY|API_KEY|SECRET|APPLICATIONKEY|MACADDRESS\")
def scrub(o):
    if isinstance(o, dict):
        return {k: (\"REDACTED\" if secret.search(k) and not k.endswith(\"_comment\") and isinstance(v, str) and v else scrub(v))
                for k, v in o.items()}
    if isinstance(o, list):
        return [scrub(v) for v in o]
    return o
json.dump(scrub(json.load(sys.stdin)), sys.stdout, indent=4, sort_keys=True, ensure_ascii=False)
print()
"' > "$OUT.tmp"
mv "$OUT.tmp" "$OUT"
echo "wrote $OUT"

#!/usr/bin/env bash
# 정원 초과 신청이 0건인지 확인한다(spike.js 뒤에 실행).
#   ./scripts/check-oversell.sh
set -uo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/lib.sh"

BASE=$(service_url)
STATS=$(curl -s "$BASE/api/stats")
STATS="$STATS" "$PY" - <<'PY'
import json, os, sys

d = json.loads(os.environ["STATS"])
print("%3s %9s %8s %6s  %8s %10s" % ("id", "capacity", "counter", "rows", "oversold", "consistent"))
for e in d["events"]:
    print("%3d %9d %8d %6d  %8s %10s" % (
        e["id"], e["capacity"], e["reserved_counter"], e["reservation_rows"],
        e["oversold"], e["consistent"]))
bad = [e for e in d["events"] if e["oversold"] or not e["consistent"]]
print()
print("RESULT:", "FAIL" if bad else "PASS (정원 초과 0건, 카운터와 신청 행 수 일치)")
sys.exit(1 if bad else 0)
PY

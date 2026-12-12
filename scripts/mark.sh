#!/usr/bin/env bash
# 타임라인 기록: 행동할 때마다 실행하면 timeline.csv 에 UTC 시각이 쌓인다(분 단위 타임라인의 근거).
#   ./scripts/mark.sh inject "web-1 Stop(콘솔)"
#   TIMELINE=scenarios/s1-outage/timeline.csv ./scripts/mark.sh detected "InstanceDown 알림"
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
FILE=${TIMELINE:-$ROOT/evidence/measure/timeline.csv}
mkdir -p "$(dirname "$FILE")"
[ -f "$FILE" ] || echo "utc,kst,label,note" > "$FILE"

label=${1:?사용법: mark.sh <label> [note]}
note=${2:-}
utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
kst=$(TZ=Asia/Seoul date +%H:%M:%S 2>/dev/null || date +%H:%M:%S)
printf '%s,%s,%s,"%s"\n' "$utc" "$kst" "$label" "${note//\"/\'}" >> "$FILE"
echo "$utc ($kst KST) $label $note -> $FILE"

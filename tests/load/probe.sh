#!/usr/bin/env bash
# 페일오버 측정용 1초 간격 요청 기록. Ctrl+C 또는 kill 로 끝낸다.
# 출력(CSV): epoch_ms,utc,http_code,time_total_s,instance
#   ./tests/load/probe.sh > evidence/measure/failover.csv
#   BASE_URL=http://<service_ip> ./tests/load/probe.sh
set -uo pipefail

if [ -z "${BASE_URL:-}" ]; then
  ROOT=$(cd "$(dirname "$0")/../.." && pwd)
  BASE_URL="http://$(terraform -chdir="$ROOT/terraform" output -raw service_ip)"
fi
INTERVAL=${INTERVAL:-1}

now_ms() {
  local t
  t=$(date +%s%3N 2>/dev/null)
  case "$t" in
    *N*|"") python3 -c 'import time; print(int(time.time()*1000))' 2>/dev/null || python -c 'import time; print(int(time.time()*1000))' ;;
    *) echo "$t" ;;
  esac
}

echo "epoch_ms,utc,http_code,time_total_s,instance"
while true; do
  start_ms=$(now_ms)
  utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  out=$(curl -s -o /dev/null -D - --max-time 2 -w '\n__CODE__ %{http_code} %{time_total}' "$BASE_URL/" 2>/dev/null)
  code=$(printf '%s' "$out" | awk '/^__CODE__/ {print $2}')
  ttot=$(printf '%s' "$out" | awk '/^__CODE__/ {print $3}')
  inst=$(printf '%s' "$out" | tr -d '\r' | awk -F': ' 'tolower($1)=="x-instance" {print $2}')
  echo "${start_ms},${utc},${code:-000},${ttot:-2.0},${inst:-none}"
  sleep "$INTERVAL"
done

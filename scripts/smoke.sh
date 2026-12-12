#!/usr/bin/env bash
# 배포 직후 스모크 테스트. 모든 항목이 PASS 여야 다음 단계로 간다.
#   ./scripts/smoke.sh
set -uo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/lib.sh"
require_ssh_conf

BASE=$(service_url)
FAILED=0
echo "SeatRush smoke test: $BASE ($(utc_now))"

echo "[1] 헬스체크"
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$BASE/healthz")
[ "$code" = "200" ] && pass "/healthz 200" || fail "/healthz $code"

echo "[2] 로드밸런싱: 20번 요청해 응답한 web 을 센다"
seen=$(for _ in $(seq 1 20); do
  curl -s -D - -o /dev/null --max-time 3 "$BASE/" | tr -d '\r' | awk -F': ' 'tolower($1)=="x-instance" {print $2}'
done | sort | uniq -c)
echo "$seen" | sed 's/^/      /'
n=$(echo "$seen" | grep -c . || true)
want=$(web_hosts | wc -w | tr -d ' ')
if [ "$n" -ge 2 ] || [ "$want" -lt 2 ]; then pass "web $n 대가 응답(설정 $want 대)"; else fail "web 1 대만 응답(설정 $want 대). LB 분산 확인 필요"; fi

echo "[3] 조회와 캐시"
curl -s -o /dev/null "$BASE/api/events"
cache=$(curl -s -D - -o /dev/null "$BASE/api/events" | tr -d '\r' | awk -F': ' 'tolower($1)=="x-cache" {print $2}')
[ "$cache" = "HIT" ] && pass "두 번째 조회 X-Cache=HIT" || fail "두 번째 조회 X-Cache=$cache (web 이 바뀌어도 Redis 는 공유되므로 HIT 여야 한다)"

echo "[4] 신청(DB 쓰기)"
sid="SMOKE-$(date +%s)"
# 부하 테스트로 매진된 행사가 있을 수 있어, 남은 좌석이 있는 행사를 고른다(캐시를 피하려고 /api/stats 사용)
eid=$(curl -s "$BASE/api/stats" | json_get 'next((e["id"] for e in d["events"] if e["reserved_counter"] < e["capacity"]), "")')
if [ -z "$eid" ]; then
  echo "      모든 행사가 매진 상태다. 좌석 초기화 후 다시 실행한다"
  fail "신청 시험 불가(전 행사 매진)"
else
code=$(curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
  -d "{\"student_id\":\"$sid\"}" "$BASE/api/events/$eid/reservations")
[ "$code" = "201" ] && pass "행사 $eid 신청 201" || fail "행사 $eid 신청 $code"
code=$(curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' \
  -d "{\"student_id\":\"$sid\"}" "$BASE/api/events/$eid/reservations")
[ "$code" = "409" ] && pass "중복 신청 409" || fail "중복 신청 $code"
fi

echo "[5] 정합성"
over=$(curl -s "$BASE/api/stats" | json_get 'd["oversold"]')
[ "$over" = "False" ] && pass "정원 초과 없음" || fail "oversold=$over"

echo "[6] 관측(mon 의 Prometheus 대상)"
targets=$(rssh mon "curl -s http://127.0.0.1:9090/api/v1/targets" 2>/dev/null || true)
if [ -n "$targets" ]; then
  summary=$(echo "$targets" | "$PY" -c '
import json,sys
d=json.load(sys.stdin)["data"]["activeTargets"]
up=[t for t in d if t["health"]=="up"]
down=[t["labels"]["job"]+" "+t["labels"]["instance"] for t in d if t["health"]!="up"]
print(f"{len(up)}/{len(d)} up")
for x in down: print("down: "+x)')
  echo "$summary" | sed 's/^/      /'
  if echo "$summary" | grep -q '^down: ' ; then
    if echo "$summary" | grep '^down: ' | grep -qv 'blackbox-lb'; then fail "내려간 대상이 있다"; else pass "blackbox-lb 외 모두 up(hairpin 미지원이면 정상)"; fi
  else pass "모든 대상 up"; fi
else
  fail "mon 접속 실패(ssh -F $SSH_CONF mon)"
fi

echo "[7] 백업 타이머"
if rssh mon "systemctl is-active seatrush-backup.timer" 2>/dev/null | grep -q active; then pass "seatrush-backup.timer active"; else fail "백업 타이머 비활성"; fi

echo
if [ "$FAILED" -eq 0 ]; then echo "RESULT: ALL PASS"; else echo "RESULT: $FAILED FAIL"; exit 1; fi

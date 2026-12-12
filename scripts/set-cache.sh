#!/usr/bin/env bash
# 캐시 켜기·끄기(부하 테스트 전후 비교용). web 을 한 대씩 재시작해 서비스는 끊기지 않는다.
#   ./scripts/set-cache.sh off
#   ./scripts/set-cache.sh on
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/lib.sh"
require_ssh_conf

mode=${1:?사용법: set-cache.sh on|off}
case "$mode" in
  on) val=true ;;
  off) val=false ;;
  *) echo "on 또는 off" >&2; exit 2 ;;
esac

for h in $(web_hosts); do
  echo "== $h: CACHE_ENABLED=$val"
  rssh "$h" "sudo sed -i 's/^CACHE_ENABLED=.*/CACHE_ENABLED=$val/' /etc/seatrush/app.env && sudo systemctl restart seatrush"
  for _ in $(seq 1 30); do
    if rssh "$h" "curl -fs http://127.0.0.1:8000/healthz >/dev/null"; then break; fi
    sleep 1
  done
  echo "   $h ready"
  sleep 3
done
if [ "$mode" = "on" ]; then
  echo "캐시가 비어 있다. 1분 정도 예열 부하를 준 뒤 측정한다."
fi

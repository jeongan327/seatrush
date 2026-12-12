#!/usr/bin/env bash
# 롤링 배포(6주차): app/ 을 web 에 한 대씩 반영한다. 한 대가 재시작하는 동안 나머지가 응답한다.
#   ./scripts/deploy-rolling.sh            # app/ 전체
#   APP_VERSION=1.1.0 ./scripts/deploy-rolling.sh
# 다른 터미널에서 ./tests/load/probe.sh 를 켜 두면 배포 중 실패 요청 수(무중단 여부)를 잴 수 있다.
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/lib.sh"
require_ssh_conf

for h in $(web_hosts); do
  echo "== $h: 배포 시작 $(utc_now)"
  tar -C "$ROOT/app" --exclude tests --exclude __pycache__ --exclude '*.pyc' -czf - . \
    | rssh "$h" "sudo tar -C /opt/seatrush/app -xzf - && sudo chown -R root:root /opt/seatrush/app"
  rssh "$h" "sudo /opt/seatrush/venv/bin/pip install --no-cache-dir -q -r /opt/seatrush/app/requirements.txt"
  if [ -n "${APP_VERSION:-}" ]; then
    rssh "$h" "sudo sed -i 's/^APP_VERSION=.*/APP_VERSION=$APP_VERSION/' /etc/seatrush/app.env"
  fi
  rssh "$h" "sudo systemctl restart seatrush"
  ok=0
  for _ in $(seq 1 30); do
    if rssh "$h" "curl -fs http://127.0.0.1:8000/healthz"; then ok=1; break; fi
    sleep 1
  done
  echo
  if [ "$ok" -ne 1 ]; then
    echo "$h 가 정상화되지 않았다. 배포를 멈춘다(나머지 web 은 이전 버전으로 계속 응답한다)." >&2
    exit 1
  fi
  echo "== $h: 완료. LB 가 다시 넣을 시간을 준다"
  sleep 10
done
echo "롤링 배포 완료 $(utc_now)"

#!/usr/bin/env bash
# 신청 데이터 초기화(측정 사이에 좌석을 비운다). mon 의 운영 계정으로 DB 에 접속한다.
#   ./scripts/reset-seats.sh        # 모든 행사
#   ./scripts/reset-seats.sh 3      # 행사 3 만
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/lib.sh"
require_ssh_conf

id=${1:-}
if [ -n "$id" ]; then
  case "$id" in *[!0-9]*) echo "행사 번호는 숫자" >&2; exit 2 ;; esac
  sql="DELETE FROM reservations WHERE event_id=$id; UPDATE events SET reserved=0 WHERE id=$id;"
else
  sql="DELETE FROM reservations; UPDATE events SET reserved=0;"
fi
rssh mon "sudo mariadb --defaults-extra-file=/etc/seatrush/ops.cnf seatrush -e '$sql SELECT id, capacity, reserved FROM events;'"

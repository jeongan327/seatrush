#!/bin/bash
# mon 에 있는 백업으로 db 를 복원한다.
#   sudo seatrush-restore.sh latest
#   sudo seatrush-restore.sh /var/backups/seatrush/seatrush-20261210T010000Z.sql.gz
set -euo pipefail

DIR=/var/backups/seatrush
CNF=/etc/seatrush/ops.cnf
TARGET=${1:-latest}

if [ "$TARGET" = "latest" ]; then
  TARGET=$(ls -1t "$DIR"/seatrush-*.sql.gz | head -1)
fi
BASE=${TARGET%.sql.gz}
echo "restore from: $TARGET"
cat "$BASE.meta"

# 1) 무결성 확인
(cd "$DIR" && sha256sum -c "$(basename "$BASE").sha256")

# 2) db 가 접속을 받을 때까지 기다린다(새 VM 은 부팅·설치에 수 분 걸린다)
for i in $(seq 1 60); do
  if mariadb --defaults-extra-file="$CNF" -e "SELECT 1" seatrush >/dev/null 2>&1; then break; fi
  echo "waiting for db... ($i)"
  sleep 10
done

# 3) 복원(덤프에 DROP TABLE IF EXISTS 가 들어 있어 빈 스키마를 덮어쓴다)
gunzip -c "$TARGET" | mariadb --defaults-extra-file="$CNF" seatrush

# 4) 검증: 행 수가 백업 시점과 같은가
EXPECTED=$(grep '^reservation_rows=' "$BASE.meta" | cut -d= -f2)
ACTUAL=$(mariadb --defaults-extra-file="$CNF" -N -e "SELECT COUNT(*) FROM seatrush.reservations")
echo "reservation_rows expected=$EXPECTED actual=$ACTUAL"
if [ "$EXPECTED" != "$ACTUAL" ]; then
  echo "VERIFY FAILED" >&2
  exit 1
fi
echo "VERIFY OK"

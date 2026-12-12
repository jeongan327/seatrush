#!/bin/bash
# mon 에서 db 의 덤프를 가져와 보관한다(15분 주기 타이머). db VM 을 잃어도 백업은 mon 에 남는다.
# 결과: /var/backups/seatrush/seatrush-<UTC>.sql.gz + .sha256 + .meta
set -euo pipefail

DIR=/var/backups/seatrush
CNF=/etc/seatrush/ops.cnf
KEEP=${KEEP:-96}            # 15분 × 96 = 24시간치
PROM=/var/lib/prometheus/node-exporter/seatrush_backup.prom
mkdir -p "$DIR"

write_metric() {
  {
    echo "# TYPE seatrush_backup_last_$1_timestamp_seconds gauge"
    echo "seatrush_backup_last_$1_timestamp_seconds $(date +%s)"
    if [ "$1" = "success" ]; then
      echo "# TYPE seatrush_backup_last_size_bytes gauge"
      echo "seatrush_backup_last_size_bytes $2"
      echo "# TYPE seatrush_backup_last_rows gauge"
      echo "seatrush_backup_last_rows $3"
    fi
  } > "$PROM.tmp"
  # 이전 성공 기록은 유지한다(실패만 덧붙인다)
  if [ "$1" = "failure" ] && [ -f "$PROM" ]; then
    grep -v 'last_failure' "$PROM" >> "$PROM.tmp" || true
  fi
  mv "$PROM.tmp" "$PROM"
}
trap 'write_metric failure' ERR

# 빈 DB(교체 직후 복원 전)는 백업하지 않는다. 빈 덤프가 "최신"이 되어 복원 대상으로 잘못 선택되는 것을 막는다(DR 연습에서 발견)
TABLES=$(mariadb --defaults-extra-file="$CNF" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='seatrush'" 2>/dev/null || echo 0)
if [ "${TABLES:-0}" -eq 0 ]; then
  echo "skip: seatrush 스키마에 테이블이 없다(빈 DB). 백업하지 않는다" >&2
  write_metric failure
  exit 1
fi

TS=$(date -u +%Y%m%dT%H%M%SZ)
BASE="$DIR/seatrush-$TS"

mariadb-dump --defaults-extra-file="$CNF" --single-transaction --no-tablespaces --routines \
  --skip-lock-tables seatrush | gzip -c > "$BASE.sql.gz.tmp"
mv "$BASE.sql.gz.tmp" "$BASE.sql.gz"
(cd "$DIR" && sha256sum "$(basename "$BASE.sql.gz")" > "$(basename "$BASE").sha256")

ROWS=$(mariadb --defaults-extra-file="$CNF" -N -e "SELECT COUNT(*) FROM seatrush.reservations" 2>/dev/null || echo 0)
SIZE=$(stat -c %s "$BASE.sql.gz")
cat > "$BASE.meta" <<EOF
backup_utc=$TS
reservation_rows=$ROWS
size_bytes=$SIZE
EOF

# 오래된 백업 정리
ls -1t "$DIR"/seatrush-*.sql.gz 2>/dev/null | tail -n +"$((KEEP + 1))" | while read -r old; do
  rm -f "$old" "${old%.sql.gz}.sha256" "${old%.sql.gz}.meta"
done

write_metric success "$SIZE" "$ROWS"
echo "backup ok: $BASE.sql.gz rows=$ROWS size=$SIZE"

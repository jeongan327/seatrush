#!/usr/bin/env bash
# DB 백업·복구 연습(RPO·RTO 실측). 단계마다 Enter 를 눌러 진행한다.
#   1) 지금 백업 한 번 실행(백업 시각 기록)
#   2) 백업 뒤에 신청 2건 추가(이 2건이 잃을 데이터)
#   3) 사고: db VM 과 데이터 디스크를 Terraform 으로 교체(T0)
#   4) mon 의 최신 백업으로 복원·검증(T1)
#   5) RPO = T0 - 백업 시각, RTO = T1 - T0
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/lib.sh"
require_ssh_conf

OUT_DIR="$ROOT/evidence/measure"
mkdir -p "$OUT_DIR"
LOG="$OUT_DIR/dr-drill-$(date -u +%Y%m%dT%H%M%SZ).log"
exec > >(tee -a "$LOG") 2>&1
BASE=$(service_url)
DB_IP=$(tf_out_json private_ips | json_get 'd["db"]')

step() { echo; echo "===== $* ====="; read -r -p "Enter 로 진행 (Ctrl+C 중단) " _; }

step "1/5 지금 백업 실행"
rssh mon "sudo systemctl start seatrush-backup.service && sudo journalctl -u seatrush-backup.service -n 3 --no-pager"
META=$(rssh mon 'f=$(sudo ls -1t /var/backups/seatrush | grep "\.meta$" | head -1); sudo cat "/var/backups/seatrush/$f"')
echo "$META"
BACKUP_UTC=$(echo "$META" | awk -F= '/^backup_utc=/ {print $2}')
BEFORE=$(curl -s "$BASE/api/stats")

step "2/5 백업 뒤 신청 2건 추가(백업에 없는 데이터)"
for i in 1 2; do
  curl -s -o /dev/null -w "after-$i: %{http_code}\n" -H 'Content-Type: application/json' \
    -d "{\"student_id\":\"DR-AFTER-$i-$(date +%s)\"}" "$BASE/api/events/2/reservations"
done

step "3/5 사고: db VM + 데이터 디스크 교체(terraform 이 yes 를 묻는다)"
T0=$(utc_now)
echo "T0 (사고 시각) = $T0"
terraform -chdir="$TF_DIR" apply \
  -replace='module.db.cloudstack_instance.this' \
  -replace='cloudstack_disk.db_data'
ssh-keygen -R "$DB_IP" -f "$HOME/.ssh/seatrush_known_hosts" >/dev/null 2>&1 || true
echo "새 db 의 cloud-init 완료를 기다린다(수 분)"
# 새 VM 이 부팅해 SSH 가 열릴 때까지 기다린 뒤(최대 10분) 설치 완료를 기다린다
for _ in $(seq 1 60); do
  if rssh db "cloud-init status --wait" 2>/dev/null; then break; fi
  sleep 10
done

step "4/5 mon 의 최신 백업으로 복원"
rssh mon "sudo seatrush-restore.sh latest"
T1=$(utc_now)
echo "T1 (복원 검증 완료) = $T1"
AFTER=$(curl -s "$BASE/api/stats")

echo
echo "===== 5/5 결과 ====="
BACKUP_UTC="$BACKUP_UTC" T0="$T0" T1="$T1" BEFORE="$BEFORE" AFTER="$AFTER" "$PY" - <<'PY'
import json, os
from datetime import datetime
b = datetime.strptime(os.environ["BACKUP_UTC"], "%Y%m%dT%H%M%SZ")
t0 = datetime.strptime(os.environ["T0"], "%Y-%m-%dT%H:%M:%SZ")
t1 = datetime.strptime(os.environ["T1"], "%Y-%m-%dT%H:%M:%SZ")
before = {e["id"]: e["reservation_rows"] for e in json.loads(os.environ["BEFORE"])["events"]}
try:
    after = {e["id"]: e["reservation_rows"] for e in json.loads(os.environ["AFTER"])["events"]}
except Exception:
    after = {}
print(f"백업 시각      {b.time()} UTC")
print(f"T0 (사고)      {t0.time()} UTC")
print(f"T1 (복원 완료) {t1.time()} UTC")
print(f"RPO (잃은 시간) = {t0 - b}   목표 15분")
print(f"RTO (복구 시간) = {t1 - t0}   목표 30분")
print(f"행사 2 신청 행: 백업 직후 {before.get(2)} → 복원 후 {after.get(2)} (백업 뒤 추가한 2건은 돌아오지 않는다)")
PY
echo
echo "기록 파일: $LOG"

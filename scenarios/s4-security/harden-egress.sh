#!/usr/bin/env bash
# S4 개선: 모든 VM 의 ufw 를 "나가는 것도 기본 차단"으로 바꾸고 허용 목록만 연다.
#  - 내부망(격리 네트워크 CIDR): 모두 허용(web↔db·cache, mon 수집 등)
#  - DNS(53)·NTP(123): 허용
#  - HTTP/HTTPS(80·443): /etc/seatrush/egress-allow.txt 의 패키지 저장소 IP 로만
#  - 그 밖은 차단 + 로그(UFW BLOCK) → egress-watch 가 seatrush_ufw_blocked_outbound_total 로 집계
# 되돌리기: ./scenarios/s4-security/harden-egress.sh --undo
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/../../scripts/lib.sh"
require_ssh_conf

HOSTS="mon cache db $(web_hosts)"
if [ "$(tf_out lb_mode)" = "vm" ]; then HOSTS="$HOSTS lb"; fi

if [ "${1:-}" = "--undo" ]; then
  for h in $HOSTS; do
    echo "== $h: outgoing allow 로 되돌림"
    rssh "$h" "sudo ufw default allow outgoing && sudo ufw reload"
  done
  exit 0
fi

for h in $HOSTS; do
  echo "== $h"
  # mon 은 bastion 이라 SSH 가 끊기지 않도록 규칙을 먼저 넣고 마지막에 기본값을 바꾼다
  rssh "$h" 'set -e
NET=$(head -1 /etc/seatrush/egress-allow.txt)
sudo ufw allow out to "$NET" comment "egress: internal"
sudo ufw allow out 53 comment "egress: dns"
sudo ufw allow out 123/udp comment "egress: ntp"
tail -n +2 /etc/seatrush/egress-allow.txt | sort -u | while read -r ip; do
  [ -n "$ip" ] || continue
  sudo ufw allow out to "$ip" port 80,443 proto tcp comment "egress: mirror" >/dev/null
done
sudo ufw logging low
sudo ufw default deny outgoing
sudo ufw reload
sudo ufw status verbose | head -8'
done
echo "완료. 확인: ./scenarios/s4-security/simulate-exfil.sh 60  → 성공 0 회 + UFW BLOCK 로그"

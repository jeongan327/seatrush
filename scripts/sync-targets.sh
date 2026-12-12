#!/usr/bin/env bash
# web_count 를 바꾼 뒤 실행한다. mon 의 Prometheus 대상(file_sd)과 (lb_mode=vm 이면) LB VM 의 upstream 을 갱신한다.
# cloud-init 은 VM 을 처음 만들 때만 적용되므로(ignore_changes) 이 스크립트가 그 차이를 메운다.
#   ./scripts/sync-targets.sh
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/lib.sh"
require_ssh_conf

IPS=$(tf_out_json web_ips | "$PY" -c 'import json,sys; print(" ".join(json.load(sys.stdin)))')
echo "web IPs: $IPS"

{
  echo "- targets:"
  for ip in $IPS; do echo "    - \"$ip\""; done
  echo "  labels:"
  echo "    role: web"
} | rssh mon "sudo tee /etc/prometheus/file_sd/web.yml >/dev/null"
echo "mon: Prometheus file_sd 갱신(자동 반영, 재시작 불필요)"

if [ "$(tf_out lb_mode)" = "vm" ]; then
  {
    echo "upstream seatrush_web {"
    for ip in $IPS; do echo "    server $ip:80 max_fails=2 fail_timeout=10s;"; done
    echo "    keepalive 64;"
    echo "}"
  } | rssh lb "sudo python3 -c '
import re, sys
p = \"/etc/nginx/sites-available/seatrush-lb\"
new = sys.stdin.read().rstrip()
s = open(p).read()
s = re.sub(r\"upstream seatrush_web \\{.*?\\n\\}\", lambda m: new, s, count=1, flags=re.S)
open(p, \"w\").write(s)
' && sudo nginx -t && sudo systemctl reload nginx"
  echo "lb: Nginx upstream 갱신"
fi

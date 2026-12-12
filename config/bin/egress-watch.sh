#!/bin/bash
# 비정상 외부 통신 감시(S4). 15초마다 systemd 타이머로 실행된다.
#  1) 허용 목록(/etc/seatrush/egress-allow.txt) 밖으로 나가는 TCP 연결 수(연결 시도 SYN-SENT 포함)
#  2) ufw 가 막은 아웃바운드 패킷 누적 수(S4 개선 후 outgoing deny 를 켰을 때 의미가 생긴다)
# 결과는 node_exporter textfile 수집기로 Prometheus 에 들어간다.
set -euo pipefail

ALLOW=/etc/seatrush/egress-allow.txt
OUT_DIR=/var/lib/prometheus/node-exporter
STATE_DIR=/var/lib/seatrush
mkdir -p "$OUT_DIR" "$STATE_DIR"

blocked_now=$(journalctl -k --since "-16s" --no-pager -q 2>/dev/null | grep -c 'UFW BLOCK.*IN= OUT=' || true)
prev=$(cat "$STATE_DIR/ufw-blocked-out.total" 2>/dev/null || echo 0)
total=$((prev + blocked_now))
echo "$total" > "$STATE_DIR/ufw-blocked-out.total"

conns=$(ss -Htn state established state syn-sent 2>/dev/null || true)
# 이 VM 이 듣고 있는 포트. 로컬 포트가 여기에 있으면 "들어온" 연결(SSH·Grafana 접속 등)이라 감시 대상이 아니다
listen=$(ss -Htln 2>/dev/null | awk '{print $4}' | sed 's/.*://' | sort -u | tr '\n' ' ' || true)

LISTEN="$listen" CONNS="$conns" python3 - "$ALLOW" "$total" > "$OUT_DIR/seatrush_egress.prom.tmp" <<'PY'
import ipaddress, os, sys
allow_file, blocked_total = sys.argv[1], sys.argv[2]
allow = []
try:
    for line in open(allow_file):
        line = line.strip()
        if line:
            try:
                allow.append(ipaddress.ip_network(line, strict=False))
            except ValueError:
                pass
except FileNotFoundError:
    pass
conns = os.environ.get("CONNS", "")
listen = set(os.environ.get("LISTEN", "").split())
seen = {}
for line in conns.splitlines():
    parts = line.split()
    if len(parts) < 4:
        continue
    # 마지막 열이 상대 주소다(상태를 둘 이상 고르면 ss 가 State 열을 앞에 붙인다)
    peer = parts[-1]
    local_port = parts[-2].rpartition(":")[2]
    if local_port in listen:
        continue  # 들어온 연결(예: VPN 10.0.0.10 → mon:22). 나가는 연결만 센다
    host, _, port = peer.rpartition(":")
    host = host.strip("[]")
    if host.startswith("::ffff:"):
        host = host[7:]
    try:
        ip = ipaddress.ip_address(host)
    except ValueError:
        continue
    if ip.is_loopback or ip.is_link_local or ip.is_multicast:
        continue
    if any(ip in net for net in allow):
        continue
    key = f"{ip}:{port}"
    seen[key] = seen.get(key, 0) + 1
print("# HELP seatrush_egress_unexpected_connections TCP connections to destinations outside the egress allowlist")
print("# TYPE seatrush_egress_unexpected_connections gauge")
print(f"seatrush_egress_unexpected_connections {sum(seen.values())}")
print("# HELP seatrush_egress_unexpected_dest Unexpected destination currently connected (1 per dest)")
print("# TYPE seatrush_egress_unexpected_dest gauge")
for key, n in sorted(seen.items())[:20]:
    print(f'seatrush_egress_unexpected_dest{{dest="{key}"}} {n}')
print("# HELP seatrush_ufw_blocked_outbound_total Outbound packets blocked by ufw (cumulative)")
print("# TYPE seatrush_ufw_blocked_outbound_total counter")
print(f"seatrush_ufw_blocked_outbound_total {blocked_total}")
PY
mv "$OUT_DIR/seatrush_egress.prom.tmp" "$OUT_DIR/seatrush_egress.prom"

#!/usr/bin/env bash
# S4 후속 조치: 차단 로그에서 발견한 Grafana 의 외부 통신(사용 통계·업데이트 확인)을 끈다.
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/../../scripts/lib.sh"
require_ssh_conf

rssh mon 'grep -q GF_ANALYTICS_REPORTING_ENABLED /etc/seatrush/grafana.env || printf "GF_ANALYTICS_REPORTING_ENABLED=false\nGF_ANALYTICS_CHECK_FOR_UPDATES=false\nGF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES=false\nGF_NEWS_NEWS_FEED_ENABLED=false\n" | sudo tee -a /etc/seatrush/grafana.env >/dev/null; sudo systemctl restart grafana-server; sleep 3; systemctl is-active grafana-server'
echo "Grafana 외부 통신 끔 $(utc_now)"

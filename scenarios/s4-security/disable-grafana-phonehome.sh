#!/usr/bin/env bash
# S4 후속 조치: 차단 로그에서 발견한 Grafana 의 외부 통신(grafana.com:443)을 끈다.
#  1차: 사용 통계·업데이트 확인  2차: 플러그인 백그라운드 설치기(10초 주기 접속)
# Grafana 는 /etc/default/grafana-server 만 읽는다(설치 때 grafana.env 를 이 파일에 복사).
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/../../scripts/lib.sh"
require_ssh_conf

rssh mon 'f=/etc/default/grafana-server
for kv in GF_ANALYTICS_REPORTING_ENABLED=false GF_ANALYTICS_CHECK_FOR_UPDATES=false GF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES=false GF_NEWS_NEWS_FEED_ENABLED=false GF_PLUGINS_PREINSTALL_DISABLED=true GF_PLUGINS_PREINSTALL_AUTO_UPDATE=false; do
  sudo grep -q "^${kv%%=*}=" "$f" || echo "$kv" | sudo tee -a "$f" >/dev/null
done
sudo systemctl restart grafana-server; sleep 5; systemctl is-active grafana-server
echo "적용된 항목: $(sudo grep -cE "^GF_(ANALYTICS|NEWS|PLUGINS_PREINSTALL)" "$f")/6"'
echo "Grafana 외부 통신 끔 $(utc_now)"

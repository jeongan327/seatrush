#!/usr/bin/env bash
# S1 개선을 떠 있는 mon 에 반영한다(코드 변경은 커밋으로 남기고, mon 은 다시 만들지 않는다:
# 다시 만들면 지표 기록과 백업이 사라진다).
#   - 수집·평가 주기 15s → 5s, 수집 제한 시간 3s
#   - InstanceDown 대기 30s → 10s (저장소의 config/prometheus/rules.yml)
set -euo pipefail
# shellcheck source=scripts/lib.sh
. "$(dirname "$0")/../../scripts/lib.sh"
require_ssh_conf

grep -q 'scrape_interval: 5s' "$ROOT/config/prometheus/prometheus.yml.tftpl" || { echo "먼저 S1 개선 패치를 저장소에 적용한다" >&2; exit 1; }
scp -q -F "$SSH_CONF" "$ROOT/config/prometheus/rules.yml" mon:/tmp/seatrush-rules.yml
rssh mon "sudo install -m 644 /tmp/seatrush-rules.yml /etc/prometheus/rules/seatrush.yml \
  && sudo sed -i 's/^  scrape_interval: 15s/  scrape_interval: 5s\n  scrape_timeout: 3s/; s/^  evaluation_interval: 15s/  evaluation_interval: 5s/' /etc/prometheus/prometheus.yml \
  && promtool check config /etc/prometheus/prometheus.yml >/dev/null \
  && sudo systemctl restart prometheus && sleep 3 && systemctl is-active prometheus \
  && grep -A3 '^global' /etc/prometheus/prometheus.yml"
echo "S1 개선 반영 완료 $(utc_now)"

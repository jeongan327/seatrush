#!/usr/bin/env bash
# 공통 함수. 다른 스크립트가 source 한다.
# 전제: 저장소 루트에서 실행, VPN 연결, terraform apply 완료, ~/.ssh/seatrush.conf 생성 완료.

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TF_DIR="$ROOT/terraform"
SSH_CONF="${SSH_CONF:-$HOME/.ssh/seatrush.conf}"
PY=$(command -v python3 || command -v python || true)

tf_out() {
  terraform -chdir="$TF_DIR" output -raw "$1"
}

tf_out_json() {
  terraform -chdir="$TF_DIR" output -json "$1"
}

service_url() {
  if [ -n "${BASE_URL:-}" ]; then echo "$BASE_URL"; else echo "http://$(tf_out service_ip)"; fi
}

rssh() {
  ssh -F "$SSH_CONF" -o ConnectTimeout=10 "$@"
}

# web 별칭 목록(web-1 web-2 ...)
web_hosts() {
  tf_out_json web_names | "$PY" -c 'import json,sys; print(" ".join(json.load(sys.stdin)))'
}

json_get() {
  # 사용: echo "$json" | json_get 'd["events"][0]["id"]'
  "$PY" -c "import json,sys; d=json.load(sys.stdin); print($1)"
}

utc_now() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

pass() { printf '  [PASS] %s\n' "$*"; }
fail() { printf '  [FAIL] %s\n' "$*"; FAILED=$((${FAILED:-0} + 1)); }

require_ssh_conf() {
  if [ ! -f "$SSH_CONF" ]; then
    echo "SSH 설정이 없다. 먼저: terraform -chdir=terraform output -raw ssh_config > ~/.ssh/seatrush.conf" >&2
    exit 1
  fi
}

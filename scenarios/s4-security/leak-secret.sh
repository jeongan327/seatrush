#!/usr/bin/env bash
# S4 1부: 가짜 비밀키를 만들어 커밋한다(실습 브랜치 전용).
# 키 값은 저장소에 글자로 들어 있지 않고 실행할 때 만든다. 그래야 평소 gitleaks 검사가 깨끗하다.
set -euo pipefail
cd "$(dirname "$0")/../.."

branch=$(git rev-parse --abbrev-ref HEAD)
if [ "$branch" = "main" ] || [ "$branch" = "master" ]; then
  echo "main 에서는 실행하지 않는다. 먼저: git switch -c s4-leak-drill" >&2
  exit 1
fi

rand() { LC_ALL=C tr -dc "$1" </dev/urandom | head -c "$2"; }
AKID="AKIA$(rand 'A-Z2-7' 16)"
SECRET="$(rand 'A-Za-z0-9' 40)"

mkdir -p leak-drill
cat > leak-drill/settings.py <<EOF
# S4 실습용 가짜 키(실제 계정 아님). 이 파일은 실습 브랜치에만 존재한다.
AWS_ACCESS_KEY_ID = "$AKID"
AWS_SECRET_ACCESS_KEY = "$SECRET"
EOF

git add -f leak-drill/settings.py   # .gitignore 대상이라 -f 로 강제 추가(실습 브랜치 한정)
git commit -m "S4 drill: add fake credentials (intentional leak for detection test)"
echo "커밋 완료. 이제 git push -u origin $branch 후 Actions 의 gitleaks 실패를 확인한다."

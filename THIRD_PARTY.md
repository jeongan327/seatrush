# 사용한 오픈소스: 이름 · 버전 · 라이선스 · 출처

이 저장소에는 다른 프로젝트의 소스 코드를 복사해 넣지 않았다. 아래 오픈소스는 패키지·도구로 설치해 **수정 없이** 사용했다.

## 1. 앱 의존성 (Python, `app/requirements*.txt` 에 버전 고정)

| 이름 | 버전 | 라이선스 | 출처 | 용도 |
| --- | --- | --- | --- | --- |
| Flask | 3.0.3 | BSD-3-Clause | https://github.com/pallets/flask | 웹 앱 |
| SQLAlchemy | 2.0.36 | MIT | https://github.com/sqlalchemy/sqlalchemy | DB 접근 |
| PyMySQL | 1.1.1 | MIT | https://github.com/PyMySQL/PyMySQL | MariaDB 드라이버 |
| redis-py | 5.2.1 | MIT | https://github.com/redis/redis-py | Redis 클라이언트 |
| prometheus-client | 0.21.1 | Apache-2.0 | https://github.com/prometheus/client_python | 앱 지표 |
| gunicorn | 23.0.0 | MIT | https://github.com/benoitc/gunicorn | WSGI 서버 |
| pytest | 8.3.4 | MIT | https://github.com/pytest-dev/pytest | 테스트(개발용) |
| fakeredis | 2.26.2 | BSD-3-Clause | https://github.com/cunla/fakeredis-py | 테스트(개발용) |

## 2. 서버 소프트웨어 (VM 에 설치)

Ubuntu 24.04(noble) 공식 저장소 패키지는 배포 시점의 버전이 설치된다. 아래 버전은 noble 기준이며,
실제로 설치된 정확한 버전은 맨 아래 **6절(실측 설치 버전)** 에 VM 에서 조회한 그대로 붙였다.

| 이름 | 버전 | 라이선스 | 출처 | 용도 |
| --- | --- | --- | --- | --- |
| Ubuntu Server | 24.04 LTS | 패키지별(주로 GPL 계열) | https://ubuntu.com | VM OS |
| Nginx | 1.24.0 (noble) | BSD-2-Clause | https://nginx.org | 리버스 프록시·LB |
| Redis | 7.0.15 (noble) | BSD-3-Clause | https://github.com/redis/redis | 캐시 |
| MariaDB Server | 10.11.x (noble) | GPL-2.0 | https://mariadb.org | DB |
| Prometheus | 2.45.x (noble) | Apache-2.0 | https://github.com/prometheus/prometheus | 지표 수집 |
| Alertmanager | 0.26.x (noble) | Apache-2.0 | https://github.com/prometheus/alertmanager | 알림 |
| blackbox_exporter | 0.24.x (noble) | Apache-2.0 | https://github.com/prometheus/blackbox_exporter | 외부 관점 점검 |
| node_exporter | 1.7.x (noble) | Apache-2.0 | https://github.com/prometheus/node_exporter | VM 지표 |
| mysqld_exporter | noble 패키지 | Apache-2.0 | https://github.com/prometheus/mysqld_exporter | DB 지표 |
| nginx-prometheus-exporter | noble 패키지 | Apache-2.0 | https://github.com/nginxinc/nginx-prometheus-exporter | Nginx 지표 |
| redis_exporter | noble 패키지 | MIT | https://github.com/oliver006/redis_exporter | Redis 지표 |
| Grafana OSS | 13.4.0 (apt.grafana.com, 실측) | AGPL-3.0 | https://github.com/grafana/grafana | 대시보드 |
| k6 | v0.54.0 | AGPL-3.0 | https://github.com/grafana/k6 | 부하 테스트 |
| ufw | noble 패키지 | GPL-3.0 | https://launchpad.net/ufw | 호스트 방화벽 |

## 3. IaC · DevSecOps 도구

| 이름 | 버전 | 라이선스 | 출처 | 용도 |
| --- | --- | --- | --- | --- |
| Terraform | 1.9.8(CI) / 로컬 1.x | BUSL-1.1 | https://github.com/hashicorp/terraform | IaC |
| terraform-provider-cloudstack | ~> 0.5.0 | MPL-2.0 | https://github.com/cloudstack/terraform-provider-cloudstack | CloudStack 리소스 |
| terraform-provider-random | ~> 3.6 | MPL-2.0 | https://github.com/hashicorp/terraform-provider-random | 비밀번호 생성 |
| TFLint | v0.53.0 | MPL-2.0 | https://github.com/terraform-linters/tflint | Terraform 린트 |
| Conftest | v0.56.0 | Apache-2.0 | https://github.com/open-policy-agent/conftest | OPA 정책 검사 |
| Trivy | latest(Docker 이미지) | Apache-2.0 | https://github.com/aquasecurity/trivy | 설정·취약점·비밀값 검사 |
| Checkov | 최신(pip) | Apache-2.0 | https://github.com/bridgecrewio/checkov | IaC 보안 검사 |
| gitleaks | v8.21.2 | MIT | https://github.com/gitleaks/gitleaks | 비밀키 탐지 |
| ShellCheck | ubuntu-latest 패키지 | GPL-3.0 | https://github.com/koalaman/shellcheck | 셸 스크립트 검사 |
| Prometheus(promtool) | v2.54.1 (Docker) | Apache-2.0 | https://github.com/prometheus/prometheus | 규칙 문법 검사 |

## 4. 조건이 있는 라이선스 검토

| 라이선스 | 해당 | 조건 | 이 프로젝트의 사용 방식 | 결론 |
| --- | --- | --- | --- | --- |
| GPL-2.0 / GPL-3.0 | MariaDB, ufw, ShellCheck | 수정본을 **배포**할 때 소스 공개 | 수정 없이 설치해 실행만 한다. 앱은 MIT 드라이버(PyMySQL)로 네트워크 접속하며 GPL 코드와 링크하지 않는다 | 의무 발생 없음 |
| AGPL-3.0 | Grafana, k6 | 수정본을 **네트워크로 서비스**할 때 소스 공개 | 수정 없이 사용, 내부 모니터링·시험용 | 의무 발생 없음 |
| BUSL-1.1 | Terraform | Terraform 과 경쟁하는 상용 제품 제공 금지 | 수업 과제에서 IaC 도구로 사용 | 허용 범위 |

## 5. 버전 확인(배포 후 실제 값으로 2절 갱신)

```bash
for h in mon web-1 cache db; do
  echo "== $h"
  ssh -F ~/.ssh/seatrush.conf "$h" "dpkg-query -W -f='\${Package} \${Version}\n' \
    nginx redis-server mariadb-server prometheus prometheus-alertmanager prometheus-blackbox-exporter \
    prometheus-node-exporter prometheus-mysqld-exporter prometheus-nginx-exporter prometheus-redis-exporter \
    grafana ufw 2>/dev/null"
done
ssh -F ~/.ssh/seatrush.conf mon 'k6 version'
```

## 6. 실측 설치 버전 (2026-12-12, 각 VM 에서 dpkg-query 로 조회)

```
== mon
grafana 13.4.0
mariadb-server 
prometheus 2.45.3+ds-2ubuntu0.3
prometheus-alertmanager 0.26.0+ds-1ubuntu0.3
prometheus-blackbox-exporter 0.24.0-2ubuntu0.3
prometheus-node-exporter 1.7.0-1ubuntu0.3
ufw 0.36.2-6
== web-1
nginx 1.24.0-2ubuntu7.21
prometheus-nginx-exporter 1.1.0-1ubuntu0.3
prometheus-node-exporter 1.7.0-1ubuntu0.3
ufw 0.36.2-6
== cache
prometheus-node-exporter 1.7.0-1ubuntu0.3
prometheus-redis-exporter 1.54.0-1ubuntu0.24.04.3
redis-server 5:7.0.15-1ubuntu0.24.04.6
ufw 0.36.2-6
== db
mariadb-server 1:10.11.14-0ubuntu0.24.04.1
prometheus-mysqld-exporter 0.15.0-2ubuntu0.24.04.3
prometheus-node-exporter 1.7.0-1ubuntu0.3
ufw 0.36.2-6
== mon (k6)
k6 v0.54.0 (commit/baba871c8a, go1.23.1, linux/amd64)
```

## 6. 실측 설치 버전 (2026-12-12, 각 VM 에서 dpkg-query 로 조회)

```
== mon
grafana 13.4.0
mariadb-server 
prometheus 2.45.3+ds-2ubuntu0.3
prometheus-alertmanager 0.26.0+ds-1ubuntu0.3
prometheus-blackbox-exporter 0.24.0-2ubuntu0.3
prometheus-node-exporter 1.7.0-1ubuntu0.3
ufw 0.36.2-6
== web-1
nginx 1.24.0-2ubuntu7.21
prometheus-nginx-exporter 1.1.0-1ubuntu0.3
prometheus-node-exporter 1.7.0-1ubuntu0.3
ufw 0.36.2-6
== cache
prometheus-node-exporter 1.7.0-1ubuntu0.3
prometheus-redis-exporter 1.54.0-1ubuntu0.24.04.3
redis-server 5:7.0.15-1ubuntu0.24.04.6
ufw 0.36.2-6
== db
mariadb-server 1:10.11.14-0ubuntu0.24.04.1
prometheus-mysqld-exporter 0.15.0-2ubuntu0.24.04.3
prometheus-node-exporter 1.7.0-1ubuntu0.3
ufw 0.36.2-6
== mon (k6)
k6 v0.54.0 (commit/baba871c8a, go1.23.1, linux/amd64)
```

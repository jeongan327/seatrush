# SeatRush: 선착순 행사 신청 서비스

저장소: https://github.com/jeongan327/seatrush · 홍정안(32214938)

학교 행사(축제, 특강, 해커톤) 좌석을 선착순으로 신청받는 서비스다. 신청이 열리는 순간 요청이 몰리는 것이 특징이라
**성능·확장성 → 가용성 → 비용 효율 → 보안·규제** 순서로 설계했다.

## 제출물 안내

| 위치 | 내용 |
| --- | --- |
| `docs/REPORT.pdf`, `docs/REPORT.md` | 최종 보고서(같은 내용, PDF 와 Markdown) |
| `evidence/` | 측정 결과(텍스트)와 캡처(png). 보고서의 모든 수치·사진의 근거 |
| `scenarios/` | S1(장애)·S4(보안) 절차와 포스트모템 |
| `terraform/`, `app/`, `config/`, `scripts/`, `tests/` | 코드 전체(인프라·앱·설정·운영 스크립트·부하 시험) |
| `ai-log.md`, `CLAUDE.md` | AI 활용 기록과 AI 작업 지침 |
| `THIRD_PARTY.md` | 사용한 오픈소스의 이름·버전·라이선스·출처 |

비밀값(tfvars, tfstate, 키 파일)은 저장소와 제출물에 포함하지 않았다(.gitignore, gitleaks 로 확인).

## 구조

```
                 사용자(VPN 10.8.0.0/24)
                        │ :80
              ┌─────────▼─────────┐   서비스 공인 IP
              │ VR LB (lb_mode=vr) │   또는 Nginx LB VM (lb_mode=vm, .8)
              └───┬──────┬──────┬─┘
            web-1 .17  web-2 .18  (web-3 .19)    Nginx + gunicorn(Flask)
              │   읽기: Redis 캐시(TTL 5s, 서킷 브레이커)
              │   쓰기: MariaDB 원자적 UPDATE(정원 초과 0)
        ┌─────┴──────┐
   cache .6 (Redis)   db .7 (MariaDB, 데이터 디스크 분리)
                         ▲ 15분마다 백업
   mon .5: Prometheus · Alertmanager · Grafana · blackbox · k6 · 백업 저장 · SSH bastion(:2201)
                        관리 공인 IP(Source NAT) :2201 ssh, :3000 Grafana (VPN 대역만)
   격리 네트워크 192.168.10.0/24
```

## 폴더

| 경로 | 내용 |
| --- | --- |
| `terraform/` | 인프라 전체(네트워크, LB, VM 모듈, cloud-init, 방화벽, OPA 정책) |
| `app/` | Flask 앱과 단위 테스트 |
| `config/` | Nginx, Redis, MariaDB, Prometheus, Grafana, systemd, 운영 스크립트 |
| `tests/load/` | k6 부하(steps, spike), 페일오버 측정(probe.sh) |
| `scripts/` | 스모크 테스트, 롤링 배포, 캐시 전환, DR 연습, 타임라인 기록 |
| `scenarios/` | S1 장애, S4 보안 시나리오와 포스트모템 |
| `.github/workflows/iac-check.yml` | fmt, validate, tflint, conftest, trivy, checkov, gitleaks, pytest |
| `docs/REPORT.md` | 최종 보고서 |
| `evidence/` | 측정 결과·캡처 |

## 빠른 시작

```bash
ssh-keygen -t ed25519 -f ~/.ssh/seatrush -C seatrush
cp terraform/terraform.tfvars.example terraform/terraform.tfvars   # 값 채우기(커밋 금지)
# VPN 연결 후
terraform -chdir=terraform init
terraform -chdir=terraform plan -out tf.plan
terraform -chdir=terraform apply tf.plan
terraform -chdir=terraform output -raw ssh_config > ~/.ssh/seatrush.conf
./scripts/smoke.sh
```

끝나면 반드시 `terraform -chdir=terraform destroy`.

## 주요 수치 (2026-12-12 실측, 근거는 evidence/, 상세는 docs/REPORT.md)

| 항목 | 목표 | 결과 |
| --- | --- | --- |
| 읽기 p95 (300명 동시, 약 280 req/s) | < 300ms | **12.9ms** (실패 0%) |
| 캐시 효과 | DB 부하 감소 | DB 쿼리 **73% 감소**(325 → 89/s), 히트율 98% |
| 동시 신청 300명 → 80석 | 정원 초과 0 | 성공 80 · 매진 220 · **초과 0** |
| web 1대 Nginx 중지 60초 | 실패 최소화 | 실패 **0건** |
| 롤링 배포 | 무중단 | 실패 **0건** |
| web VM 정지(S1) | 1분 안에 감지 | 감지 49초 → **18초**(개선 후) |
| DB 소실 복구(DR) | RPO 15분 / RTO 30분 | RPO 5초(설계상 최대 15분) / **RTO 2분 43초** |
| 비밀키 커밋·유출 시도(S4) | 탐지·차단 | push 즉시 차단, 유출 시도 **차단 12건 · 성공 0** |

## 측정 방법 메모

- 부하 테스트는 PC(VPN)에서 실행한다: `k6 run -e BASE_URL=http://<service_ip> tests/load/steps.js`.
  mon 내부에서 서비스 공인 IP 로는 되돌아 나갈 수 없다(가상 라우터 hairpin 미지원).
- VPN 은 PC 에 10.8.0.x 를 주지만 Solid Cloud 에는 10.0.0.10 으로 도착한다. 관리 포트 허용 대역(`admin_cidr`)은 10.0.0.10/32.
- 계정 한도: vCPU 8 · 메모리 16GB · 스토리지 120GB(실제 병목). 템플릿 최소 루트 디스크 20GB.

## 보안 원칙

API 키·비밀번호·tfvars·tfstate·키 파일은 저장소에 없다(.gitignore + gitleaks). 시나리오의 키는 실행 때 만든 가짜,
유출 목적지는 예약 주소 203.0.113.10 이다. AI 도구 사용 규칙은 [CLAUDE.md](CLAUDE.md), 기록은 [ai-log.md](ai-log.md).

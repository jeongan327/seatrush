# SeatRush 최종 보고서

> `{{ }}` 는 아직 채우지 않은 칸이다(S4·캡처·비용·개인 정보). 모든 수치의 근거 파일은 `evidence/` 경로로 적었다.

- 이름·학번: {{이름 · 32214938}}
- 저장소: {{GitHub URL}}
- 제출일: {{LMS 마감일}}

## 1. 서비스와 요구사항

학교 행사(축제·특강·해커톤) 좌석을 선착순으로 받는 서비스. 신청이 열리는 순간 짧고 큰 트래픽이 몰리고,
정원을 넘겨 받으면 공정성 문제가 생긴다.

| 우선순위 | 품질 속성 | 이유 | 수치 목표 |
| --- | --- | --- | --- |
| 1 | 성능·확장성 | 오픈 순간 동시 접속 폭증 | 300명 동시 접속에서 읽기 p95 < 300ms, 쓰기 p95 < 800ms, 에러율 < 1% |
| 2 | 가용성 | 신청 기간에 멈추면 공정성 문제 | SLO 99.9%, web 1대 장애에도 서비스 지속, RPO 15분 / RTO 30분 |
| 3 | 비용 효율 | 계정 자원 한도 고정 | 한도 안에서 VM 최소화, 캐시로 DB 부하 절감 |
| 4 | 보안·규제 | 학번만 다룸(해시 저장) | 관리 포트 VPN 한정, 저장소 비밀값 0건, 외부 유출 탐지·차단 |

규모 가정: 행사 5개, 정원 합계 1,040석, 오픈 직후 300명 동시 접속(읽기 90% · 쓰기 10%).

## 2. 아키텍처

(README 구성도 + Grafana 대시보드 캡처 {{evidence/...}})

| 결정 | 선택 | 대안 | 근거·트레이드오프 |
| --- | --- | --- | --- |
| 부하 분산 | 가상 라우터 LB (`lb_mode=vr`) | Nginx LB VM | VM·디스크 절약. **실측: web-1 Nginx 60초 중지 중 실패 0건 / 259건** (evidence/measure/lbcheck-summary.txt) → vr 유지 |
| 읽기 가속 | Redis cache-aside, TTL 5초 | 캐시 없음 | 잔여석 표시가 최대 5초 늦음 ↔ **DB 쿼리 68% 감소**(4장) |
| 정원 보장 | `UPDATE ... WHERE reserved < capacity` + UNIQUE(행사, 학번) | 분산 락·큐 | 락 서버 없이 DB 한 문장으로 원자성. 같은 행 경합 시 지연 증가(spike p95 1.02s) |
| 캐시 장애 | 서킷 브레이커 5초 | 매 요청 재시도 | Redis 정지 중 실패 0건(S1) |
| web 배치 | 기본 배치 | host anti-affinity | 코드는 있으나 학생 계정에 affinity API 권한이 없어 사용 불가 → 한계 |
| DB 가용성 | 단일 DB + 15분 백업(mon 보관) | 복제(primary/replica) | 디스크 한도. RPO 15분 수용, DR 연습으로 RTO 실측(5장) |
| 관리 접근 | mon 이 bastion, 관리 IP :2201·:3000 | VM 별 포트포워딩 | 공개 포트 2개만. 허용 출발지는 VPN NAT 주소 10.0.0.10/32 |

**계정 자원 한도(콘솔 대시보드 실측):** vCPU 8 · 메모리 16GB · VM 8 · **Primary storage 120GB** · 볼륨 8.
사용량: VM 5대(Small 1 vCPU/2GB) = 5 vCPU / 10GB, 스토리지 루트 20GB × 5 + DB 데이터 10GB = **110GB**.
실제 병목은 CPU·메모리가 아니라 스토리지였다(템플릿 최소 루트 20GB → VM 1대 추가 불가, 7장 S1).

**SPOF:** DB(단일, 백업으로 보완), 가상 라우터(플랫폼 관리), mon(관측·백업 보관. 서비스 경로에는 없음).

## 3. IaC 와 DevSecOps

- Terraform 하나로 네트워크·공인 IP·방화벽·포트포워딩·LB 규칙·VM 5대·데이터 디스크를 만들고, cloud-init 이 각 VM 을 무인 구성한다.
  재현: `terraform init → plan -out tf.plan → apply tf.plan` 후 `./scripts/smoke.sh` 7개 PASS(evidence/measure/smoke.txt).
- CI(`.github/workflows/iac-check.yml`, push 마다): fmt · validate · tflint · conftest(OPA) · trivy · checkov · gitleaks · pytest · shellcheck · promtool.
- OPA 정책(terraform/policy): R1 관리 포트 0.0.0.0/0 금지, R2 오퍼링 Small/Medium, R3 이름 `sr-` 접두사, R4 디스크 상한, R5 Egress 전체 프로토콜 금지.
  `plan-bad.json` 은 거부, `plan-good.json` 은 통과(CI 로그 {{evidence/devsecops/...}}).
- **CI 가 실제로 잡은 문제:** user_data 순환 의존(validate), 포맷(fmt), 모듈 버전 선언 누락(tflint). 상세는 10장.

## 4. 성능 측정

조건: k6 v0.54.0, PC(WSL) → VPN → 서비스 공인 IP → LB → web 2대. 50 → 150 → 300명 단계 부하 5분, 각 사용자는 요청 사이 약 1초 대기.
(mon 내부에서 공인 IP 로 부하를 주면 가상 라우터가 되돌림을 지원하지 않아 100% 실패 → evidence/measure/k6-fail-hairpin-from-mon.txt)

| 지표 | 캐시 on | 캐시 off | 비교 |
| --- | --- | --- | --- |
| 요청 수 / 처리량 | 43,650 / 145.2 req/s | 43,833 / 145.6 req/s | 같음(사용자 수가 결정) |
| 실패율 | 0% | 0% | - |
| 읽기 중앙값 / 평균 | **11.75ms** / 14.11ms | 14.59ms / 15.88ms | on 이 20% / 11% 빠름 |
| 읽기 p95 / p99 | 22.01ms / 68.43ms | 22.21ms / 33.81ms | p95 같음, p99 는 on 이 높음(TTL 만료 순간 몰림 추정) |
| 쓰기 p95 | 38.95ms | 31.81ms | 쓰기는 캐시와 무관 |
| **DB 초당 쿼리** | **100.8** | 319.0 | **68% 감소** |
| DB CPU | 5.9% | 8.5% | 31% 감소 |
| 캐시 히트율 | 88.1% | - | - |

근거: evidence/measure/k6-steps-cache-on.txt, k6-steps-cache-off.txt, cache-compare.txt(Prometheus 구간 평균).

**해석.** 이 규모(초당 145건)에서는 DB 가 병목이 아니어서 응답 시간 차이는 작다. 캐시의 효과는 DB 가 받는 쿼리를 1/3 로 줄인 데서 드러난다.
즉 DB 사양을 올리지 않고 읽기 트래픽을 약 3배까지 받을 여유가 생긴다(3순위 비용 효율과 연결). 목표(읽기 p95 < 300ms)는 두 조건 모두 크게 만족했다.

**동시 신청 폭주(spike).** 300명이 약 2초 안에 정원 80석 행사에 동시에 신청.

| 지표 | 결과 |
| --- | --- |
| 성공(201) / 매진(409) / 에러 | **80 / 220 / 0** |
| 정원 초과 | **0건**(카운터 80 = 신청 행 80, 5개 행사 모두 일치) |
| 응답 p50 / p95 | 615ms / 1.02s |

근거: evidence/measure/k6-spike.txt, oversell.txt. 같은 행 하나에 쓰기가 몰려 차례로 잠금을 기다리므로 지연이 커진다.
**정확성을 위해 동시성을 일부 포기한 트레이드오프**이며, 300명 모두 2초 안에 결과를 받았으므로 허용 범위로 판단했다.
(첫 spike 는 앞선 부하로 모든 행사가 이미 매진이라 300건 모두 409 였다 → 좌석 초기화 후 재측정. k6-spike-already-full.txt)

## 5. 가용성

| 실험 | 방법 | 결과 | 근거 |
| --- | --- | --- | --- |
| LB 헬스체크 | web-1 Nginx 60초 중지, 1초 간격 요청 | 실패 **0 / 259**, 가용성 100% | evidence/measure/lbcheck-summary.txt |
| 롤링 배포 | web 한 대씩 앱 교체·재시작 | 실패 **0 / 95**, 중단 0초 | evidence/measure/rolling-summary.txt |
| web VM 정지(S1) | 콘솔에서 web-1 Stop | 실패 3 / 481, 최장 중단 6초 | evidence/scenarios/s1-before-summary.txt |
| DB 소실·복구(DR) | db VM·데이터 디스크 Terraform 교체 → mon 백업 복원 | 아래 표 | evidence/measure/dr-drill-*.log, dr-t1.txt |

**DR 연습(백업 → 소실 → 복원)**

| 항목 | 값 |
| --- | --- |
| 복원한 백업 | 12:45:25 UTC (신청 924행) |
| 사고 T0 / 복원 완료 T1 | 12:45:27 / 12:59:31 UTC |
| **RPO** | 연습 2초(사고 직전 백업) · **설계상 최악 15분**(백업 주기). 백업 이후 신청 2건 유실 확인 |
| **RTO** | **14분 4초**(목표 30분 이내) |
| RTO 구성 | VM·디스크 교체 약 30초 · 새 VM 부팅·MariaDB 설치 약 8~10분 · 잘못된 백업 선택과 원인 파악 약 3분 · 복원 약 1분 |

**DR 연습에서 찾은 설계 결함.** 새 DB 가 빈 상태로 설치되는 동안 15분 자동 백업이 돌아 **빈 DB 를 "최신 백업"으로 저장**했고,
복원 스크립트가 그것을 골라 복원이 실패했다. 개선: 테이블이 없는 DB 는 백업하지 않고 실패로 기록(BackupStale 알림)하도록 고쳤다
(config/bin/seatrush-backup.sh). 같은 사고에서 RTO 는 약 11분으로 줄어든다. 더 줄이려면 대기 복제 DB 가 필요하나 스토리지 한도로 보류.

## 6. 관측(모니터링·알림)

- 수집: Prometheus(mon) ← node · 앱(/metrics) · Nginx · Redis · MariaDB exporter · blackbox(각 web /healthz). 대상 15/15 up.
- SLI: 요청 성공률(앱 5xx 비율), 읽기 p95, blackbox 성공률. SLO 99.9% → 30일 에러 예산 43분.
- 알림: 멀티 윈도 burn rate(1h·5m 14.4배 / 6h·30m 6배), InstanceDown, ServiceDown, RedisDown, MariaDBDown, BackupStale, CacheHitRatioLow, UnexpectedEgress.
- 감지 시간 측정은 화면을 보고 손으로 적지 않고 Prometheus `ALERTS` 기록으로 했다(사람 기록은 30~90초 늦었다, 7장).
- 대시보드 캡처: {{evidence/...}}

## 7. 시나리오

### S1 장애: 신청 중 web 서버 1대 정지 + 캐시(Redis) 정지

- 목표: 서비스 지속(자동 우회), 캐시 장애 시 DB 로 응답, **장애를 1분 안에 알림으로 감지**.
- 주입: web-1 VM 콘솔 Stop → Redis 정지 60초 → 복구.

| 지표 | 1차(개선 전) | 2차(개선 후) | 변화 |
| --- | --- | --- | --- |
| 실패 요청 / 측정 구간 가용성 | 3 / 481 (99.38%) | 3 / 332 (99.10%) | 같음 |
| 최장 중단 | 6초 | 6초 | 같음 |
| Redis 정지 중 실패 | 0 | 0 | 같음(degrade 동작) |
| **장애 → 알림(firing)** | **41초** | **17초** | **59% 단축** |

근거: evidence/scenarios/s1-before-summary.txt, s1-after-summary.txt, s1-alerts-prometheus.txt(ALERTS 기록).

- 원인 분석: 실패 6초는 가상 라우터 LB 가 죽은 web 을 빼기까지의 헬스체크 주기다(학생 계정에서 조정 불가).
  감지 41초 = 수집 주기 15초 + 수집 제한 시간 10초 + 평가 주기 15초 + 알림 대기 30초의 합.
- 개선(설계 변경, evidence/scenarios/s1-improvement.diff): 수집·평가 15초 → 5초, 수집 제한 시간 3초, InstanceDown 대기 30초 → 10초.
  트레이드오프: 수집량 3배(대상 15개라 미미), 10초 대기로 순간 끊김은 여전히 거른다.
- 시도했으나 못 한 개선: **web 3대(N+1)**. `web_count = 3` 적용 시 스토리지 한도 초과(110 + 20 > 120GB)로 실패
  (템플릿 최소 20GB 라 루트 축소도 불가). 이 기록을 근거로 개선안을 감지 단축으로 바꿨다. 실패를 줄이려면 LB VM(Nginx 재시도)이나
  web 추가가 필요하며, 둘 다 스토리지가 필요하다.

포스트모템: `scenarios/s1-outage/postmortem.md`

### S4 보안 사고: 비밀키 커밋 + 외부 유출 시도

| 지표 | 개선 전 | 개선 후 |
| --- | --- | --- |
| 비밀키 탐지 | {{gitleaks CI 실패까지 시간}} | - |
| 외부 연결 시도 성공 | {{}} | {{0}} |
| 알림까지 | {{}} | {{}} |
| 차단 기록(ufw) | 0 | {{}} |

포스트모템: `scenarios/s4-security/postmortem.md`

## 8. 비용과 상용화

{{퍼블릭 클라우드 환산 월 비용, 사용자당 비용, 10배 성장 시 변화}}

- 한도 안에서 VM 5대로 구성: 가상 라우터 LB 사용(LB VM 불필요), mon 에 bastion·백업 보관·모니터링을 통합.
- 캐시로 DB 쿼리 68% 감소 → DB 사양 증설 없이 읽기 여유 약 3배.

## 9. 보안

- 관리 포트(2201 SSH, 3000 Grafana)는 VPN NAT 주소 10.0.0.10/32 만 허용. SSH 키 인증만, 비밀번호·root 로그인 금지, 각 VM ufw 기본 거부.
- 비밀값(DB·Redis·Grafana 비밀번호)은 Terraform random_password 로 생성해 tfstate 에만 존재. 저장소에는 없음(gitleaks CI).
- 외부 통신 감시: 나가는 TCP 연결을 허용 목록과 비교해 UnexpectedEgress 알림(egress-watch, 15초 주기).
- 학번은 SHA-256 해시로만 저장. 한계: 학번 공간이 작아 대입으로 역산 가능 → 실서비스는 비밀 salt 를 쓴 HMAC 이 필요.
- **VPN 출발지 발견:** VPN 은 PC 에 10.8.0.x 를 주지만 Solid Cloud 에는 10.0.0.10 으로 도착했다. 10.8.0.0/24 만 허용해 SSH 가 막혔고,
  mon 의 ufw 차단 로그(`SRC=10.0.0.10`)로 원인을 찾아 허용 대역을 바꿨다.

## 10. AI 협업

- 역할: **설계·검토는 본인, 구현은 AI.** 규칙은 `CLAUDE.md`(사전 지침 v1, 플랫폼 제약을 추가한 v2).
- 확인 방법: CI 결과, `terraform plan` 의 교체·삭제 대상 검토, smoke 테스트, Prometheus 기록·ufw 로그 등 실측.
- 검토에서 찾은 AI 오류 8건(`ai-log.md` 3장). 대표 사례:
  1. 의존 순환 — CI `validate` 실패로 발견, user_data 구조 분리.
  2. 플랫폼 제약 미반영 — 스토리지 한도·템플릿 최소 디스크·VPN NAT 주소·egress 규칙 의미. apply 에러와 로그로 발견.
  3. 운영 결함 — 빈 DB 를 최신 백업으로 저장(DR 연습), 들어온 연결까지 센 유출 감시 오탐.
- 교훈: 일반 지식으로 만든 코드는 실제 플랫폼에서 검증해야 하며, 발견한 제약은 지침(CLAUDE.md v2)에 남겨 다음 작업에 반영했다.

## 11. 한계와 회고

- DB 단일 장애점(복제 미구성), 가상 라우터 LB 의 헬스체크 주기 조정 불가(장애 시 6초 실패), web 3대 불가(스토리지).
- 네트워크 egress 규칙은 목적지 지정이 안 되어 목적지 제한은 호스트 ufw 에 의존.
- 측정은 PC → VPN 경유라 VPN 지연이 포함된다.
- 배운 점: 계획보다 실제 플랫폼의 제약(한도·권한·NAT)이 설계를 더 많이 바꿨다. 그래서 **측정과 연습(DR·장애 주입)을 실제로 해야** 결함이 드러났다.
- 다음에 한다면: {{}}

# SeatRush 최종 보고서

- 이름·학번: 홍정안 · 32214938
- 저장소: https://github.com/jeongan327/seatrush
- 제출일: 2026-12-12
- 측정일: 2026-12-12 (시각은 UTC, KST = UTC + 9)

모든 수치의 근거 파일은 `evidence/` 경로로 적었다.

## 1. 서비스와 요구사항

학교 행사(축제·특강·해커톤 등) 좌석을 선착순으로 받는 서비스다. 신청이 열리는 순간 짧고 큰 트래픽이 몰리고,
정원을 넘겨 받으면 공정성 문제가 생긴다.

| 우선순위 | 품질 속성 | 이유 | 수치 목표 |
| --- | --- | --- | --- |
| 1 | 성능·확장성 | 오픈 순간 동시 접속 폭증 | 300명 동시 접속에서 읽기 p95 < 300ms, 쓰기 p95 < 800ms, 에러율 < 1% |
| 2 | 가용성 | 신청 기간에 멈추면 공정성 문제 | SLO 99.9%, web 1대 장애에도 서비스 지속, 장애 1분 안에 감지, RPO 15분 / RTO 30분 |
| 3 | 비용 효율 | 계정 자원 한도 고정 | 한도 안에서 VM 최소화, 캐시로 DB 부하 절감 |
| 4 | 보안·규제 | 학번만 다룸(해시 저장) | 관리 포트 VPN 한정, 저장소 비밀값 0건, 외부 유출 탐지·차단 |

규모 가정: 행사 5개, 정원 합계 1,040석, 오픈 직후 300명 동시 접속(읽기 90% · 쓰기 10%).

## 2. 아키텍처

![SeatRush 아키텍처](architecture.png)

실선은 서비스 경로(사용자 요청·읽기·쓰기), 점선은 관리 경로(지표 수집·SSH·백업)다. 관리 경로는 서비스 경로와 분리되어
mon 이 멈춰도 신청 서비스는 계속된다.

| 결정 | 선택 | 대안 | 근거·트레이드오프 |
| --- | --- | --- | --- |
| 부하 분산 | 가상 라우터 LB (`lb_mode=vr`) | Nginx LB VM | VM·디스크 절약. **실측: web-1 Nginx 60초 중지 중 실패 0 / 121건** → vr 유지 |
| 읽기 가속 | Redis cache-aside, TTL 5초 | 캐시 없음 | 잔여석 표시가 최대 5초 늦음 ↔ **DB 쿼리 73% 감소**(4장) |
| 정원 보장 | `UPDATE ... WHERE reserved < capacity` + UNIQUE(행사, 학번) | 분산 락·큐 | DB 한 문장으로 원자성. 같은 행 경합 시 지연 증가(spike p95 583ms) |
| 캐시 장애 | 서킷 브레이커 5초 | 매 요청 재시도 | Redis 정지 중 실패 0건(S1) |
| DB 가용성 | 단일 DB + 15분 백업(mon 보관) | 복제(primary/replica) | 스토리지 한도. RPO 15분 수용, DR 연습으로 RTO 실측(5장) |
| 관리 접근 | mon 이 bastion, 관리 IP :2201·:3000 | VM 별 포트포워딩 | 공개 포트 2개만. 허용 출발지는 VPN NAT 주소 10.0.0.10/32 |
| web 배치 | 기본 배치 | host anti-affinity | 학생 계정에 affinity API 권한 없음 → 한계 |

### 네트워크·보안 설계

| VM | 내부 IP | 역할 | 들어오는 통신 허용(ufw) |
| --- | --- | --- | --- |
| 가상 라우터 | 192.168.10.1 | 게이트웨이, LB, 포트포워딩 | 서비스 IP :80 ← 10.0.0.10/32·10.8.0.0/24, 관리 IP :2201·:3000 ← 10.0.0.10/32 |
| mon | .5 | bastion, 관측, 백업 | 22·3000 ← 관리자(VPN NAT)·게이트웨이 |
| cache | .6 | Redis | 6379 ← web 대역, 9121 ← mon |
| db | .7 | MariaDB | 3306 ← web 대역·mon(백업), 9104 ← mon |
| web-1·2 | .17·.18 | Nginx + 앱 | 80 ← LB, 8000 ← web 대역(서로 예비), 9100·9113 ← mon |

- 모든 VM 공통: SSH 는 mon 에서만(22 ← mon), 기본 거부(deny incoming). S4 이후 나가는 통신도 기본 거부 + 허용 목록.
- 나가는 통신(네트워크 계층): tcp 80·443, udp 53·123 만 허용(패키지 설치·DNS·시간 동기화). 규칙은 VM 생성 뒤에 만든다.
- web 대역은 192.168.10.16/28 로 묶어, web 을 늘려도 cache·db 방화벽을 고치지 않게 했다.

**계정 자원 한도(콘솔 대시보드):** vCPU 8 · 메모리 16GB · VM 8 · **스토리지 120GB** · 볼륨 8.
사용량은 5 vCPU / 10GB, 스토리지 루트 20GB × 5 + DB 데이터 10GB = 110GB. 실제 병목은 스토리지였다
(템플릿 최소 루트 20GB → VM 1대 추가 불가, 7장 S1).

**SPOF:** DB(단일, 백업으로 보완), 가상 라우터(플랫폼 관리), mon(관측·백업 보관, 서비스 경로에는 없음).

## 3. IaC 와 DevSecOps

- Terraform 하나로 네트워크·공인 IP·방화벽·포트포워딩·LB 규칙·VM 5대·데이터 디스크를 만들고, cloud-init 이 각 VM 을 무인 구성한다.
  재현 절차: `terraform init → plan -out tf.plan → apply tf.plan` → `./scripts/smoke.sh` 7항목 PASS(evidence/measure/smoke.txt).
- CI(`.github/workflows/iac-check.yml`, push 마다): fmt · validate · tflint · conftest(OPA) · trivy · checkov · gitleaks · pytest · shellcheck · promtool.
  ![CI](../evidence/devsecops/ci-green.png)
  ![Terraform 으로 만든 VM 5대(콘솔)](../evidence/devsecops/console-instances.png)
- OPA 정책(terraform/policy): R1 관리 포트 0.0.0.0/0 금지, R2 오퍼링 Small/Medium, R3 이름 `sr-` 접두사, R4 디스크 상한, R5 Egress 전체 프로토콜 금지.
  CI 에서 `plan-bad.json` 은 거부, `plan-good.json` 은 통과를 매번 확인한다.
- 설계 변경은 모두 커밋으로 남겼다: S1 감지 단축(`s1-improvement.diff`), S4 Grafana 외부 통신 차단(`s4-improvement.diff`).

## 4. 성능 측정

조건: k6 v0.54.0, PC(WSL) → VPN → 서비스 공인 IP → LB → web 2대. 50 → 150 → 300명 단계 부하 5분, 사용자마다 요청 후 약 1초 대기.
mon 내부에서는 공인 IP 로 되돌아 나갈 수 없어(hairpin 미지원) 부하를 PC 에서 준다.

| 지표 | 캐시 on | 캐시 off | 비교 |
| --- | --- | --- | --- |
| 요청 수 / 평균 처리량 | 44,119 / 137.8 req/s | 44,161 / 138.1 req/s | 같음(사용자 수가 결정) |
| 300명 구간 처리량 | 약 280 req/s(web 별 약 140, 균등 분산) | 같음 | Grafana |
| 실패율 | 0% | 0% | - |
| 읽기 중앙값 / 평균 | **10.64ms** / 11.36ms | 12.55ms / 13.82ms | on 이 15% / 18% 빠름 |
| 읽기 p95 / p99 | **12.88ms** / 17.33ms | 15.70ms / 19.70ms | on 이 18% / 12% 빠름 |
| 쓰기 p95 | 21.71ms | 21.72ms | 쓰기는 캐시와 무관 |
| **DB 초당 쿼리**(300명 구간 평균) | **88.5** | 324.9 | **73% 감소** |
| DB CPU | 4.4% | 10.3% | 57% 감소 |
| 캐시 히트율 | 98.4% | - | - |

근거: evidence/measure/k6-steps-cache-on.txt, k6-steps-cache-off.txt, cache-compare.txt(Prometheus 구간 평균).

Grafana 대시보드(같은 9분 길이로 각 측정 하나씩). 캐시 off 에서는 Redis 명령이 0 근처로 떨어지고 MariaDB 질의가 최고 약 650/s,
캐시 on 에서는 Redis 가 약 250/s 를 받고 MariaDB 질의는 최고 약 170/s 다(최고점 기준 약 74% 감소, 구간 평균 73% 와 일치).

| 캐시 on (11:19 ~ 11:28 KST) | 캐시 off (11:28 ~ 11:37 KST) |
| --- | --- |
| ![캐시 on](../evidence/measure/grafana-cache-on.png) | ![캐시 off](../evidence/measure/grafana-cache-off.png) |

**해석.** 두 조건 모두 목표(읽기 p95 < 300ms)를 크게 만족했다. 이 규모(초당 약 280건)에서는 DB 가 병목이 아니어서 응답 시간 차이는
2~3ms 로 작다. 캐시의 효과는 DB 가 받는 쿼리를 약 1/4 로 줄인 데서 드러난다. 즉 DB 사양을 올리지 않고 읽기 트래픽을
3배 이상 받을 여유가 생긴다(3순위 비용 효율과 연결).

**동시 신청 폭주(spike).** 300명이 약 3초 안에 정원 80석 행사에 동시에 신청.

| 지표 | 결과 |
| --- | --- |
| 성공(201) / 매진(409) / 에러 | **80 / 220 / 0** |
| 정원 초과 | **0건**(카운터 80 = 신청 행 80, 5개 행사 모두 일치) |
| 응답 중앙값 / p95 / 최대 | 336ms / 583ms / 614ms |

근거: evidence/measure/k6-spike.txt, oversell.txt. ![spike](../evidence/measure/spike.png)
같은 행 하나에 쓰기가 몰려 차례로 잠금을 기다리므로 평소 쓰기(p95 22ms)보다 느리다. **정확성을 위해 동시성을 일부 포기한
트레이드오프**이며, 300명 모두 1초 안에 결과를 받았으므로 허용 범위로 판단했다.

## 5. 가용성

| 실험 | 방법 | 결과 | 근거 |
| --- | --- | --- | --- |
| LB 헬스체크 | web-1 Nginx 60초 중지, 1초 간격 요청 | 실패 **0 / 121**, 가용성 100% | evidence/measure/lbcheck-summary.txt |
| 롤링 배포 | web 한 대씩 앱 교체·재시작 | 실패 **0 / 46**, 중단 0초 | evidence/measure/rolling-summary.txt |
| web VM 정지 | 콘솔에서 web-1 Stop(S1) | 7장 | evidence/scenarios/ |
| DB 소실·복구(DR) | db VM·데이터 디스크 Terraform 교체 → mon 백업 복원 | 아래 표 | evidence/measure/dr-drill-20261212T024024Z.log |

**DR 연습(백업 → 소실 → 복원)**

| 항목 | 값 |
| --- | --- |
| 백업 시각 / 사고 T0 / 복원 완료 T1 | 02:40:29 / 02:40:34 / 02:43:17 UTC |
| **RPO** | 연습 5초(사고 직전 백업) · **설계상 최악 15분**(백업 주기). 백업 뒤 추가한 신청 2건은 복원되지 않음을 확인 |
| **RTO** | **2분 43초**(목표 30분) |

![DR 결과](../evidence/measure/dr-result.png)

**DR 연습으로 고친 결함.** 사전 연습(12/10)에서는 새 DB 가 설치되는 동안 15분 자동 백업이 **빈 DB 를 "최신 백업"으로 저장**했고,
복원 스크립트가 이를 골라 복원이 실패했다(당시 RTO 14분 4초, 대부분이 원인 파악 시간. 기록: evidence/pre-run-1210/). 테이블이 없는 DB 는 백업하지 않고 실패로
기록하도록 고친 뒤(config/bin/seatrush-backup.sh) 본 측정에서는 한 번에 복원되어 RTO 가 2분 43초로 줄었다.
더 줄이려면 대기 복제 DB 가 필요하나 스토리지 한도로 보류했다.

## 6. 관측(모니터링·알림)

- 수집: Prometheus(mon) ← node · 앱(/metrics) · Nginx · Redis · MariaDB exporter · blackbox(각 web /healthz). 대상 14/14 up.
- SLI: 요청 성공률(앱 5xx 비율), 읽기 p95, blackbox 성공률. SLO 99.9% → 30일 에러 예산 43분.
- 알림: 멀티 윈도 burn rate(1h·5m 14.4배 / 6h·30m 6배), InstanceDown, ServiceDown, RedisDown, MariaDBDown, BackupStale, CacheHitRatioLow, UnexpectedEgress.
- 감지 시간은 화면을 보고 적지 않고 Prometheus `ALERTS` 기록으로 측정했다(화면 기록은 수십 초 늦었다).

## 7. 시나리오

### S1 장애: 신청 중 web 서버 1대 정지 + 캐시(Redis) 정지

- 목표: 서비스 지속(자동 우회), 캐시 장애 시 DB 로 응답, **장애를 1분 안에 알림으로 감지**.
- 주입: web-1 VM 콘솔 Stop → Redis 정지 약 1분 → 복구. 정지 시각은 두 측정 모두 **첫 실패 요청 시각**으로 통일했다(1차는 정지 표시 누락).

| 지표 | 1차(개선 전) | 2차(개선 후) | 변화 |
| --- | --- | --- | --- |
| 첫 실패 → 감지 시작(pending) | 02:46:06 → 02:46:25 (**19초**) | 06:23:04 → 06:23:12 (**8초**) | 수집 주기·제한 시간 단축 |
| 감지 시작 → 알림(firing) | 30초 | 10초 | 알림 대기(`for`) 단축 |
| **장애 → 알림** | **49초** | **18초** | **63% 단축**, 목표(1분) 만족 |
| 정지 직후 최장 중단 | 2.9초 | 9.1초 | LB 헬스체크 주기에 따른 편차(개선 대상 아님) |
| 복귀 중 실패 | 0 | 있음(`502` 5건 포함) | **새로 발견한 문제**(아래) |
| 실패 코드 | `000` 2건 | `000` 7건 · `502` 5건 | - |
| 전체 가용성(측정 구간) | 99.25% (2 / 268) | 97.27% (12 / 439) | - |
| Redis 정지 중 실패 | 0 | 0 | degrade 정상 |

근거: evidence/scenarios/s1-before-summary.txt, s1-after-summary.txt, s1-alerts-before-prometheus.txt, s1-alerts-prometheus.txt.
알림 기록(Grafana Explore, `ALERTS{instance="192.168.10.17:9100"}`, 노랑 = pending, 초록 = firing). 확정 대기가 30초(막대 6개)에서 10초(2개)로 줄었다.

| 개선 전 (11:45 ~ 11:50 KST) | 개선 후 (15:22 ~ 15:28 KST) |
| --- | --- |
| ![S1 알림 기록 개선 전](../evidence/scenarios/s1-alert-before.png) | ![S1 알림 기록 개선 후](../evidence/scenarios/s1-alert-history-after.png) |

![S1 콘솔 정지](../evidence/scenarios/s1-console-stop.png)

- 원인 분석: 정지 직후 실패는 가상 라우터 LB 가 죽은 web 을 빼기까지의 헬스체크 주기다(학생 계정에서 조정 불가).
  감지 49초 = 수집 15초 + 정지된 VM 응답 대기(수집 제한 시간) 10초 + 평가 + 알림 대기 30초.
- 개선(설계 변경, `s1-improvement.diff`): 수집·평가 15초 → 5초, 수집 제한 시간 3초, InstanceDown 대기 30초 → 10초.
  트레이드오프: 수집량 3배(대상 14개라 미미), 10초 대기로 순간 끊김은 여전히 거른다.
- **새로 발견한 문제:** 2차에서 web-1 이 돌아올 때 Nginx 는 켜졌지만 앱(gunicorn)이 준비되기 전에 LB 가 다시 투입해 `502` 가 났다.
  다음 개선: Nginx 를 앱 준비 후 시작(systemd 의존성)하거나, LB 헬스체크를 앱까지 확인하는 `/healthz` 로 바꾼다.
- 시도했으나 못 한 개선: **web 3대(N+1)**. 사전 시험(12/10)에서 `web_count = 3` 이 스토리지 한도 초과(110 + 20 > 120GB)로 실패했다.

포스트모템: `scenarios/s1-outage/postmortem.md`

### S4 보안 사고: 비밀키 커밋 + 외부 유출 시도

(가짜 키는 실행 때 생성, 유출 목적지는 문서용 예약 주소 203.0.113.10)

| 단계 | 결과 | 근거 |
| --- | --- | --- |
| 비밀키 커밋·push | **GitHub Push Protection 이 push 순간 거부**(GH013). 원격에 한 번도 올라가지 않음 | evidence/devsecops/s4-push.txt |
| 2중 확인 | 로컬 gitleaks(CI 와 같은 설정)도 같은 커밋을 탐지 | evidence/devsecops/s4-gitleaks-local.txt |
| 유출 시도(개선 전) | 2분간 30회, **모두 밖으로 나감**. 시작 07:30:31 → 감지 07:30:59 → **알림 07:31:29(58초)** | s4-exfil-before.txt, s4-alerts-prometheus.txt |
| 차단 적용 | 모든 VM ufw 기본 outgoing deny + 허용 목록(내부망·DNS·NTP·패키지 미러). 서비스 정상(smoke ALL PASS) | s4-harden.txt, s4-smoke-after-harden.txt |
| 유출 시도(개선 후) | 1분간 15회, **ufw 차단 기록 12건, 성공 0**. 알림은 계속 동작(07:37:54) | s4-exfil-after.txt, s4-ufw-block.txt |

![S4 알림](../evidence/scenarios/s4-alert.png)

**차단 후 드러난 "몰랐던 외부 통신"과 조치 검증.**

| 시각(UTC) | 내용 | 결과 |
| --- | --- | --- |
| 07:33 | 차단 적용 직후 mon 에서 grafana.com(34.120.177.193:443) 차단 7건 발견 | s4-blocked-unknown.txt |
| 07:36 | 1차 조치: Grafana 사용 통계·업데이트 확인 끔 | 재확인 **13건 / 12분** → 효과 없음 |
| 07:54 | Grafana 로그에서 플러그인 백그라운드 설치기(10초 주기) 특정 → 2차 조치 | 재확인 **7건 / 3분** → 효과 없음 |
| 08:0x | 원인: 조치를 Grafana 가 읽지 않는 파일에 적용함. 실제 설정 파일(`/etc/default/grafana-server`)에 적용 | 재확인 **0건 / 3분** → 해결 |

조치 → 재측정을 반복하지 않았다면 두 번 모두 "고쳤다"고 착각했을 것이다. 차단 전에도 UnexpectedEgress 가 mon 에서
**10분 간격**(06:43, 06:53, … 07:33)으로 울렸는데, 이것이 Grafana 의 주기적 외부 접속이었다.

포스트모템: `scenarios/s4-security/postmortem.md`

## 8. 차별점, 비용, 상용화

**차별점**
- **정원 초과 0 을 DB 한 문장으로 보장:** 별도 락 서버·큐 없이 `UPDATE ... WHERE reserved < capacity` 로 원자성을 확보했고,
  300명 동시 신청에서 성공 80 · 매진 220 · 초과 0 으로 실측 검증했다.
- **설계 결정을 실측으로 내림:** LB 방식(실패 0건 시험 후 VM 없이 가상 라우터 LB), 캐시 효과(DB 쿼리 73% 감소),
  감지 시간(49초 → 18초)을 모두 측정값으로 판단했다.
- **측정 → 개선 → 재측정의 반복:** DR 연습으로 백업 설계 결함을 찾아 고쳐 RTO 를 2분 43초로 확인했고,
  보안 조치는 차단 건수를 다시 측정해 효과 없는 조치를 걸러낸 뒤 0건이 될 때까지 검증했다.
- **보안을 코드로 강제:** OPA 정책(관리 포트 공개 금지 등), CI 비밀키 검사, 기본 차단 방화벽.


퍼블릭 클라우드(AWS 서울 리전, 온디맨드) 환산 추정. VM 은 1 vCPU / 2GB 에 가장 가까운 t3.small($0.026/시간, 월 약 $19)로 본다.

| 항목 | 수량 | 월 비용(추정) |
| --- | --- | --- |
| VM(t3.small) | 5대 | 약 $95 |
| 블록 스토리지(gp3 수준) | 110GB | 약 $9~10 |
| 로드밸런서(가상 라우터 LB 대체: 관리형 LB) | 1개 | 약 $20 |
| 공인 IPv4 | 2개 | 약 $7 |
| **합계** | | **약 $130 / 월** |

- 사용자당: 학기 중 월 1만 명이 쓴다고 보면 1인당 약 $0.013.
- 절감 여지: cache·mon 은 t3.micro(절반 가격)로 충분, 1년 약정(Savings Plan) 시 약 30% 절감, 신청 기간에만 web 을 늘리는 일정 기반 확장.
- **10배 성장(동시 3,000명):** 처리량에 맞춰 web 을 약 6대로 늘리고 DB 를 한 단계 키우며 복제본 1대를 추가 → 월 약 $250~300 추정.
  캐시가 DB 쿼리를 73% 줄였기 때문에 DB 비용은 트래픽보다 느리게 늘어난다.
- 한계: 학교 플랫폼에서 측정한 수치를 그대로 옮긴 추정이다. 실제 요금은 리전·데이터 전송량에 따라 달라진다.

**규모가 커질 때의 위험 요소**

| 위험 | 이유 | 대응 |
| --- | --- | --- |
| 인기 행사 한 줄(row)에 쓰기 집중 | spike 에서 같은 행 잠금 대기로 p95 583ms(평소 22ms). 동시 3,000명이면 대기가 길어져 시간 초과 가능 | 대기열(입장 순번) 도입, 좌석을 구역별 행으로 나눠 잠금 분산 |
| DB 단일 장애점 | DB 가 멈추면 신청 불가. 복구는 백업 복원(RTO 약 3분, RPO 최대 15분) | 대기 복제 DB, 백업 주기 단축 |
| 캐시 TTL 5초 | 트래픽이 커질수록 "남은 좌석" 표시와 실제의 차이로 매진 409 비율 증가 | 신청 결과는 항상 DB 기준(현재도 그렇다), 매진 시 캐시 즉시 무효화 |
| 외부 통신 허용 목록 | 패키지 미러 IP 가 바뀌면 설치·배포 실패 | 사내 미러/프록시만 허용 |


## 9. 보안

- 관리 포트(2201 SSH, 3000 Grafana)는 VPN NAT 주소 10.0.0.10/32 만 허용. SSH 키 인증만, 비밀번호·root 로그인 금지, 각 VM ufw 기본 거부.
- 비밀값(DB·Redis·Grafana 비밀번호)은 Terraform random_password 로 생성해 tfstate 에만 존재. 저장소에는 없음(gitleaks CI, GitHub Push Protection).
- 외부 통신 감시: 나가는 TCP 연결을 허용 목록과 비교해 UnexpectedEgress 알림(egress-watch, 15초 주기). S4 이후 기본 outgoing deny.
- 학번은 SHA-256 해시로만 저장. 한계: 학번 공간이 작아 대입으로 역산 가능 → 실서비스는 비밀 salt 를 쓴 HMAC 이 필요.
- **VPN 출발지 발견:** VPN 은 PC 에 10.8.0.x 를 주지만 Solid Cloud 에는 10.0.0.10 으로 도착했다. 10.8.0.0/24 만 허용해 SSH 가 막혔고,
  mon 의 ufw 차단 로그(`SRC=10.0.0.10`)로 원인을 찾아 허용 대역을 바꿨다.

## 10. AI 협업

- 역할: **설계·검토는 본인, 구현은 AI.** 규칙은 `CLAUDE.md`(사전 지침 v1, 플랫폼 제약을 추가한 v2).
- 확인 방법: CI 결과, `terraform plan` 의 교체·삭제 대상 검토, smoke 테스트, Prometheus 기록·ufw 로그 등 실측.
- 검토에서 찾은 AI 오류 6건(`ai-log.md` 3장). 대표 사례:
  1. 의존 순환: CI `validate` 실패로 발견, user_data 구조 분리.
  2. 측정 환경 착오: 내부에서 공인 IP 로 부하를 줘 100% 실패 → 원인 추적 후 PC(VPN)에서 측정.
  3. 운영 결함: 빈 DB 를 최신 백업으로 저장(DR 연습), 들어온 연결까지 센 유출 감시 오탐.
  4. 조치 스크립트 오류: 아무 출력 없이 종료되던 키 생성, Grafana 가 읽지 않는 파일에 적용한 설정. 둘 다 결과 재확인으로 발견.
- 교훈: 일반 지식으로 만든 코드는 실제 플랫폼에서 검증해야 하며, 조치는 재측정으로 확인해야 한다. 발견한 제약은 지침(CLAUDE.md v2)에 남겨 이후 작업에 반영했다.

## 11. 한계와 회고

- DB 단일 장애점(복제 미구성), 가상 라우터 LB 헬스체크 주기 조정 불가(장애 시 수 초 실패), web 3대 불가(스토리지 120GB).
- 복귀 중 502(앱 준비 전 투입)는 발견만 하고 고치지 못했다.
- 네트워크 egress 규칙은 목적지 지정이 안 되어 목적지 제한은 호스트 ufw 에 의존한다.
- 측정은 PC → VPN 경유라 VPN 지연이 포함된다.
- 배운 점: 계획보다 실제 플랫폼의 제약(한도·권한·NAT)이 설계를 더 많이 바꿨다. **측정과 연습(DR·장애 주입)을 실제로 해야** 결함이 드러났고,
  고친 뒤에도 **다시 측정해야** 고쳐졌는지 알 수 있었다(S4 Grafana 3차 조치).
- 다음에 한다면: 앱 준비 상태를 LB 헬스체크에 연결하고, 스토리지 예산을 먼저 계산해 web 3대 + DB 복제본을 넣을 수 있는 구성(데이터 디스크 통합 등)부터 설계하겠다.

## 부록 A. 재현 절차

저장소만 있으면 같은 환경을 다시 만들고 같은 측정을 반복할 수 있다. 명령은 저장소 루트에서 실행한다.

| 단계 | 명령 | 확인 |
| --- | --- | --- |
| 1. 준비 | `cp terraform/terraform.tfvars.example terraform/terraform.tfvars` 후 API 키·SSH 공개키 입력(커밋 금지) | `git status` 에 tfvars 없음 |
| 2. 배포 | `terraform -chdir=terraform init` → `plan -out tf.plan` → `apply tf.plan` | Apply complete |
| 3. 접속 설정 | `terraform -chdir=terraform output -raw ssh_config > ~/.ssh/seatrush.conf` | `ssh -F ~/.ssh/seatrush.conf mon` |
| 4. 동작 확인 | `./scripts/smoke.sh` | 7항목 PASS |
| 5. 성능 | `k6 run -e BASE_URL=http://<서비스 IP> tests/load/steps.js`(캐시 on/off: `./scripts/set-cache.sh off·on`), `tests/load/spike.js` + `./scripts/check-oversell.sh` | 4장 표 |
| 6. 가용성 | `./tests/load/probe.sh` + web Nginx 중지, `./scripts/deploy-rolling.sh`, `./scripts/dr-drill.sh` | 5장 표 |
| 7. 시나리오 | `scenarios/s1-outage/README.md`, `scenarios/s4-security/README.md` 순서대로 | 7장 표 |
| 8. 정리 | `terraform -chdir=terraform destroy` | 콘솔에 자원 없음 |

## 부록 B. 주장별 근거 파일

| 주장 | 근거 파일(evidence/) |
| --- | --- |
| 배포 후 7항목 정상 | measure/smoke.txt, measure/smoke-after-dr.txt |
| CI 10종 검사 통과 | devsecops/ci-green.png |
| 읽기 p95·처리량·실패율 | measure/k6-steps-cache-on.txt, k6-steps-cache-off.txt |
| DB 쿼리 73% 감소·히트율 | measure/cache-compare.txt, grafana-cache-on.png, grafana-cache-off.png |
| 정원 초과 0 (80/220/0) | measure/k6-spike.txt, oversell.txt, spike.png |
| LB 무중단·롤링 배포 무중단 | measure/lbcheck-summary.txt, rolling-summary.txt |
| RPO·RTO | measure/dr-drill-20261212T024024Z.log, dr-result.png, pre-run-1210/(사전 연습) |
| S1 감지 49초 → 18초 | scenarios/s1-alerts-before-prometheus.txt, s1-alerts-prometheus.txt, s1-alert-before.png, s1-alert-history-after.png |
| S1 실패·복귀 중 502 | scenarios/s1-before-summary.txt, s1-after-summary.txt |
| S4 비밀키 차단 | devsecops/s4-push.txt, s4-gitleaks-local.txt |
| S4 유출 탐지·차단 | scenarios/s4-exfil-before.txt, s4-exfil-after.txt, s4-ufw-block.txt, s4-alerts-prometheus.txt, s4-alert.png |
| S4 Grafana 조치 검증 | scenarios/s4-blocked-unknown.txt, s4-grafana-after-fix.txt, s4-grafana-after-fix2.txt, s4-grafana-after-fix3.txt, s4-improvement.diff |
| 오픈소스 버전 | ../THIRD_PARTY.md (6절 실측 설치 버전) |

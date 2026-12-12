# S1. 장애 시나리오: web 1대 정지 + 캐시(Redis) 정지

## 상황

신청 오픈 직후 트래픽이 몰린 상태에서 다음 두 가지가 연달아 일어난다.

1. web-1 VM 이 멈춘다(호스트 문제 가정).
2. 이어서 Redis 가 멈춘다(메모리 문제 가정).

## 목표(SLO)

| 항목 | 목표 |
| --- | --- |
| 가용성 | 99.9% (장애 구간에서도 실패 요청 비율 0.1% 이하가 목표) |
| 복구 | web 1대가 빠져도 서비스는 계속된다(자동 우회). 캐시가 죽어도 DB 로 응답한다(degrade) |
| 탐지 | InstanceDown 알림이 1분 안에 뜬다(Prometheus ALERTS 기록 기준) |

## 준비

```bash
# 터미널 A: 1초 간격 요청 기록(실패 시각·담당 web 이 CSV 로 남는다)
./tests/load/probe.sh > evidence/scenarios/s1-before.csv

# 터미널 B: 부하(선택). mon 에서 k6 로 배경 부하를 준다
k6 run -e BASE_URL=http://$(terraform -chdir=terraform output -raw service_ip) tests/load/steps.js   # PC(VPN)에서. mon 에서는 공인 IP 되돌림 불가
```

## 주입(1차 측정: web_count = 2)

```bash
export TIMELINE=evidence/scenarios/s1-before-timeline.csv
./scripts/mark.sh start "측정 시작"

# 1) web-1 정지. Solid Cloud 콘솔 > Instances > sr-web-1-... > Stop 을 누른 순간 아래를 실행한다.
./scripts/mark.sh web1-stop "web-1 VM Stop"

# Grafana 에서 InstanceDown 알림이 Firing 으로 바뀌면
./scripts/mark.sh alert-instance "InstanceDown firing"

# 2) Redis 정지
ssh -F ~/.ssh/seatrush.conf cache 'sudo systemctl stop redis-server'
./scripts/mark.sh redis-stop "redis stop"
curl -si http://$(terraform -chdir=terraform output -raw service_ip)/api/events | grep -i x-cache   # SKIPPED 또는 ERROR → DB 로 응답

# 3) 복구
ssh -F ~/.ssh/seatrush.conf cache 'sudo systemctl start redis-server'
./scripts/mark.sh redis-start "redis start"
# 콘솔에서 web-1 Start
./scripts/mark.sh web1-start "web-1 VM Start"
./scripts/mark.sh end "측정 종료"   # 터미널 A 는 Ctrl+C
```

## 결과 정리

```bash
python3 scripts/summarize_probe.py evidence/scenarios/s1-before.csv evidence/scenarios/s1-before-timeline.csv \
  | tee evidence/scenarios/s1-before-summary.txt
```

캡처할 것: Grafana 대시보드(요청 수·에러율·인스턴스별 요청), Alertmanager/Grafana 알림 화면, summary 출력.

## 개선 (실제 적용)

1차 측정 결과: 실패 2건·최장 2.9초(LB 헬스체크 주기, 조정 불가), Redis 정지 중 실패 0건, **장애 → 알림 49초**.
가장 큰 약점인 감지 시간을 줄였다.

| 항목 | 전 | 후 |
| --- | --- | --- |
| 수집·평가 주기 | 15s | 5s |
| 수집 제한 시간 | 10s(기본) | 3s |
| InstanceDown 대기(for) | 30s | 10s |

변경: `config/prometheus/prometheus.yml.tftpl`, `config/prometheus/rules.yml` (diff: evidence/scenarios/s1-improvement.diff).
떠 있는 mon 에는 `./scenarios/s1-outage/apply-improvement.sh` 로 반영한다(mon 을 다시 만들면 지표·백업 기록이 사라지므로).

시도했으나 실패한 개선: `web_count = 3`(N+1). 스토리지 한도 120GB 초과(110 + 20GB)로 apply 실패.
템플릿 최소 루트가 20GB 라 디스크를 줄일 수도 없었다.

## 재측정

같은 절차를 `s1-after` 이름으로 반복했다. 감지 시각은 화면 기록 대신 Prometheus 기록에서 뽑는다.

```bash
ssh -F ~/.ssh/seatrush.conf -fN -L 9090:localhost:9090 mon
curl -s -G localhost:9090/api/v1/query_range --data-urlencode 'query=ALERTS{alertname="InstanceDown"}' \
  --data-urlencode 'start=<측정 시작 UTC>' --data-urlencode 'end=<측정 끝 UTC>' --data-urlencode 'step=5s'
pkill -f "9090:localhost:9090"
```

| 지표 | 1차(개선 전) | 2차(개선 후) |
| --- | --- | --- |
| 장애 → 알림 | **49초** | **18초** |
| 실패 요청 / 가용성 | 2 / 268 (99.25%) | 12 / 439 (97.27%, 복귀 중 502 포함) |
| 최장 중단 | 2.9초 | 9.1초 |
| Redis 정지 중 실패 | 0 | 0 |

포스트모템은 [postmortem.md](postmortem.md).

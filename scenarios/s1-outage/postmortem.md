# 포스트모템: S1 web 서버 정지 + 캐시 정지

> 비난 없는(blameless) 형식. 사람이 아니라 시스템과 절차를 고친다. 시각은 UTC(KST = UTC + 9).

## 요약

- 일시: 2026-12-10 13:10 ~ 13:19 UTC(1차), 13:54 ~ 14:00 UTC(2차, 개선 후)
- 영향: 1차 실패 요청 3건 / 481건(99.38%), 최장 중단 6초. Redis 정지 중 실패 0건.
- 탐지: InstanceDown 알림, 첫 실패 후 **41초**(1차) → **17초**(2차)
- 복구: 자동. LB 가 web-1 을 빼고 web-2 가 전체 요청 처리. Redis 정지 중에는 서킷 브레이커로 DB 직접 조회.

## 타임라인 (1차, Prometheus ALERTS·probe 기록)

| 시각(UTC) | 사건 | 근거 |
| --- | --- | --- |
| 13:10:16 | 1초 간격 요청 기록 시작 | s1-before.csv |
| 13:11:2x | 콘솔에서 web-1 Stop | 콘솔 이벤트(수동 기록 13:11:47 은 입력 지연) |
| 13:11:29 | 첫 실패 요청(연결 시간 초과) | s1-before-summary.txt |
| 13:11:39 | 마지막 실패 뒤 첫 성공 → 이후 web-2 가 전부 처리 | s1-before-summary.txt |
| 13:11:40 | InstanceDown pending | s1-alerts-prometheus.txt |
| 13:12:10 | **InstanceDown firing**(장애 후 41초) | s1-alerts-prometheus.txt |
| 13:12:53 ~ 13:14:13 | Redis 정지·재시작. 실패 0건 | s1-before-timeline.csv |
| 13:16:02 | web-1 Start | s1-before-timeline.csv |
| 13:22 ~ 13:24 | (개선 시도) web 3대 apply → 스토리지 한도 초과로 실패, web 1·2 교체 중 알림 | apply 에러 로그 |
| 13:5x | 개선 적용(수집 5초·대기 10초) | s1-improvement.diff |
| 13:54:48 | 2차 첫 실패 | s1-after-summary.txt |
| 13:55:05 | **InstanceDown firing**(장애 후 17초) | s1-alerts-prometheus.txt |

## 원인

- 직접 원인: web VM 정지(가정: 호스트 장애).
- 실패가 생긴 이유: 가상 라우터 LB 가 정지된 web 을 목록에서 빼기까지 몇 초 동안 그 web 으로 요청을 보냄(헬스체크 주기, 학생 계정에서 조정 불가).
- 감지가 늦은 이유: 수집 15초 + 정지된 VM 응답 대기(수집 제한 시간) 10초 + 평가 15초 + 알림 대기 30초.

## 잘 된 점 / 아쉬운 점

- 잘 됨: web 1대가 빠져도 6초 안에 자동 우회. 캐시가 죽어도 실패 0건(서킷 브레이커).
- 아쉬움: 감지 41초. 사람이 Grafana 화면을 보고 적은 시각은 실제보다 30~90초 늦었다 → 측정은 시스템 기록(ALERTS)으로 해야 한다.
- 아쉬움: web 3대(N+1)는 스토리지 한도로 불가. 용량 계획에서 CPU·메모리만 보고 스토리지를 놓쳤다.

## 개선 조치와 효과

| 조치 | before | after |
| --- | --- | --- |
| 수집·평가 15s → 5s, 수집 제한 3s, InstanceDown 대기 30s → 10s | 감지 41초 | **감지 17초** |
| (시도) web_count 2 → 3 | - | 스토리지 한도 초과로 실패 |

남은 과제: 실패 6초를 없애려면 실패 시 다른 web 으로 재시도하는 LB(Nginx `proxy_next_upstream`, `lb_mode = "vm"`)나
web 추가가 필요하다. 둘 다 스토리지 20GB 가 더 필요하다.

## 증거

- evidence/scenarios/s1-before*.{csv,txt}, s1-after*.{csv,txt}, s1-alerts-prometheus.txt, s1-improvement.diff
- Grafana·알림 캡처 {{evidence/scenarios/...png}}

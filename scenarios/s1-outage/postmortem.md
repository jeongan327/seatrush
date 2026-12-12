# 포스트모템: S1 web 서버 정지 + 캐시 정지

> 비난 없는(blameless) 형식. 사람이 아니라 시스템과 절차를 고친다. 시각은 UTC(KST = UTC + 9), 2026-12-12.

## 요약

- 1차(개선 전) 02:45 ~ 02:51, 2차(개선 후) 06:20 ~ 06:28
- 영향: 1차 실패 2 / 268건(99.25%), 최장 중단 2.9초 · 2차 실패 12 / 439건(97.27%), 최장 중단 9.1초
- Redis 정지 중 실패: 두 번 모두 0건
- 탐지: InstanceDown, 첫 실패 후 **49초(1차) → 18초(2차)**
- 복구: 자동. LB 가 web-1 을 빼고 web-2 가 처리. Redis 정지 중에는 서킷 브레이커로 DB 직접 조회

## 타임라인

| 시각 | 사건 | 근거 |
| --- | --- | --- |
| 02:46:06 | (1차) 첫 실패 요청 — web-1 정지 시점으로 사용(정지 표시 누락) | s1-before-summary.txt |
| 02:46:25 | InstanceDown pending | s1-alerts-before-prometheus.txt |
| 02:46:55 | **InstanceDown firing(49초)** | 같음 |
| 02:47:25 ~ 02:48:34 | Redis 정지·재시작, 실패 0 | s1-before-timeline.csv |
| 02:49:18 | web-1 Start | 같음 |
| 02:5x | 개선 커밋·적용(수집 5초, 제한 3초, 대기 10초) | s1-improvement.diff |
| 06:23:04 | (2차) 첫 실패 요청 | s1-after-summary.txt |
| 06:23:12 | InstanceDown pending | s1-alerts-prometheus.txt |
| 06:23:22 | **InstanceDown firing(18초)** | 같음 |
| 06:24:29 ~ 06:25:34 | Redis 정지·재시작, 실패 0 | s1-after-timeline.csv |
| 06:25:27 ~ 06:27:07 | web-1 복귀 중 실패(`502` 포함) | s1-after-summary.txt |

## 원인

- 직접 원인: web VM 정지(가정: 호스트 장애).
- 정지 직후 실패: 가상 라우터 LB 가 정지된 web 을 목록에서 빼기까지 그 web 으로 요청을 보냄(헬스체크 주기, 조정 불가).
- 감지가 늦은 이유: 수집 15초 + 정지된 VM 응답 대기(수집 제한 시간) 10초 + 평가 + 알림 대기 30초.
- 복귀 중 `502`: web-1 이 다시 켜질 때 Nginx 가 앱(gunicorn)보다 먼저 준비되어, LB 가 앱 준비 전에 다시 투입함.

## 잘 된 점 / 아쉬운 점

- 잘 됨: web 1대가 빠져도 수 초 안에 자동 우회. 캐시가 죽어도 실패 0건.
- 아쉬움: 1차 측정에서 정지 시각 표시를 놓쳤다 → 첫 실패 시각으로 통일해 비교했다.
- 아쉬움: 화면을 보고 적은 알림 시각은 실제보다 늦었다 → Prometheus `ALERTS` 기록을 근거로 썼다.
- 새 발견: 복귀 단계에서도 실패가 날 수 있다(앱 준비 전 투입).

## 개선 조치와 효과

| 조치 | before | after |
| --- | --- | --- |
| 수집·평가 15s → 5s, 수집 제한 3s | 감지 시작 19초 | 8초 |
| InstanceDown 대기 30s → 10s | 확정까지 30초 | 10초 |
| **합계** | **장애 → 알림 49초** | **18초** |

남은 과제
1. 복귀 중 502: Nginx 를 앱 준비 후 시작(systemd `After=`/`Requires=`)하거나, LB 헬스체크를 앱까지 확인하는 `/healthz` 로.
2. 정지 직후 실패: 실패한 요청을 다른 web 으로 재시도하는 LB(Nginx `proxy_next_upstream`) 또는 web 추가 — 둘 다 스토리지 20GB 가 더 필요.

## 증거

- evidence/scenarios/s1-before*.{csv,txt}, s1-after*.{csv,txt}, s1-alerts-*.txt, s1-improvement.diff
- 캡처: evidence/scenarios/s1-alert-before.png · s1-alert-history-after.png(알림 기록 그래프, 전후), s1-console-stop.png

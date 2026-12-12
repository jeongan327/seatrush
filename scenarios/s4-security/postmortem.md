# 포스트모템: S4 비밀키 노출 + 외부 유출 시도

> 실습용 가짜 키(실행 때 생성)와 문서용 예약 주소(203.0.113.10)만 사용했다. 시각은 UTC, 2026-12-12.

## 요약

- 비밀키: push 순간 GitHub Push Protection 이 거부(GH013) → 원격 노출 0. 로컬 gitleaks 도 같은 커밋 탐지.
- 유출 시도(개선 전): 30회 모두 밖으로 나감. 시작 후 **58초**에 UnexpectedEgress 알림.
- 개선: 모든 VM ufw 기본 outgoing deny + 허용 목록. 개선 후 15회 시도 → **차단 기록 12건, 성공 0**, 알림은 계속 동작.
- 부수 발견: 차단 로그에서 Grafana 의 grafana.com 접속 발견 → 3번의 조치 끝에 0건.

## 타임라인

| 시각 | 사건 | 근거 |
| --- | --- | --- |
| 07:17:01 | 가짜 키 커밋 push → **즉시 거부**(GH013 Push cannot contain secrets) | devsecops/s4-push.txt |
| 07:21 | 로컬 gitleaks 로 같은 커밋 확인, 실습 브랜치 삭제 | devsecops/s4-gitleaks-local.txt |
| 07:30:31 | 유출 시도 시작(web-1 → 203.0.113.10:443, 2분) | s4-exfil-before.txt |
| 07:30:59 | UnexpectedEgress pending(web-1) | s4-alerts-prometheus.txt |
| 07:31:29 | **UnexpectedEgress firing(58초)** | 같음 |
| 07:33:42 | 차단 적용(ufw outgoing deny), smoke ALL PASS | s4-harden.txt, s4-smoke-after-harden.txt |
| 07:33 ~ | mon → grafana.com:443 차단 7건 발견 | s4-blocked-unknown.txt |
| 07:36:47 | 1차 조치(Grafana 사용 통계·업데이트 확인 끔) | s4-improvement.diff |
| 07:37:01 | 유출 시도(개선 후, 1분) → 차단 12건, 성공 0, 알림 07:37:54 | s4-exfil-after.txt, s4-ufw-block.txt |
| 07:39 ~ 07:51 | 재확인: grafana.com 차단 13건 → 1차 조치 효과 없음 | s4-grafana-after-fix.txt |
| 07:54:13 | 2차 조치(플러그인 백그라운드 설치기 끔, Grafana 로그로 특정) | 같은 diff |
| 07:54 ~ 07:57 | 재확인: 7건 → 효과 없음 | s4-grafana-after-fix2.txt |
| 08:0x | 원인: 설정을 Grafana 가 읽지 않는 파일에 적용함 → 실제 파일에 적용(3차) | disable-grafana-phonehome.sh |
| +3분 | 재확인: **0건**, 설치기 로그 0 | s4-grafana-after-fix3.txt |

## 원인

- 비밀키: 비밀값을 코드에 넣는 실수(가정). 실제라면 키 즉시 폐기·교체 → 사용 기록 확인 → 이력에서 제거가 먼저다.
- 유출이 나갈 수 있었던 이유: VM 의 나가는 통신이 넓게 열려 있었다(네트워크 egress 는 포트 단위라 443 은 어디로든 허용).
- Grafana 외부 통신: 기본 설정이 사용 통계·업데이트 확인·플러그인 사전 설치를 위해 주기적으로 grafana.com 에 접속.
  차단 전에도 mon 의 UnexpectedEgress 가 10분 간격으로 울렸던 원인.

## 잘 된 점 / 아쉬운 점

- 잘 됨: 비밀키는 저장소에 들어가기 전에 막혔다(GitHub + 로컬 gitleaks 2중).
- 잘 됨: 차단 후에도 탐지는 유지되어 "시도"를 계속 알 수 있다.
- 아쉬움: 감지 58초는 egress-watch 15초 주기 + 알림 대기 30초 때문. 유출은 수 초면 끝나므로 감지보다 **기본 차단**이 핵심이다.
- 아쉬움: 1·2차 조치는 효과가 없었다. **조치 후 재측정**을 하지 않았다면 고쳤다고 착각했을 것.

## 개선 조치

| 조치 | 계층 | 효과 |
| --- | --- | --- |
| GitHub Push Protection + gitleaks(CI) + .gitignore | 코드 | push 단계에서 차단 |
| ufw 기본 outgoing deny + 허용 목록 | 호스트 | 허용 목록 밖 연결 차단·기록(12건) |
| UnexpectedEgress 알림(들어온 연결 제외) | 관측 | 시도 자체를 탐지 |
| Grafana 외부 통신 끔(설정 파일 경로 바로잡음) | 호스트 | 불필요한 외부 접속 0 |

남은 과제: 패키지 미러 IP 허용은 IP 가 바뀌면 깨진다 → 실서비스는 사내 미러/프록시만 허용.

## 증거

- evidence/devsecops/s4-push.txt, s4-gitleaks-local.txt
- evidence/scenarios/s4-*.txt, s4-timeline.csv, s4-improvement.diff
- 캡처: evidence/scenarios/s4-alert.png

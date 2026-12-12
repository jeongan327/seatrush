# 증거 폴더

캡처·측정 파일은 여기에 모으고 보고서(docs/REPORT.md)에서 상대 경로로 참조한다.
**캡처에 공인 IP 외의 비밀값(API 키, 비밀번호, Grafana 관리자 비밀번호 등)이 보이면 안 된다.**

| 폴더 | 넣을 것 |
| --- | --- |
| `devsecops/` | Actions 성공 화면, conftest 거부(plan-bad) 로그, tflint/trivy/checkov 결과, gitleaks 결과 |
| `measure/` | smoke 결과, k6 요약(캐시 on/off), check-oversell 결과, 페일오버 probe CSV·요약, DR 결과, timeline.csv |
| `scenarios/` | S1·S4 before/after CSV·요약·타임라인, Grafana·알림 캡처 |

파일 이름 예: `measure/k6-steps-cache-on.txt`, `measure/k6-steps-cache-off.txt`, `scenarios/s1-before-summary.txt`.

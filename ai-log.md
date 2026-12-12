# AI 활용 기록

## 1. 맡긴 일과 범위

설계와 검토는 본인이 하고, 구현은 AI(Claude)에게 맡겼다. 작업 규칙은 [CLAUDE.md](CLAUDE.md).

| 영역 | 본인(설계) | AI(구현) | 본인(검토·검증) |
| --- | --- | --- | --- |
| 서비스·요구사항 | 선착순 신청 서비스, 우선순위(성능 → 가용성 → 비용 → 보안), SLO·수치 목표 | - | - |
| 아키텍처 | VM 5대 구성, IP 계획, 캐시 전략(cache-aside·TTL 5초), 정원 보장 방식(원자적 UPDATE), 관리 경계(bastion·VPN 한정) | - | 구성도와 코드 대조 |
| IaC | 모듈 구조, 네트워크·방화벽 규칙 목록 | Terraform 코드, cloud-init 템플릿 | 코드 리뷰, `plan` 의 생성·삭제 대상 확인 후 apply |
| 앱·설정 | API 목록과 동작(중복 409·매진 409) | Flask 앱·테스트, Nginx·Redis·MariaDB 설정 | pytest, smoke 테스트 |
| 관측 | SLI·알림 목록, 감지 목표 | Prometheus·Grafana·알림 규칙 | 대상 up 확인, 알림 발생 기록 확인 |
| DevSecOps | 검사 항목, OPA 규칙 5개 | GitHub Actions, Rego 정책 | CI 결과 확인, 나쁜 plan 이 거부되는지 확인 |
| 측정·시나리오 | 측정 방법, S1·S4 주입 절차, 개선안 선택 | 측정·주입 스크립트 | 직접 실행, 결과 해석, 이상값 원인 추적 |

## 2. 확인 방법

- **정적:** CI(fmt·validate·tflint·conftest·trivy·checkov·gitleaks·pytest·shellcheck·promtool) 결과를 커밋마다 확인.
- **plan 검토:** apply 전에 `terraform show -no-color tf.plan` 으로 교체·삭제 대상이 의도한 것뿐인지 확인. 의도 밖의 destroy 가 있으면 apply 하지 않음.
- **동작 검증:** smoke 테스트 7항목, Prometheus 대상·알림 기록(`ALERTS`), ufw 로그, 콘솔 대시보드(자원 한도).
- **문서 대조:** 과제 안내문 요구사항과 산출물 비교.

## 3. AI 가 틀린 사례 (검토에서 발견 → 수정)

| # | AI 가 만든 것 | 문제 | 발견한 검토 단계 | 수정 |
| --- | --- | --- | --- | --- |
| 1 | VM 별 user_data 를 하나의 local 로 생성 | web → user_data → mon 설정 → 서비스 IP → web 의존 순환 | CI `terraform validate` 실패 확인 | mon 의 user_data 를 별도 local 로 분리 |
| 2 | 부하 테스트를 mon(내부)에서 실행하도록 구성 | 내부 → 공인 IP 되돌림 불가로 100% 시간 초과 | 부하 결과 이상(실패 100%) 원인 추적 | PC(VPN)에서 실행, 같은 이유로 실패하던 점검(blackbox-lb) 제거 |
| 3 | 15분 자동 백업 | DB 교체 중 빈 DB 를 "최신 백업"으로 저장 → 복원 실패 | DR 연습 결과 검증(복원 후 행 수 0) | 테이블 없는 DB 는 백업하지 않고 실패로 기록 |
| 4 | 외부 유출 감시(egress-watch) | 들어온 연결(VPN → SSH)까지 세어 알림 오탐 | 평상시에 떠 있는 알림을 보고 대상 확인 | 이 VM 이 듣는 포트로 들어온 연결은 제외 |
| 5 | 가짜 키 생성 스크립트(S4) | `tr \| head` 가 pipefail 에서 SIGPIPE 로 실패해 **아무 출력 없이 종료**, 커밋이 생기지 않음 | 실행 후 `git log` 로 커밋 확인, CI 가 의외로 통과한 이유 추적 | python `secrets` 로 키 생성 |
| 6 | Grafana 외부 통신 차단 조치(S4) | 설정을 Grafana 가 읽지 않는 파일(`grafana.env`)에 추가 → 두 번 재시작해도 효과 없음 | 조치 후 ufw 차단 건수 재측정(13건 → 7건), Grafana 로그와 설치 스크립트 대조 | 실제 설정 파일(`/etc/default/grafana-server`)에 적용 → 0건 |

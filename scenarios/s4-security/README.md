# S4. 보안 시나리오: 비밀키 커밋 + 외부로 데이터 유출 시도

> 실제 키·실제 공격 도구·남의 시스템은 쓰지 않는다. 키는 실행할 때 만든 가짜이고,
> 유출 목적지는 문서용 예약 주소 `203.0.113.10`(TEST-NET-3, 실제로는 아무도 받지 않는다)이다.

## 상황

1. 개발자가 실수로 클라우드 키처럼 생긴 값을 커밋한다.
2. 그 키를 얻은 공격자가 web-1 에서 외부로 데이터를 보내려 한다.

## 목표

| 항목 | 목표 |
| --- | --- |
| 비밀키 탐지 | push 즉시 CI(gitleaks)가 실패하고 커밋을 알려 준다 |
| 유출 탐지 | UnexpectedEgress 알림이 2분 안에 뜬다 |
| 유출 차단(개선 후) | 허용 목록 밖으로 나가는 연결 0건, 차단 로그가 남는다 |

## 1부: 비밀키 커밋 → CI 탐지

**반드시 실습용 브랜치에서 하고, 끝나면 브랜치를 지운다.** main 에 합치지 않는다.

```bash
git switch -c s4-leak-drill
./scenarios/s4-security/leak-secret.sh            # 가짜 키 파일 생성 + 커밋
git push -u origin s4-leak-drill                  # GitHub Actions iac-check 의 gitleaks 단계가 실패해야 한다
```

캡처: Actions 실패 화면(gitleaks 가 파일·커밋을 짚은 로그).

정리(키가 가짜여도 절차대로 한다 = 실제라면 키 폐기·교체가 먼저):

```bash
git switch main
git push origin --delete s4-leak-drill
git branch -D s4-leak-drill
```

## 2부: 외부 유출 시도 → 탐지

```bash
export TIMELINE=evidence/scenarios/s4-timeline.csv
./scripts/mark.sh exfil-start "유출 시도 시작(개선 전)"
./scenarios/s4-security/simulate-exfil.sh 120      # web-1 에서 120초 동안 203.0.113.10:443 연결 시도
# Grafana 에서 UnexpectedEgress 가 Firing 되면
./scripts/mark.sh alert-egress "UnexpectedEgress firing"
```

개선 전에는 연결 시도가 실제로 밖으로 나간다(SYN-SENT 상태로 감지). 알림은 뜨지만 막지는 못한다.

## 개선: Egress 2중 차단(호스트 ufw + 네트워크)

```bash
./scenarios/s4-security/harden-egress.sh          # 모든 VM: ufw 기본 outgoing deny + 허용 목록 + 차단 로그
```

네트워크(가상 라우터) Egress 도 줄인다. 이 네트워크는 기본이 "차단"이고 Terraform 이 필요한 포트만 연다.
CloudStack egress 규칙은 목적지를 고를 수 없고 프로토콜·포트만 정한다(cidr_list 는 출발지 VM 대역).
그래서 설치가 끝난 운영 상태에서는 80·443 자체를 닫는다. `terraform/terraform.tfvars` 에 추가하고 plan·apply:

```hcl
egress_rules = [
  { protocol = "udp", ports = ["53", "123"] },
]
```

> 트레이드오프: 패키지 설치·pip(롤링 배포)도 막힌다. 배포할 때만 이 줄을 지워(기본값: 80·443 허용) 다시 apply 한다.
> 실서비스라면 사내 패키지 미러/프록시만 허용하는 것이 정석이다. 보고서에 한계로 적는다.

차단 후 ufw 로그에 우리가 의도하지 않은 외부 통신이 보이면(예: Grafana 의 grafana.com:443 사용 통계·업데이트 확인)
원인을 확인하고 끈다: `./scenarios/s4-security/disable-grafana-phonehome.sh` (코드: terraform/main.tf 의 grafana.env).

## 재측정

```bash
./scripts/mark.sh exfil-start-2 "유출 시도(개선 후)"
./scenarios/s4-security/simulate-exfil.sh 120
ssh -F ~/.ssh/seatrush.conf web-1 'sudo journalctl -k --since "-3min" | grep "UFW BLOCK" | tail -5'
```

| 지표 | before | after |
| --- | --- | --- |
| 밖으로 나간 연결 시도 | | 0 |
| 알림까지 걸린 시간 | | |
| 차단 로그(seatrush_ufw_blocked_outbound_total) | 0 | |
| 서비스 영향(probe 실패 수) | | |

포스트모템은 [postmortem.md](postmortem.md) 양식에 쓴다.

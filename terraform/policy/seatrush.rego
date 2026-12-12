# SeatRush Policy as Code (Conftest / OPA)
#
# 입력: terraform show -json tf.plan 결과(plan JSON)
# 실행: conftest test plan.json -p policy
#
# 규칙
#   R1  관리 포트(22, 2201, 3000)를 0.0.0.0/0 에 여는 방화벽 규칙 금지
#   R2  VM 컴퓨트 오퍼링은 Small·Medium 만 허용(인스턴스 크기 상한, 비용 통제)
#   R3  VM 이름은 sr- 로 시작(소유·용도 식별용 이름 규칙)
#   R4  루트 디스크 40GB, 데이터 디스크 50GB 이하
#   R5  Egress 에 '모든 프로토콜·모든 목적지' 규칙 금지
package main

import rego.v1

mgmt_ports := {22, 2201, 3000}

allowed_offerings := {"Small", "Medium"}

world := "0.0.0.0/0"

# 삭제만 하는 변경은 검사하지 않는다
active_changes contains rc if {
	some rc in input.resource_changes
	not rc.change.actions == ["delete"]
}

# "2201" 또는 "2201-2203" 형태의 포트 문자열이 관리 포트를 포함하는가
port_hits_mgmt(p) if {
	not contains(p, "-")
	to_number(p) in mgmt_ports
}

port_hits_mgmt(p) if {
	contains(p, "-")
	parts := split(p, "-")
	some m in mgmt_ports
	to_number(parts[0]) <= m
	m <= to_number(parts[1])
}

# R1
deny contains msg if {
	some rc in active_changes
	rc.type == "cloudstack_firewall"
	some rule in rc.change.after.rule
	world in rule.cidr_list
	some p in rule.ports
	port_hits_mgmt(p)
	msg := sprintf("R1 %s: 관리 포트 %s 를 0.0.0.0/0 에 열 수 없다. VPN 대역으로 좁힌다", [rc.address, p])
}

# R2: 오퍼링 ID → 이름은 plan 시점에 읽은 data source 값에서 찾는다
offering_names[id] := name if {
	some r in input.prior_state.values.root_module.resources
	r.type == "cloudstack_service_offering"
	id := r.values.id
	name := r.values.name
}

deny contains msg if {
	some rc in active_changes
	rc.type == "cloudstack_instance"
	name := offering_names[rc.change.after.service_offering]
	not name in allowed_offerings
	msg := sprintf("R2 %s: 오퍼링 %s 는 허용되지 않는다(허용: %v)", [rc.address, name, allowed_offerings])
}

warn contains msg if {
	some rc in active_changes
	rc.type == "cloudstack_instance"
	not offering_names[rc.change.after.service_offering]
	msg := sprintf("R2 %s: 오퍼링 이름을 확인하지 못했다(plan JSON 에 data source 값이 없음)", [rc.address])
}

# R3
deny contains msg if {
	some rc in active_changes
	rc.type == "cloudstack_instance"
	not startswith(rc.change.after.name, "sr-")
	msg := sprintf("R3 %s: VM 이름 '%s' 는 sr- 로 시작해야 한다", [rc.address, rc.change.after.name])
}

# R4
deny contains msg if {
	some rc in active_changes
	rc.type == "cloudstack_instance"
	rc.change.after.root_disk_size > 40
	msg := sprintf("R4 %s: 루트 디스크 %vGB 는 상한 40GB 를 넘는다", [rc.address, rc.change.after.root_disk_size])
}

deny contains msg if {
	some rc in active_changes
	rc.type == "cloudstack_disk"
	rc.change.after.size > 50
	msg := sprintf("R4 %s: 데이터 디스크 %vGB 는 상한 50GB 를 넘는다", [rc.address, rc.change.after.size])
}

# R5
deny contains msg if {
	some rc in active_changes
	rc.type == "cloudstack_egress_firewall"
	some rule in rc.change.after.rule
	rule.protocol == "all"
	msg := sprintf("R5 %s: Egress 에 모든 프로토콜을 열 수 없다(필요한 프로토콜·포트만)", [rc.address])
}

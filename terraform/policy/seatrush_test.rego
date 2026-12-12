# 정책 단위 테스트: conftest verify -p policy
# 일부러 규칙을 어긴 입력이 실제로 걸러지는지, 정상 입력은 통과하는지 확인한다.
package main

import rego.v1

offerings := {"values": {"root_module": {"resources": [
	{"type": "cloudstack_service_offering", "values": {"id": "off-small", "name": "Small"}},
	{"type": "cloudstack_service_offering", "values": {"id": "off-xlarge", "name": "XLarge"}},
]}}}

fw(cidr, ports) := {"address": "cloudstack_firewall.mgmt", "type": "cloudstack_firewall", "change": {"actions": ["create"], "after": {"rule": [{"protocol": "tcp", "cidr_list": [cidr], "ports": ports}]}}}

vm(name, offering, root) := {"address": "module.web[0].cloudstack_instance.this", "type": "cloudstack_instance", "change": {"actions": ["create"], "after": {"name": name, "service_offering": offering, "root_disk_size": root}}}

test_r1_world_ssh_denied if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [fw("0.0.0.0/0", ["2201"])]}
	some msg in result
	startswith(msg, "R1")
}

test_r1_port_range_denied if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [fw("0.0.0.0/0", ["2200-2210"])]}
	some msg in result
	startswith(msg, "R1")
}

test_r1_vpn_only_allowed if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [fw("10.8.0.0/24", ["2201", "3000"])]}
	count(result) == 0
}

test_r1_world_http_allowed if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [fw("0.0.0.0/0", ["80"])]}
	count(result) == 0
}

test_r2_large_offering_denied if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [vm("sr-web-1-x", "off-xlarge", 20)]}
	some msg in result
	startswith(msg, "R2")
}

test_r3_bad_name_denied if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [vm("web-1", "off-small", 20)]}
	some msg in result
	startswith(msg, "R3")
}

test_r4_big_root_disk_denied if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [vm("sr-web-1-x", "off-small", 80)]}
	some msg in result
	startswith(msg, "R4")
}

test_good_vm_passes if {
	result := deny with input as {"prior_state": offerings, "resource_changes": [vm("sr-web-1-x", "off-small", 20)]}
	count(result) == 0
}

test_delete_is_ignored if {
	rc := {"address": "cloudstack_firewall.old", "type": "cloudstack_firewall", "change": {"actions": ["delete"], "after": null}}
	result := deny with input as {"prior_state": offerings, "resource_changes": [rc]}
	count(result) == 0
}

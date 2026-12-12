# 이미 있는 값을 이름으로 조회한다(조회 전용).
# provider 0.5.0 에는 네트워크·디스크 오퍼링을 이름으로 찾는 data source 가 없어서
# 네트워크는 이 코드가 직접 만들고, 디스크 오퍼링은 이름을 변수로 받는다.

data "cloudstack_zone" "this" {
  filter {
    name  = "name"
    value = "^${var.zone_name}$"
  }
}

data "cloudstack_template" "ubuntu" {
  template_filter = var.template_filter

  # 앵커가 없으면 Ubuntu_24.04_VSCode 같은 다른 템플릿이 걸린다(수업 실측).
  filter {
    name  = "name"
    value = "^${var.template_name}$"
  }
}

data "cloudstack_service_offering" "web" {
  filter {
    name  = "name"
    value = "^${var.web_offering_name}$"
  }
}

data "cloudstack_service_offering" "backend" {
  filter {
    name  = "name"
    value = "^${var.backend_offering_name}$"
  }
}

# 격리 네트워크의 Source NAT 공용 IP(관리 IP).
# provider 0.5.0 은 cloudstack_network 의 source_nat_ip 를 null 로 돌려주므로
# W3 수업 코드와 같은 방식으로 data source 로 조회한다. 네트워크가 Implemented
# (첫 VM 배포 후)가 되어야 IP 가 생기므로 VM 생성 뒤에 읽는다.
data "cloudstack_ipaddress" "mgmt" {
  filter {
    name  = "is_source_nat"
    value = "true"
  }

  filter {
    name  = "associated_network_id"
    value = cloudstack_network.main.id
  }

  depends_on = [module.mon, module.web]
}

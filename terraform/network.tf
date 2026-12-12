# ---------------------------------------------------------------------------
# 네트워크 (1주차 격리 네트워크 + 7주차 최소 개방)
#
# 공용 IP 를 둘로 나눈다.
#   관리 IP  = 격리 네트워크의 Source NAT IP. 2201 → mon SSH, 3000 → mon Grafana
#   서비스 IP = 새로 할당하는 공용 IP. 80 → LB(가상 라우터 LB 규칙 또는 LB VM)
# 서비스 경로와 관리 경로를 다른 IP·다른 방화벽 규칙으로 분리하는 것이 설계 의도다.
# ---------------------------------------------------------------------------

resource "cloudstack_network" "main" {
  name             = "sr-net-${var.name_prefix}"
  display_text     = "SeatRush isolated network (Terraform)"
  cidr             = var.network_cidr
  network_offering = var.network_offering
  zone             = data.cloudstack_zone.this.name
}

# 서비스 IP. 격리 네트워크가 Implemented(첫 VM 배포) 된 뒤에 할당해야 하므로 web VM 에 의존한다.
# mon 의 cloud-init 이 이 IP 를 쓰므로(부하 대상·외형 감시) mon 보다 먼저 만들어진다.
resource "cloudstack_ipaddress" "service" {
  network_id = cloudstack_network.main.id
  zone       = data.cloudstack_zone.this.name

  depends_on = [module.web]
}

# Egress(아웃바운드) 허용 규칙. 이 네트워크의 기본 egress 정책은 "차단"이라 규칙이 없으면 apt 도 못 나간다.
# - cidr_list 는 목적지가 아니라 "출발지"(게스트 VM) CIDR 이다(0.0.0.0/0 은 거부됨).
# - VM 과 동시에 만들면 가상 라우터가 아직 기동 중이라 "Failed to create firewall rule"(530)이 난다.
#   그래서 VM 이 다 만들어진 뒤에 만든다. VM 의 apt 는 그동안 재시도한다(최대 10분).
resource "cloudstack_egress_firewall" "main" {
  count      = var.enable_egress_firewall ? 1 : 0
  network_id = cloudstack_network.main.id

  depends_on = [module.web, module.cache, module.db, module.mon]

  dynamic "rule" {
    for_each = var.egress_rules
    content {
      protocol  = rule.value.protocol
      ports     = rule.value.ports
      cidr_list = [var.network_cidr]
    }
  }
}

# ---------------------------------------------------------------------------
# 관리 IP: 포트포워딩 + 방화벽 (VPN 대역만)
# ---------------------------------------------------------------------------

resource "cloudstack_port_forward" "mgmt" {
  ip_address_id = data.cloudstack_ipaddress.mgmt.id

  forward {
    protocol           = "tcp"
    private_port       = 22
    public_port        = var.ssh_public_port
    virtual_machine_id = module.mon.id
  }

  forward {
    protocol           = "tcp"
    private_port       = 3000
    public_port        = var.grafana_public_port
    virtual_machine_id = module.mon.id
  }
}

resource "cloudstack_firewall" "mgmt" {
  ip_address_id = data.cloudstack_ipaddress.mgmt.id

  rule {
    protocol  = "tcp"
    cidr_list = [var.admin_cidr]
    ports     = [tostring(var.ssh_public_port), tostring(var.grafana_public_port)]
  }
}

# ---------------------------------------------------------------------------
# 서비스 IP: 방화벽 (80 만)
# ---------------------------------------------------------------------------

resource "cloudstack_firewall" "service" {
  ip_address_id = cloudstack_ipaddress.service.id

  rule {
    protocol  = "tcp"
    cidr_list = var.service_allowed_cidrs
    ports     = ["80"]
  }
}

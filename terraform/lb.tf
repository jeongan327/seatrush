# ---------------------------------------------------------------------------
# 로드밸런서 (4주차)
#
# lb_mode = "vr" : 가상 라우터의 LB 규칙. VM 을 더 쓰지 않는다(기본).
# lb_mode = "vm" : Nginx LB VM 1대 + 서비스 IP 80 포트포워딩.
#                  가상 라우터 LB 가 죽은 web 을 빼지 못할 때 쓰는 대체 경로다.
#
# 주의: provider 0.5.0 에서 member_ids 가 바뀌면 LB 규칙이 다시 만들어진다(-/+).
#       web_count 를 바꾸는 순간 수 초간 서비스 IP 가 응답하지 않을 수 있다(리포트에 기록).
# ---------------------------------------------------------------------------

resource "cloudstack_loadbalancer_rule" "http" {
  count = var.lb_mode == "vr" ? 1 : 0

  name          = "sr-lb-http-${var.name_prefix}"
  description   = "SeatRush HTTP to web tier"
  ip_address_id = cloudstack_ipaddress.service.id
  network_id    = cloudstack_network.main.id
  algorithm     = var.lb_algorithm
  protocol      = "tcp"
  public_port   = 80
  private_port  = 80
  member_ids    = [for w in module.web : w.id]
}

module "lb" {
  source = "./modules/vm"
  count  = var.lb_mode == "vm" ? 1 : 0

  name                = "sr-lb-${var.name_prefix}"
  zone                = data.cloudstack_zone.this.name
  network_id          = cloudstack_network.main.id
  template_id         = data.cloudstack_template.ubuntu.id
  service_offering_id = data.cloudstack_service_offering.backend.id
  ip_address          = local.ip.lb
  root_disk_size      = var.root_disk_size
  user_data           = local.user_data.lb
}

resource "cloudstack_port_forward" "service_vm" {
  count = var.lb_mode == "vm" ? 1 : 0

  ip_address_id = cloudstack_ipaddress.service.id

  forward {
    protocol           = "tcp"
    private_port       = 80
    public_port        = 80
    virtual_machine_id = module.lb[0].id
  }
}

output "service_ip" {
  description = "서비스 공용 IP(LB 80). VPN 연결 상태에서 접속한다"
  value       = cloudstack_ipaddress.service.ip_address
}

output "mgmt_ip" {
  description = "관리 공용 IP(Source NAT). 2201 = mon SSH, 3000 = Grafana"
  value       = data.cloudstack_ipaddress.mgmt.ip_address
}

output "app_url" {
  description = "서비스 주소"
  value       = "http://${cloudstack_ipaddress.service.ip_address}"
}

output "grafana_url" {
  description = "Grafana 주소(관리자 계정 admin)"
  value       = "http://${data.cloudstack_ipaddress.mgmt.ip_address}:${var.grafana_public_port}"
}

output "lb_mode" {
  description = "현재 로드밸런서 방식(vr 또는 vm)"
  value       = var.lb_mode
}

output "web_ips" {
  description = "web 사설 IP 목록"
  value       = [for w in module.web : w.ip_address]
}

output "web_names" {
  description = "ssh_config 의 web 호스트 별칭(web-1, web-2, ...)"
  value       = [for i in range(var.web_count) : "web-${i + 1}"]
}

output "private_ips" {
  description = "역할별 사설 IP"
  value = merge(
    { mon = module.mon.ip_address, cache = module.cache.ip_address, db = module.db.ip_address },
    var.lb_mode == "vm" ? { lb = module.lb[0].ip_address } : {}
  )
}

output "db_data_disk_id" {
  description = "DB 데이터 디스크 ID"
  value       = cloudstack_disk.db_data.id
}

# ~/.ssh/seatrush.conf 로 저장해 쓴다: terraform output -raw ssh_config > ~/.ssh/seatrush.conf
# mon 만 공인 포트로 들어가고 나머지는 mon 을 거친다(ProxyJump, 배스천).
output "ssh_config" {
  description = "SSH 설정 파일 내용"
  value = join("\n", concat(
    [
      "# SeatRush ssh_config (terraform output -raw ssh_config > ~/.ssh/seatrush.conf)",
      "Host *",
      "  User ubuntu",
      "  IdentityFile ~/.ssh/seatrush",
      "  IdentitiesOnly yes",
      "  StrictHostKeyChecking accept-new",
      "  UserKnownHostsFile ~/.ssh/seatrush_known_hosts",
      "  ServerAliveInterval 15",
      "",
      "Host mon",
      "  HostName ${data.cloudstack_ipaddress.mgmt.ip_address}",
      "  Port ${var.ssh_public_port}",
      "",
    ],
    flatten([for i, w in module.web : ["Host web-${i + 1}", "  HostName ${w.ip_address}", "  ProxyJump mon", ""]]),
    ["Host cache", "  HostName ${module.cache.ip_address}", "  ProxyJump mon", ""],
    ["Host db", "  HostName ${module.db.ip_address}", "  ProxyJump mon", ""],
    var.lb_mode == "vm" ? ["Host lb", "  HostName ${module.lb[0].ip_address}", "  ProxyJump mon", ""] : [],
  ))
}

output "grafana_admin_password" {
  description = "Grafana admin 비밀번호. 화면·캡처·AI 대화에 남기지 않는다"
  value       = random_password.grafana.result
  sensitive   = true
}

output "vm_console_password" {
  description = "VNC 콘솔 구제용 ubuntu 비밀번호(SSH 비밀번호 로그인은 막혀 있다)"
  value       = random_password.console.result
  sensitive   = true
}

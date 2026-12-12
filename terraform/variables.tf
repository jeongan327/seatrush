# ---------------------------------------------------------------------------
# 접속 정보 (terraform.tfvars 에만 적는다. 저장소에 올리지 않는다)
# ---------------------------------------------------------------------------

variable "api_url" {
  description = "Solid Cloud(CloudStack) API 엔드포인트"
  type        = string
  default     = "https://dku.kloud.zone/client/api"
}

variable "api_key" {
  description = "CloudStack API Key. 콘솔 우측 상단 프로필 > 사용자 상세 > API 키 생성"
  type        = string
  sensitive   = true
}

variable "secret_key" {
  description = "CloudStack Secret Key"
  type        = string
  sensitive   = true
}

variable "name_prefix" {
  description = "자원 이름 접미사(학번). 예: sr-web-1-<name_prefix>"
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]{3,20}$", var.name_prefix))
    error_message = "name_prefix 는 소문자·숫자·하이픈 3~20자여야 한다(예: 32201234)."
  }
}

variable "ssh_public_key" {
  description = "모든 VM 의 ubuntu 계정에 넣을 SSH 공개키 한 줄(cat ~/.ssh/seatrush.pub). 콘솔 키쌍 주입은 이 플랫폼에서 동작하지 않아 cloud-init 으로 넣는다"
  type        = string

  validation {
    condition     = can(regex("^ssh-(ed25519|rsa) ", var.ssh_public_key))
    error_message = "ssh_public_key 는 'ssh-ed25519 AAAA...' 형태의 공개키여야 한다. 개인키를 넣지 않는다."
  }
}

# ---------------------------------------------------------------------------
# 플랫폼 공통값 (수업 코드에서 검증된 값)
# ---------------------------------------------------------------------------

variable "zone_name" {
  description = "CloudStack Zone 이름"
  type        = string
  default     = "DKU"
}

variable "template_name" {
  description = "VM 템플릿 이름. data.tf 에서 ^...$ 앵커로 정확히 이 이름만 고른다"
  type        = string
  default     = "Ubuntu_24.04"
}

variable "template_filter" {
  description = "템플릿 검색 범위"
  type        = string
  default     = "featured"
}

variable "network_offering" {
  description = "격리 네트워크 오퍼링(Source NAT·방화벽·포트포워딩·LB 포함)"
  type        = string
  default     = "DefaultIsolatedNetworkOfferingWithSourceNatService"
}

variable "network_cidr" {
  description = "격리 네트워크 CIDR. IP 배치는 main.tf 의 locals 참고"
  type        = string
  default     = "192.168.10.0/24"
}

variable "web_offering_name" {
  description = "web VM 컴퓨트 오퍼링. Small = 1 vCPU / 2GB"
  type        = string
  default     = "Small"
}

variable "backend_offering_name" {
  description = "cache·db·mon(·lb) VM 컴퓨트 오퍼링"
  type        = string
  default     = "Small"
}

variable "root_disk_size" {
  description = "루트 디스크 크기(GB). Ubuntu_24.04 템플릿 최소 20GB(더 작게 요청해도 20GB 로 만들어져 매 plan 마다 교체가 생긴다). Policy as Code 에서 40GB 이하로 제한한다"
  type        = number
  default     = 20
}

# ---------------------------------------------------------------------------
# 서비스 구성
# ---------------------------------------------------------------------------

variable "web_count" {
  description = "web 서버 대수. 평소 2, 행사 기간·S2 시나리오에서 3. 학생 한도(6 vCPU) 때문에 최대 3"
  type        = number
  default     = 2

  validation {
    condition     = var.web_count >= 1 && var.web_count <= 3
    error_message = "web_count 는 1~3 이다(web IP 블록 .17~.19, 학생 한도 6 vCPU)."
  }
}

variable "lb_mode" {
  description = "vr = 가상 라우터 LB 규칙(기본, VM 추가 없음). vm = Nginx LB VM 1대(가상 라우터 LB 가 헬스체크를 하지 않을 때의 대체 경로)"
  type        = string
  default     = "vr"

  validation {
    condition     = contains(["vr", "vm"], var.lb_mode)
    error_message = "lb_mode 는 vr 또는 vm 이다."
  }
}

variable "lb_algorithm" {
  description = "가상 라우터 LB 알고리즘(roundrobin, leastconn, source)"
  type        = string
  default     = "roundrobin"
}

variable "enable_anti_affinity" {
  description = "web VM 들을 서로 다른 물리 호스트에 두는 host anti-affinity 그룹 사용 여부. Solid Cloud 학생 계정은 affinity API 권한이 없어 기본 false"
  type        = bool
  default     = false
}

variable "disk_offering_name" {
  description = "DB 데이터 디스크용 디스크 오퍼링 이름. 콘솔 Service Offerings > Disk Offerings 에서 확인한다"
  type        = string
}

variable "disk_offering_is_custom" {
  description = "디스크 오퍼링이 크기를 직접 지정하는 Custom 계열이면 true. 크기가 고정된 오퍼링이면 false(그때 db_data_disk_gb 는 무시된다)"
  type        = bool
  default     = true
}

variable "db_data_disk_gb" {
  description = "DB 데이터 디스크 크기(GB). 스토리지 한도 때문에 10GB. Policy as Code 에서 50GB 이하로 제한한다"
  type        = number
  default     = 10
}

variable "cache_ttl_seconds" {
  description = "앱의 Redis 캐시 TTL(초). 잔여석 표시가 늦게 바뀌어도 되는 최대 시간"
  type        = number
  default     = 5
}

variable "app_version" {
  description = "앱 버전 표시값"
  type        = string
  default     = "1.0.0"
}

variable "seed_events" {
  description = "처음 기동할 때 만드는 행사 목록. '이름:정원' 을 쉼표로 잇는다"
  type        = string
  default     = "Freshman Festival:300,Career Talk:120,Hackathon:80,Concert:500,Book Club:40"
}

# ---------------------------------------------------------------------------
# 접근 제어 (7주차 최소 개방)
# ---------------------------------------------------------------------------

variable "admin_cidr" {
  description = "관리 접속(SSH 2201, Grafana 3000)을 허용할 출처. VPN 은 10.8.0.0/24 를 주지만 Solid Cloud 에는 VPN 서버 주소 10.0.0.10 으로 바뀌어 도착한다(mon 의 UFW BLOCK 로그로 확인)"
  type        = string
  default     = "10.0.0.10/32"

  validation {
    condition     = var.admin_cidr != "0.0.0.0/0"
    error_message = "관리 포트는 전체 공개(0.0.0.0/0)할 수 없다."
  }
}

variable "service_allowed_cidrs" {
  description = "서비스 포트(80)를 허용할 출처 목록. 과제 환경은 VPN 대역만 연다"
  type        = list(string)
  default     = ["10.0.0.10/32", "10.8.0.0/24"]
}

variable "ssh_public_port" {
  description = "관리 IP 에서 mon(배스천) SSH 로 전달할 공인 포트"
  type        = number
  default     = 2201
}

variable "grafana_public_port" {
  description = "관리 IP 에서 mon Grafana 로 전달할 공인 포트"
  type        = number
  default     = 3000
}

variable "enable_egress_firewall" {
  description = "네트워크(가상 라우터) egress 허용 규칙 사용 여부. 기본 정책이 차단이라 끄면 VM 이 패키지를 못 받는다"
  type        = bool
  default     = true
}

variable "egress_rules" {
  description = "격리 네트워크 Egress 허용 목록(프로토콜·포트). 기본은 패키지 설치(80·443), DNS(53), 시간 동기화(123)만"
  type = list(object({
    protocol = string
    ports    = list(string)
  }))
  default = [
    { protocol = "tcp", ports = ["80", "443"] },
    { protocol = "udp", ports = ["53", "123"] },
  ]
}

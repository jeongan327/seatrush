variable "name" {
  description = "VM 이름이자 hostname. sr- 로 시작해야 한다(Policy as Code)"
  type        = string
}

variable "zone" {
  description = "Zone 이름"
  type        = string
}

variable "network_id" {
  description = "붙일 네트워크 ID"
  type        = string
}

variable "ip_address" {
  description = "고정 사설 IP"
  type        = string
}

variable "template_id" {
  description = "템플릿 ID"
  type        = string
}

variable "service_offering_id" {
  description = "컴퓨트 오퍼링 ID"
  type        = string
}

variable "root_disk_size" {
  description = "루트 디스크(GB)"
  type        = number
  default     = 20
}

variable "affinity_group_ids" {
  description = "affinity 그룹 ID 목록(없으면 빈 목록)"
  type        = list(string)
  default     = []
}

variable "user_data" {
  description = "cloud-init 내용"
  type        = string
  sensitive   = true
}

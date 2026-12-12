# VM 한 대를 만드는 모듈. 역할(web·cache·db·mon·lb)은 호출하는 쪽이 user_data 로 정한다.
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    cloudstack = {
      source  = "cloudstack/cloudstack"
      version = "~> 0.5.0"
    }
  }
}

resource "cloudstack_instance" "this" {
  name               = var.name
  display_name       = var.name
  zone               = var.zone
  network_id         = var.network_id
  ip_address         = var.ip_address
  template           = var.template_id
  service_offering   = var.service_offering_id
  root_disk_size     = var.root_disk_size
  affinity_group_ids = length(var.affinity_group_ids) > 0 ? var.affinity_group_ids : null
  user_data          = var.user_data

  # destroy 할 때 휴지통에 두지 않고 바로 지워 한도를 돌려받는다.
  expunge = true

  lifecycle {
    # 앱·설정 변경은 scripts/deploy-rolling.sh 로 한 대씩 반영한다.
    # cloud-init 내용이 바뀔 때마다 VM 이 교체되면(-/+) 무중단 운영이 깨지기 때문이다.
    # cloud-init 을 다시 적용하려면: terraform apply -replace='<모듈 주소>.cloudstack_instance.this'
    ignore_changes = [user_data]
  }
}

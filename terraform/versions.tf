# Provider 버전 고정.
# cloudstack provider 는 수업(9~14주차)에서 검증된 0.5.x 로 고정한다. 0.6 이상은 검증하지 않았다.
# random provider 는 DB·Redis·Grafana 비밀번호를 코드에 적지 않고 생성하는 데 쓴다.
terraform {
  required_version = ">= 1.5.0"

  required_providers {
    cloudstack = {
      source  = "cloudstack/cloudstack"
      version = "~> 0.5.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

# 자격증명은 terraform.tfvars(.gitignore 대상)에서만 받는다.
provider "cloudstack" {
  api_url    = var.api_url
  api_key    = var.api_key
  secret_key = var.secret_key
}

# ---------------------------------------------------------------------------
# IP 배치와 역할별 cloud-init
#
#   .1      가상 라우터(게이트웨이)
#   .5      mon   (Prometheus·Grafana·Alertmanager·배스천·백업)
#   .6      cache (Redis)
#   .7      db    (MariaDB + 데이터 디스크)
#   .8      lb    (lb_mode = "vm" 일 때만)
#   .16/28  web 블록. web-1 = .17, web-2 = .18, web-3 = .19
#           cache·db 의 ufw 와 MariaDB 계정은 이 블록 단위로 허용하므로
#           web_count 를 늘려도 cache·db 를 다시 만들 필요가 없다.
# ---------------------------------------------------------------------------

locals {
  ip = {
    gateway = cidrhost(var.network_cidr, 1)
    mon     = cidrhost(var.network_cidr, 5)
    cache   = cidrhost(var.network_cidr, 6)
    db      = cidrhost(var.network_cidr, 7)
    lb      = cidrhost(var.network_cidr, 8)
  }

  web_block = cidrsubnet(var.network_cidr, 4, 1)
  web_ips   = [for i in range(var.web_count) : cidrhost(local.web_block, i + 1)]

  # MariaDB 계정의 호스트 패턴(IP/넷마스크)
  web_block_mask = "${cidrhost(local.web_block, 0)}/${cidrnetmask(local.web_block)}"

  config_dir = "${path.module}/../config"
  app_dir    = "${path.module}/../app"
  load_dir   = "${path.module}/../tests/load"

  app_files = ["app.py", "wsgi.py", "gunicorn.conf.py", "requirements.txt"]

  # 모든 역할이 공유하는 bootstrap 앞부분
  bootstrap_common = templatefile("${path.module}/templates/bootstrap-common.sh.tftpl", {
    mon_ip       = local.ip.mon
    network_cidr = var.network_cidr
  })

  # -------------------------------------------------------------------------
  # web
  # -------------------------------------------------------------------------
  web_files = concat(
    [for f in local.app_files : {
      path        = "/opt/seatrush/app/${f}"
      permissions = "0644"
      content     = base64gzip(file("${local.app_dir}/${f}"))
    }],
    [
      {
        path        = "/etc/seatrush/app.env"
        permissions = "0600"
        content = base64gzip(templatefile("${path.module}/templates/app.env.tftpl", {
          db_host        = local.ip.db
          db_password    = random_password.db_app.result
          redis_host     = local.ip.cache
          redis_password = random_password.redis.result
          cache_ttl      = var.cache_ttl_seconds
          app_version    = var.app_version
          seed_events    = var.seed_events
        }))
      },
      {
        path        = "/etc/systemd/system/seatrush.service"
        permissions = "0644"
        content     = base64gzip(file("${local.config_dir}/systemd/seatrush.service"))
      },
    ]
  )

  # -------------------------------------------------------------------------
  # mon
  # -------------------------------------------------------------------------
  mon_files = [
    {
      path        = "/etc/prometheus/prometheus.yml"
      permissions = "0644"
      content = base64gzip(templatefile("${local.config_dir}/prometheus/prometheus.yml.tftpl", {
        cache_ip   = local.ip.cache
        db_ip      = local.ip.db
        service_ip = cloudstack_ipaddress.service.ip_address
        lb_ip      = var.lb_mode == "vm" ? local.ip.lb : ""
      }))
    },
    {
      path        = "/etc/prometheus/file_sd/web.yml"
      permissions = "0644"
      content = base64gzip(templatefile("${local.config_dir}/prometheus/web.yml.tftpl", {
        web_ips = local.web_ips
      }))
    },
    {
      path        = "/etc/prometheus/rules/seatrush.yml"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/prometheus/rules.yml"))
    },
    {
      path        = "/etc/prometheus/alertmanager.yml"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/alertmanager/alertmanager.yml"))
    },
    {
      path        = "/etc/grafana/provisioning/datasources/seatrush.yaml"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/grafana/datasource.yaml"))
    },
    {
      path        = "/etc/grafana/provisioning/dashboards/seatrush.yaml"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/grafana/dashboards.yaml"))
    },
    {
      path        = "/var/lib/grafana/dashboards/seatrush.json"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/grafana/seatrush-dashboard.json"))
    },
    {
      path        = "/etc/seatrush/ops.cnf"
      permissions = "0600"
      content = base64gzip(templatefile("${path.module}/templates/ops.cnf.tftpl", {
        db_host     = local.ip.db
        db_password = random_password.db_ops.result
      }))
    },
    {
      # S4: ufw 차단 로그에서 grafana.com:443 통신 발견 → 사용 통계·업데이트 확인을 끈다
      path        = "/etc/seatrush/grafana.env"
      permissions = "0600"
      content     = base64gzip("GF_SECURITY_ADMIN_PASSWORD=${random_password.grafana.result}\nGF_USERS_ALLOW_SIGN_UP=false\nGF_AUTH_ANONYMOUS_ENABLED=false\nGF_ANALYTICS_REPORTING_ENABLED=false\nGF_ANALYTICS_CHECK_FOR_UPDATES=false\nGF_ANALYTICS_CHECK_FOR_PLUGIN_UPDATES=false\nGF_NEWS_NEWS_FEED_ENABLED=false\nGF_PLUGINS_PREINSTALL_DISABLED=true\nGF_PLUGINS_PREINSTALL_AUTO_UPDATE=false\n")
    },
    {
      path        = "/usr/local/bin/seatrush-backup.sh"
      permissions = "0755"
      content     = base64gzip(file("${local.config_dir}/bin/seatrush-backup.sh"))
    },
    {
      path        = "/usr/local/bin/seatrush-restore.sh"
      permissions = "0755"
      content     = base64gzip(file("${local.config_dir}/bin/seatrush-restore.sh"))
    },
    {
      path        = "/etc/systemd/system/seatrush-backup.service"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/systemd/seatrush-backup.service"))
    },
    {
      path        = "/etc/systemd/system/seatrush-backup.timer"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/systemd/seatrush-backup.timer"))
    },
    {
      path        = "/opt/seatrush/load/steps.js"
      permissions = "0644"
      content     = base64gzip(file("${local.load_dir}/steps.js"))
    },
    {
      path        = "/opt/seatrush/load/spike.js"
      permissions = "0644"
      content     = base64gzip(file("${local.load_dir}/spike.js"))
    },
    {
      path        = "/opt/seatrush/load/target.txt"
      permissions = "0644"
      content     = base64gzip("http://${cloudstack_ipaddress.service.ip_address}\n")
    },
  ]

  # 모든 역할에 들어가는 공통 파일(비정상 외부 통신 감시, S4)
  common_files = [
    {
      path        = "/usr/local/bin/egress-watch.sh"
      permissions = "0755"
      content     = base64gzip(file("${local.config_dir}/bin/egress-watch.sh"))
    },
    {
      path        = "/etc/systemd/system/egress-watch.service"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/systemd/egress-watch.service"))
    },
    {
      path        = "/etc/systemd/system/egress-watch.timer"
      permissions = "0644"
      content     = base64gzip(file("${local.config_dir}/systemd/egress-watch.timer"))
    },
  ]

  # -------------------------------------------------------------------------
  # 역할별 bootstrap 스크립트(공통 + 역할)
  # -------------------------------------------------------------------------
  bootstrap = {
    web = join("\n", [local.bootstrap_common, templatefile("${path.module}/templates/bootstrap-web.sh.tftpl", {
      mon_ip    = local.ip.mon
      web_block = local.web_block
      web_ips   = local.web_ips
      nginx_conf = templatefile("${local.config_dir}/nginx/seatrush.conf.tftpl", {
        mon_ip  = local.ip.mon
        web_ips = local.web_ips
      })
    })])
    cache = join("\n", [local.bootstrap_common, templatefile("${path.module}/templates/bootstrap-cache.sh.tftpl", {
      mon_ip         = local.ip.mon
      cache_ip       = local.ip.cache
      web_block      = local.web_block
      redis_password = random_password.redis.result
      redis_conf     = file("${local.config_dir}/redis/seatrush.conf")
    })])
    db = join("\n", [local.bootstrap_common, templatefile("${path.module}/templates/bootstrap-db.sh.tftpl", {
      mon_ip          = local.ip.mon
      web_block       = local.web_block
      web_block_mask  = local.web_block_mask
      db_app_password = random_password.db_app.result
      db_ops_password = random_password.db_ops.result
      db_exp_password = random_password.db_exporter.result
      mariadb_conf    = file("${local.config_dir}/mariadb/60-seatrush.cnf")
    })])
    mon = join("\n", [local.bootstrap_common, templatefile("${path.module}/templates/bootstrap-mon.sh.tftpl", {
      admin_cidr = var.admin_cidr
      gateway_ip = local.ip.gateway
    })])
    lb = join("\n", [local.bootstrap_common, templatefile("${path.module}/templates/bootstrap-lb.sh.tftpl", {
      mon_ip = local.ip.mon
      lb_conf = templatefile("${local.config_dir}/nginx/lb.conf.tftpl", {
        mon_ip  = local.ip.mon
        web_ips = local.web_ips
      })
    })])
  }

  # Terraform 은 local 단위로 의존성을 본다. mon 의 파일(target.txt)은 서비스 IP 를 쓰고,
  # 서비스 IP 는 web 이 만들어진 뒤에 받는다. 그래서 mon 의 user_data 는 별도 local 로 분리해야
  # web → user_data → mon_files → 서비스 IP → web 순환이 생기지 않는다.
  cloud_init = { for role, script in local.bootstrap : role => {
    console_password = random_password.console.result
    ssh_public_key   = var.ssh_public_key
    files = concat(local.common_files,
      role == "web" ? local.web_files : [],
      [{
        path        = "/opt/seatrush/bootstrap.sh"
        permissions = "0700"
        content     = base64gzip(script)
      }]
    )
  } if role != "mon" }

  user_data = {
    for role, ci in local.cloud_init :
    role => templatefile("${path.module}/templates/cloud-init.yaml.tftpl", ci)
  }

  user_data_mon = templatefile("${path.module}/templates/cloud-init.yaml.tftpl", {
    console_password = random_password.console.result
    ssh_public_key   = var.ssh_public_key
    files = concat(local.common_files, local.mon_files, [{
      path        = "/opt/seatrush/bootstrap.sh"
      permissions = "0700"
      content     = base64gzip(local.bootstrap.mon)
    }])
  })
}

# ---------------------------------------------------------------------------
# 시크릿(7주차): 코드에 적지 않고 생성한다. 값은 state 에만 남으므로 state 를 커밋하지 않는다.
# special = false 는 셸·YAML·URL 에 넣을 때 따옴표 문제를 피하려는 것이다(길이로 강도를 보완).
# ---------------------------------------------------------------------------

resource "random_password" "db_app" {
  length  = 28
  special = false
}

resource "random_password" "db_ops" {
  length  = 28
  special = false
}

resource "random_password" "db_exporter" {
  length  = 28
  special = false
}

resource "random_password" "redis" {
  length  = 32
  special = false
}

resource "random_password" "grafana" {
  length  = 20
  special = false
}

# VNC 콘솔 구제용 ubuntu 비밀번호. SSH 비밀번호 로그인은 막혀 있다.
resource "random_password" "console" {
  length  = 20
  special = false
}

# ---------------------------------------------------------------------------
# 이중화(3주차): web 을 서로 다른 물리 호스트에 둔다
# ---------------------------------------------------------------------------

resource "cloudstack_affinity_group" "web" {
  count = var.enable_anti_affinity ? 1 : 0

  name = "sr-web-anti-${var.name_prefix}"
  type = "host anti-affinity"
}

# ---------------------------------------------------------------------------
# VM 5대(lb_mode = "vm" 이면 6대)
# ---------------------------------------------------------------------------

module "web" {
  source = "./modules/vm"
  count  = var.web_count

  name                = "sr-web-${count.index + 1}-${var.name_prefix}"
  zone                = data.cloudstack_zone.this.name
  network_id          = cloudstack_network.main.id
  template_id         = data.cloudstack_template.ubuntu.id
  service_offering_id = data.cloudstack_service_offering.web.id
  ip_address          = local.web_ips[count.index]
  root_disk_size      = var.root_disk_size
  affinity_group_ids  = var.enable_anti_affinity ? [cloudstack_affinity_group.web[0].id] : []
  user_data           = local.user_data.web
}

module "cache" {
  source = "./modules/vm"

  name                = "sr-cache-${var.name_prefix}"
  zone                = data.cloudstack_zone.this.name
  network_id          = cloudstack_network.main.id
  template_id         = data.cloudstack_template.ubuntu.id
  service_offering_id = data.cloudstack_service_offering.backend.id
  ip_address          = local.ip.cache
  root_disk_size      = var.root_disk_size
  user_data           = local.user_data.cache
}

module "db" {
  source = "./modules/vm"

  name                = "sr-db-${var.name_prefix}"
  zone                = data.cloudstack_zone.this.name
  network_id          = cloudstack_network.main.id
  template_id         = data.cloudstack_template.ubuntu.id
  service_offering_id = data.cloudstack_service_offering.backend.id
  ip_address          = local.ip.db
  root_disk_size      = var.root_disk_size
  user_data           = local.user_data.db
}

module "mon" {
  source = "./modules/vm"

  name                = "sr-mon-${var.name_prefix}"
  zone                = data.cloudstack_zone.this.name
  network_id          = cloudstack_network.main.id
  template_id         = data.cloudstack_template.ubuntu.id
  service_offering_id = data.cloudstack_service_offering.backend.id
  ip_address          = local.ip.mon
  root_disk_size      = var.root_disk_size
  user_data           = local.user_data_mon
}

# ---------------------------------------------------------------------------
# 스토리지: DB 데이터 디스크를 컴퓨트와 분리한다(5주차·6주차)
# db VM 을 교체해도 디스크 자원은 별개로 남는다. DR 연습은 둘 다 교체해 데이터 소실을 만든다.
# ---------------------------------------------------------------------------

resource "cloudstack_disk" "db_data" {
  name               = "sr-db-data-${var.name_prefix}"
  attach             = true
  disk_offering      = var.disk_offering_name
  size               = var.disk_offering_is_custom ? var.db_data_disk_gb : null
  virtual_machine_id = module.db.id
  zone               = data.cloudstack_zone.this.name
}

output "id" {
  description = "VM ID"
  value       = cloudstack_instance.this.id
}

output "name" {
  description = "VM 이름"
  value       = cloudstack_instance.this.name
}

output "ip_address" {
  description = "사설 IP"
  value       = cloudstack_instance.this.ip_address
}

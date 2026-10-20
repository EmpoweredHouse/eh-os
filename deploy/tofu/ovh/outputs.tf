output "public_ip" {
  description = "The server's floating IP. SSH reaches it as `ubuntu` from the addresses in ssh_from."
  value       = openstack_networking_floatingip_v2.server.address
}

output "ssh_user" {
  description = "The user Canonical's Ubuntu image creates for the key pair."
  value       = "ubuntu"
}

output "project_id" {
  description = "The project the server is in, which `ehosctl server up` records and holds every later plan to."
  value       = data.openstack_identity_auth_scope_v3.current.project_id
}

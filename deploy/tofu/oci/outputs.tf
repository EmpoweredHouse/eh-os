output "public_ip" {
  description = "The server's public address, reserved (D-124). SSH reaches it as `ubuntu` from the addresses in ssh_from."
  value       = oci_core_public_ip.server.ip_address
}

output "ssh_user" {
  description = "The user the Ubuntu image creates for the key in ssh_public_key."
  value       = "ubuntu"
}

output "public_ip" {
  description = "The server's static address. SSH reaches it as `ubuntu` from the addresses in ssh_from."
  value       = google_compute_address.server.address
}

output "ssh_user" {
  description = "The user the instance's `ssh-keys` metadata names."
  value       = "ubuntu"
}

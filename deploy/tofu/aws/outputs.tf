output "public_ip" {
  description = "The server's Elastic IP. SSH reaches it as `ubuntu` from the addresses in ssh_from."
  value       = aws_eip.server.public_ip
}

output "ssh_user" {
  description = "The user Canonical's Ubuntu image creates for the key pair."
  value       = "ubuntu"
}

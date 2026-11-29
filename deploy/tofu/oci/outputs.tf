output "public_ip" {
  description = "The server's public address, reserved (D-124). SSH reaches it as `ubuntu` from the addresses in ssh_from."
  value       = oci_core_public_ip.server.ip_address
}

output "ssh_user" {
  description = "The user the Ubuntu image creates for the key in ssh_public_key."
  value       = "ubuntu"
}

# D-208: whether the server takes a new provisioning key in place, from the cloud-init document it
# was made with. `ehosctl server up` refuses a new key on a server made before the timer, which
# takes it only when it is made again.
output "provisioning_key_in_place" {
  description = "Whether the server adds a new ssh_public_key in place, through its extended metadata."
  value       = strcontains(base64decode(oci_core_instance.server.metadata["user_data"]), "ehos-provisioning-key")
}

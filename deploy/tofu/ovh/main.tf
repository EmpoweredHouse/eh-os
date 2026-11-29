# D-127: an OVHcloud Public Cloud instance on a network of the installation's own, behind a floating
# IP, described with OpenStack's provider.
#
# NOT YET RUN AGAINST OVHCLOUD. It is validated in CI, and its real run waits with AWS's,
# in eh-os#273; until that run passes, treat it as a draft (docs/INSTALLING.md
# says the same).

# D-127: the credentials are the clouds.yaml entry `os_cloud` names, as OpenStack's own client reads
# it, project included: the provider takes no other project beside an entry. `ehosctl server`
# takes every other OS_* variable out of OpenTofu's environment and hands it the file it checked.
provider "openstack" {
  cloud  = var.os_cloud
  region = var.region
}

locals {
  tags = ["ehos-installation=${var.name}"]
}

# D-127: the project the credentials are scoped to, which `up` records after the first apply. From
# then on any plan whose credentials scope another fails here, before anything is changed. A
# destroy and a targeted refresh read no data source, so before `down`, `tunnel` and `status`
# `ehosctl server` runs a plan that changes nothing, which this condition holds too.
data "openstack_identity_auth_scope_v3" "current" {
  name = "ehos-${var.name}"

  lifecycle {
    postcondition {
      condition     = var.project_id == "" || self.project_id == var.project_id
      error_message = "The credentials scope another project than the one this server was made in (${var.project_id}); name its clouds.yaml entry with --os-cloud."
    }
  }
}

# Canonical's Ubuntu 24.04, as OVHcloud publishes it in every region, the newest of that name. A
# newer one published later does not replace a running server (see `lifecycle` below); a server
# made again takes it.
data "openstack_images_image_v2" "ubuntu" {
  name        = var.image_name
  most_recent = true
  visibility  = "public"
}

# OVHcloud's public network: floating IPs come from it, and the router reaches the internet
# through it.
data "openstack_networking_network_v2" "external" {
  name     = "Ext-Net"
  external = true
}

resource "openstack_networking_network_v2" "this" {
  name           = "ehos-${var.name}"
  admin_state_up = true
  tags           = local.tags
}

resource "openstack_networking_subnet_v2" "this" {
  name       = "ehos-${var.name}"
  network_id = openstack_networking_network_v2.this.id
  cidr       = "10.0.0.0/24"
  ip_version = 4
  tags       = local.tags

  # OVHcloud's resolver, so the first boot's downloads do not depend on what the network's DHCP
  # offers as one.
  dns_nameservers = ["213.186.33.99"]
}

# A floating IP reaches only a port on a network with a router to Ext-Net (OVHcloud's "private
# mode"); the server's own traffic out leaves through it too, from the floating IP.
resource "openstack_networking_router_v2" "this" {
  name                = "ehos-${var.name}"
  admin_state_up      = true
  external_network_id = data.openstack_networking_network_v2.external.id
  tags                = local.tags
}

resource "openstack_networking_router_interface_v2" "this" {
  router_id = openstack_networking_router_v2.this.id
  subnet_id = openstack_networking_subnet_v2.this.id
}

# D-77: the server's only firewall that matters. SSH from the operator's addresses, HTTP and HTTPS
# from anywhere, DNS from anywhere on a server with public certificates (D-158), and ICMP's
# fragmentation-needed, without which a path with a smaller MTU stalls TLS.
# The API server's 6443 is reached through SSH and is never listed here. A new group keeps
# OpenStack's default rules, which admit every egress and nothing in.
resource "openstack_networking_secgroup_v2" "server" {
  name        = "ehos-${var.name}"
  description = "EHOS installation ${var.name}: SSH from the operator, HTTP and HTTPS."
  tags        = local.tags
}

resource "openstack_networking_secgroup_rule_v2" "ssh" {
  for_each = toset(var.ssh_from)

  security_group_id = openstack_networking_secgroup_v2.server.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_ip_prefix  = each.value
}

resource "openstack_networking_secgroup_rule_v2" "web" {
  for_each = toset(["80", "443"])

  security_group_id = openstack_networking_secgroup_v2.server.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = tonumber(each.value)
  port_range_max    = tonumber(each.value)
  remote_ip_prefix  = "0.0.0.0/0"
}

# D-158: acme-dns, on a server with public certificates, answers the console's DNS-01 record over
# UDP and TCP.
resource "openstack_networking_secgroup_rule_v2" "dns" {
  for_each = var.public_certificates ? toset(["udp", "tcp"]) : toset([])

  security_group_id = openstack_networking_secgroup_v2.server.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = each.value
  port_range_min    = 53
  port_range_max    = 53
  remote_ip_prefix  = "0.0.0.0/0"
}

# Type 3, code 4: fragmentation needed. For ICMP, OpenStack reads the port range as type and code.
resource "openstack_networking_secgroup_rule_v2" "path_mtu" {
  security_group_id = openstack_networking_secgroup_v2.server.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "icmp"
  port_range_min    = 3
  port_range_max    = 4
  remote_ip_prefix  = "0.0.0.0/0"
}

# The server's port, in the security group alone: the floating IP is bound to it, so it survives a
# server made again on another port only if this one stays, and it does, as its own resource.
resource "openstack_networking_port_v2" "server" {
  name               = "ehos-${var.name}"
  network_id         = openstack_networking_network_v2.this.id
  security_group_ids = [openstack_networking_secgroup_v2.server.id]
  admin_state_up     = true
  tags               = local.tags

  fixed_ip {
    subnet_id = openstack_networking_subnet_v2.this.id
  }
}

resource "openstack_compute_keypair_v2" "operator" {
  name       = "ehos-${var.name}"
  public_key = var.ssh_public_key
}

# OVHcloud's OpenStack provider has no deletion protection on an instance (ehos-tools#430): the
# Control Panel, the openstack CLI or a `tofu destroy` run by hand removes the server without
# asking. Nova's server lock (`openstack server lock`) refuses deleting it, but the provider cannot
# set or lift it, so `ehosctl server down` could not remove a locked server. `lifecycle
# { prevent_destroy }` would stop OpenTofu alone, `down` included.
resource "openstack_compute_instance_v2" "server" {
  name = "ehos-${var.name}"

  # D-84: another flavor resizes this instance in place, with a restart, keeping its disk, its port
  # and so its address. OpenStack refuses a flavor with a smaller disk before it stops anything.
  flavor_name = var.flavor_name
  image_id    = data.openstack_images_image_v2.ubuntu.id
  key_pair    = openstack_compute_keypair_v2.operator.name
  tags        = local.tags

  # Canonical's image runs cloud-init from the user-data, which installs k3s on the first boot.
  user_data = templatefile("${path.module}/../cloud-init/k3s.yaml.tftpl", {
    k3s_version                    = var.k3s_version
    k3s_install_sha256             = var.k3s_install_sha256
    provisioning_key_from_metadata = false
  })

  network {
    port = openstack_networking_port_v2.server.id
  }

  # The router's interface first: the first boot downloads k3s, which needs a way out.
  depends_on = [openstack_networking_router_interface_v2.this]

  # A newer image or a changed cloud-init document would each replace the server, and everything
  # on it, on the next `up`. They reach a server when it is made again, which `ehosctl server up
  # --replace` asks for explicitly (D-77).
  lifecycle {
    ignore_changes = [image_id, user_data]
  }
}

# D-124: the address stays the installation's across a server made again, as the console's host
# and every application's are derived from it. Released with the rest by `ehosctl server down`.
resource "openstack_networking_floatingip_v2" "server" {
  pool        = data.openstack_networking_network_v2.external.name
  description = "EHOS installation ${var.name}"
  tags        = local.tags
}

resource "openstack_networking_floatingip_associate_v2" "server" {
  floating_ip = openstack_networking_floatingip_v2.server.address
  port_id     = openstack_networking_port_v2.server.id

  depends_on = [openstack_networking_router_interface_v2.this]
}

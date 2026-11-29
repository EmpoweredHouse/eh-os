provider "oci" {
  region              = var.region
  config_file_profile = var.oci_profile
}

locals {
  tags = { "ehos-installation" = var.name }
}

data "oci_identity_availability_domains" "all" {
  compartment_id = var.tenancy_ocid
}

# The newest Ubuntu 24.04 image for Ampere, not the minimal one. A newer image published later does
# not replace a running server (see `lifecycle` below); a server made again takes it.
data "oci_core_images" "ubuntu" {
  compartment_id           = var.tenancy_ocid
  operating_system         = "Canonical Ubuntu"
  operating_system_version = "24.04"
  shape                    = "VM.Standard.A1.Flex"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"

  filter {
    name   = "display_name"
    values = ["^Canonical-Ubuntu-24\\.04-aarch64-"]
    regex  = true
  }
}

resource "oci_core_vcn" "this" {
  compartment_id = var.tenancy_ocid
  display_name   = "ehos-${var.name}"
  cidr_blocks    = ["10.0.0.0/16"]
  dns_label      = "ehos"
  freeform_tags  = local.tags
}

resource "oci_core_internet_gateway" "this" {
  compartment_id = var.tenancy_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "ehos-${var.name}"
  freeform_tags  = local.tags
}

resource "oci_core_route_table" "this" {
  compartment_id = var.tenancy_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "ehos-${var.name}"
  freeform_tags  = local.tags

  route_rules {
    destination       = "0.0.0.0/0"
    destination_type  = "CIDR_BLOCK"
    network_entity_id = oci_core_internet_gateway.this.id
  }
}

# D-77: the server's only firewall that matters. SSH from the operator's addresses, HTTP and HTTPS
# from anywhere, DNS from anywhere on a server with public certificates (D-158), and the ICMP that
# path MTU discovery needs. The API server's 6443 is reached
# through SSH and is never listed here.
resource "oci_core_security_list" "this" {
  compartment_id = var.tenancy_ocid
  vcn_id         = oci_core_vcn.this.id
  display_name   = "ehos-${var.name}"
  freeform_tags  = local.tags

  egress_security_rules {
    destination = "0.0.0.0/0"
    protocol    = "all"
  }

  dynamic "ingress_security_rules" {
    for_each = toset(var.ssh_from)

    content {
      source   = ingress_security_rules.value
      protocol = "6"
      tcp_options {
        min = 22
        max = 22
      }
    }
  }

  dynamic "ingress_security_rules" {
    for_each = toset([80, 443])

    content {
      source   = "0.0.0.0/0"
      protocol = "6"
      tcp_options {
        min = ingress_security_rules.value
        max = ingress_security_rules.value
      }
    }
  }

  # D-158: acme-dns, on a server with public certificates, answers the console's DNS-01 record
  # over UDP and TCP.
  dynamic "ingress_security_rules" {
    for_each = var.public_certificates ? toset(["6", "17"]) : toset([])

    content {
      source   = "0.0.0.0/0"
      protocol = ingress_security_rules.value

      dynamic "tcp_options" {
        for_each = ingress_security_rules.value == "6" ? [53] : []
        content {
          min = tcp_options.value
          max = tcp_options.value
        }
      }

      dynamic "udp_options" {
        for_each = ingress_security_rules.value == "17" ? [53] : []
        content {
          min = udp_options.value
          max = udp_options.value
        }
      }
    }
  }

  # Fragmentation needed: without it, a path with a smaller MTU stalls TLS connections.
  ingress_security_rules {
    source   = "0.0.0.0/0"
    protocol = "1"
    icmp_options {
      type = 3
      code = 4
    }
  }
}

resource "oci_core_subnet" "this" {
  compartment_id    = var.tenancy_ocid
  vcn_id            = oci_core_vcn.this.id
  display_name      = "ehos-${var.name}"
  cidr_block        = "10.0.0.0/24"
  dns_label         = "server"
  route_table_id    = oci_core_route_table.this.id
  security_list_ids = [oci_core_security_list.this.id]
  freeform_tags     = local.tags
}

# Oracle has no deletion protection on an instance (ehos-tools#430): the console, the CLI or a
# `tofu destroy` run by hand removes the server, its boot volume with it, without asking. Only an
# IAM policy that denies INSTANCE_DELETE to whoever should not remove it guards it, which the
# tenancy's administrators keep, not this module. `lifecycle { prevent_destroy }` would stop
# OpenTofu alone, `ehosctl server down` included.
resource "oci_core_instance" "server" {
  compartment_id      = var.tenancy_ocid
  availability_domain = data.oci_identity_availability_domains.all.availability_domains[var.availability_domain].name
  display_name        = "ehos-${var.name}"
  shape               = "VM.Standard.A1.Flex"
  freeform_tags       = local.tags

  # D-84: another size (`up --ocpus --memory-gb`) is set in place; Oracle restarts the instance,
  # keeping its boot volume and its address.
  shape_config {
    ocpus         = var.ocpus
    memory_in_gbs = var.memory_gbs
  }

  # D-124: no ephemeral address; the reserved one below is the server's. Turning it off on a
  # server made before deletes its ephemeral address in place, without replacing the server.
  create_vnic_details {
    subnet_id        = oci_core_subnet.this.id
    assign_public_ip = false
    hostname_label   = "ehos"
  }

  source_details {
    source_type             = "image"
    source_id               = data.oci_core_images.ubuntu.images[0].id
    boot_volume_size_in_gbs = 100
  }

  metadata = {
    ssh_authorized_keys = var.ssh_public_key
    user_data = base64encode(templatefile("${path.module}/../cloud-init/k3s.yaml.tftpl", {
      k3s_version                    = var.k3s_version
      k3s_install_sha256             = var.k3s_install_sha256
      provisioning_key_from_metadata = true
    }))
  }

  # D-208: Oracle sets `ssh_authorized_keys` only when it makes an instance, and changes the
  # extended metadata in place. A timer that cloud-init installs adds a new key from here to the
  # server, so a new provisioning key keeps the server and its disk.
  extended_metadata = {
    ehos-provisioning-key = var.ssh_public_key
  }

  # A newer image or a changed cloud-init document would each replace the server, and everything
  # on it, on the next `up`. They reach a server when it is made again, which `ehosctl server up
  # --replace` asks for explicitly (D-77). A new `ssh_authorized_keys` would too: the provisioning
  # key reaches a server through the extended metadata above, and a server made before that has no
  # timer takes it only when it is made again.
  lifecycle {
    ignore_changes = [source_details[0].source_id, metadata["user_data"], metadata["ssh_authorized_keys"]]
  }
}

# D-124: the server's public address is reserved, so it outlives the server: a server made again
# (`up --replace`, another availability domain) keeps it, as do the console's host, every
# application's, and whatever outside the installation admits it, such as a mail relay or an API
# that registers its callers' addresses. Released with the rest by `ehosctl server down`, as on
# AWS and GCP (D-83).
data "oci_core_vnic_attachments" "server" {
  compartment_id = var.tenancy_ocid
  instance_id    = oci_core_instance.server.id
}

data "oci_core_private_ips" "server" {
  vnic_id = data.oci_core_vnic_attachments.server.vnic_attachments[0].vnic_id
}

resource "oci_core_public_ip" "server" {
  compartment_id = var.tenancy_ocid
  lifetime       = "RESERVED"
  display_name   = "ehos-${var.name}"
  freeform_tags  = local.tags
  # The VNIC's primary private address, the one the server's traffic leaves from. Read once the
  # instance's change is applied, so its ephemeral address is gone before this one takes its place.
  private_ip_id = one([for ip in data.oci_core_private_ips.server.private_ips : ip.id if ip.is_primary])
}

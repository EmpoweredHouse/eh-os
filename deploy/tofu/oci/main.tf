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
# from anywhere, and the ICMP that path MTU discovery needs. The API server's 6443 is reached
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

  create_vnic_details {
    subnet_id        = oci_core_subnet.this.id
    assign_public_ip = true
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
      k3s_version        = var.k3s_version
      k3s_install_sha256 = var.k3s_install_sha256
    }))
  }

  # A newer image or a changed cloud-init document would each replace the server, and everything
  # on it, on the next `up`. They reach a server when it is made again, which `mix ehos.server up
  # --replace` asks for explicitly (D-77).
  lifecycle {
    ignore_changes = [source_details[0].source_id, metadata["user_data"]]
  }
}

# D-83: a Compute Engine e2-standard-2 in a VPC network of the installation's own, with a static
# external address.
#
# NOT YET RUN AGAINST GCP. It is validated in CI, and its real run is an issue of Stage 12; until
# that run passes, treat it as a draft (docs/INSTALLING.md says the same).

provider "google" {
  project = var.project
  region  = var.region

  default_labels = local.labels
}

locals {
  labels = { "ehos-installation" = var.name }
}

# The region's zones in name order, whatever their health today, so an availability_domain index
# names the same zone on every run.
data "google_compute_zones" "all" {
  region = var.region
}

# The newest image of Canonical's Ubuntu 24.04 family for x86. A newer one published later does not
# replace a running server (see `lifecycle` below); a server made again takes it.
data "google_compute_image" "ubuntu" {
  project = "ubuntu-os-cloud"
  family  = "ubuntu-2404-lts-amd64"
}

resource "google_compute_network" "this" {
  name                    = "ehos-${var.name}"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "this" {
  name          = "ehos-${var.name}"
  network       = google_compute_network.this.id
  region        = var.region
  ip_cidr_range = "10.0.0.0/24"
}

# D-77: the server's only firewall that matters. SSH from the operator's addresses, HTTP and HTTPS
# from anywhere, DNS from anywhere on a server with public certificates (D-158), and the ICMP that
# path MTU discovery needs. The API server's 6443 is reached
# through SSH and is never listed here. Egress is open by GCP's implied rule.
resource "google_compute_firewall" "ssh" {
  name          = "ehos-${var.name}-ssh"
  network       = google_compute_network.this.id
  source_ranges = var.ssh_from
  target_tags   = ["ehos-${var.name}"]

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }
}

resource "google_compute_firewall" "web" {
  name          = "ehos-${var.name}-web"
  network       = google_compute_network.this.id
  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["ehos-${var.name}"]

  allow {
    protocol = "tcp"
    ports    = ["80", "443"]
  }

  # Fragmentation needed: without it, a path with a smaller MTU stalls TLS connections. GCP's
  # firewall cannot narrow ICMP to that type, as AWS's and Oracle's can, so every ICMP type is
  # admitted; none of them reaches anything but the kernel.
  allow {
    protocol = "icmp"
  }
}

# D-158: acme-dns, on a server with public certificates, answers the console's DNS-01 record over
# UDP and TCP.
resource "google_compute_firewall" "dns" {
  count = var.public_certificates ? 1 : 0

  name          = "ehos-${var.name}-dns"
  network       = google_compute_network.this.id
  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["ehos-${var.name}"]

  allow {
    protocol = "udp"
    ports    = ["53"]
  }

  allow {
    protocol = "tcp"
    ports    = ["53"]
  }
}

# The address stays the server's across a stop and a start, as the console's host and every
# application's are derived from it. Released with the rest by `ehosctl server down`.
resource "google_compute_address" "server" {
  name   = "ehos-${var.name}"
  region = var.region
}

resource "google_compute_instance" "server" {
  name         = "ehos-${var.name}"
  machine_type = var.machine_type
  zone         = sort(data.google_compute_zones.all.names)[var.availability_domain]
  tags         = ["ehos-${var.name}"]

  # D-84: another machine type is set in place, which Compute Engine does only on a stopped
  # instance. Without this the apply fails rather than stopping it; with it the server restarts,
  # keeping its disk and its static address.
  allow_stopping_for_update = true

  # Compute Engine refuses deleting the server, from its console, gcloud or a `tofu destroy` run by
  # hand, until `ehosctl server down`, or `up --replace` replacing it, lifts it with an apply that
  # changes nothing else (ehos-tools#430). A `tofu destroy` by hand still removes what does not
  # depend on the server before it is refused on the server. The disk goes with the instance; the
  # static address has no protection of its own.
  deletion_protection = var.deletion_protection

  boot_disk {
    initialize_params {
      image = data.google_compute_image.ubuntu.self_link
      size  = var.disk_gb
      type  = "pd-balanced"
    }
  }

  network_interface {
    subnetwork = google_compute_subnetwork.this.id

    access_config {
      nat_ip = google_compute_address.server.address
    }
  }

  # Canonical's image runs cloud-init from `user-data`, and its guest agent writes `ssh-keys` for
  # the `ubuntu` user. Project-wide keys and OS Login are off on this instance, so only the
  # operator's key logs in, whatever the project allows elsewhere.
  metadata = {
    ssh-keys               = "ubuntu:${var.ssh_public_key}"
    block-project-ssh-keys = "TRUE"
    enable-oslogin         = "FALSE"
    user-data = templatefile("${path.module}/../cloud-init/k3s.yaml.tftpl", {
      k3s_version        = var.k3s_version
      k3s_install_sha256 = var.k3s_install_sha256
    })
  }

  # No `service_account` block: the instance has none, so nothing on the server, a pod included,
  # can act on the project through the metadata server's tokens (D-83, #215).

  shielded_instance_config {
    enable_secure_boot          = true
    enable_vtpm                 = true
    enable_integrity_monitoring = true
  }

  # A newer image or a changed cloud-init document would each replace the server, and everything
  # on it, on the next `up`. They reach a server when it is made again, which `ehosctl server up
  # --replace` asks for explicitly (D-77).
  lifecycle {
    ignore_changes = [boot_disk[0].initialize_params[0].image, metadata["user-data"]]
  }
}

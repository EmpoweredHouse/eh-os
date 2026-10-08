variable "name" {
  description = "The installation's name: it names the server and labels every resource."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,14}[a-z0-9]$", var.name))
    error_message = "The name is 2 to 16 lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "project" {
  description = "The GCP project, with Compute Engine enabled and billing on."
  type        = string
}

variable "region" {
  description = "The GCP region (D-83: europe-west3, Frankfurt, unless the client needs another)."
  type        = string
  default     = "europe-west3"
}

variable "availability_domain" {
  description = "Which of the region's zones, from 0, in name order."
  type        = number
  default     = 0
  validation {
    condition     = var.availability_domain >= 0 && floor(var.availability_domain) == var.availability_domain
    error_message = "availability_domain is a zone's index in the region, from 0."
  }
}

variable "machine_type" {
  description = "The Compute Engine machine type (D-83: e2-standard-2, 2 vCPUs and 8 GB; D-84: `up --instance-type`). An x86 type, as the image is."
  type        = string
  default     = "e2-standard-2"

  # Compute Engine's Arm series (Ampere's T2A, Google's Axion C4A and N4A) cannot boot the amd64
  # image the module takes, and the series that take only Hyperdisk (C4, C4D, N4, N4D, X4) cannot
  # have its pd-balanced disk. Either would fail only once the instance is stopped to resize it.
  validation {
    condition     = !can(regex("^(t2a|c4a|n4a|c4|c4d|n4|n4d|x4)-", var.machine_type))
    error_message = "machine_type is an x86 type that takes a pd-balanced disk: not T2A, C4A or N4A (Arm), nor C4, C4D, N4, N4D or X4 (Hyperdisk only)."
  }
}

variable "disk_gb" {
  description = "The boot disk's size in GB."
  type        = number
  default     = 30
}

variable "ssh_public_key" {
  description = "The public key the operator logs in with, as the `ubuntu` user."
  type        = string
}

variable "ssh_from" {
  description = "The addresses SSH is admitted from, as CIDR blocks. Nothing else reaches port 22."
  type        = list(string)

  validation {
    condition     = length(var.ssh_from) > 0 && alltrue([for cidr in var.ssh_from : can(cidrnetmask(cidr)) && !endswith(cidr, "/0")])
    error_message = "ssh_from lists one or more IPv4 CIDR blocks, none of them the whole internet."
  }
}

variable "k3s_version" {
  description = "The k3s release to install: the one the local cluster pins in deploy/k3d/ehos.yaml."
  type        = string
  default     = "v1.36.4+k3s1"
}

variable "k3s_install_sha256" {
  description = "SHA-256 of install.sh at the tag of k3s_version; the server refuses any other script."
  type        = string
  default     = "46177d4c99440b4c0311b67233823a8e8a2fc09693f6c89af1a7161e152fbfad"
}

variable "state_passphrase" {
  description = "Encrypts the state and plans (EHOS_STATE_PASSPHRASE). At least 16 characters."
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.state_passphrase) >= 16
    error_message = "The state passphrase is at least 16 characters."
  }
}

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

  # Only the general-purpose and compute-optimized x86 series that take the module's pd-balanced
  # disk: Compute Engine's Arm series cannot boot the amd64 image, and its newer series take only
  # Hyperdisk. Either would fail only once the instance is stopped to resize it, leaving it stopped.
  validation {
    condition     = can(regex("^(e2|n1|n2|n2d|t2d|c2|c2d|c3|c3d)-", var.machine_type))
    error_message = "machine_type is of a series that boots the amd64 image from a pd-balanced disk: E2, N1, N2, N2D, T2D, C2, C2D, C3 or C3D."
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
  description = "The addresses SSH is admitted from, as CIDR blocks of /16 or narrower. Nothing else reaches port 22."
  type        = list(string)

  # SSH is the one way to administer the server, so a block wider than a company's own network is
  # refused: `/1` would admit half of the internet (#1487). `ehosctl` refuses the same widths.
  validation {
    condition     = length(var.ssh_from) > 0 && alltrue([for cidr in var.ssh_from : can(cidrnetmask(cidr)) && !strcontains(cidr, ":") && try(tonumber(split("/", cidr)[1]) >= 16, false)])
    error_message = "ssh_from lists one or more IPv4 CIDR blocks, each /16 or narrower."
  }
}

variable "public_certificates" {
  description = "Whether the installation gets its certificates from Let's Encrypt (D-158): its acme-dns then answers DNS on port 53, over UDP and TCP, from anywhere."
  type        = bool
  default     = false
}

variable "k3s_version" {
  description = "The k3s release to install: the one the local cluster runs, which ehos_platform pins."
  type        = string
  default     = "v1.37.1+k3s1"
}

variable "k3s_install_sha256" {
  description = "SHA-256 of install.sh at the tag of k3s_version; the server refuses any other script."
  type        = string
  default     = "ed01f89fd977bf20ac1516bbebf8370bf3ddbaa55dac8aba610956a4c78cc00b"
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

variable "deletion_protection" {
  description = "Whether Compute Engine refuses deleting the server (ehos-tools#430). Only `ehosctl server down`, and `up --replace` replacing the server, set it false, for the apply that lifts it before they remove the server; nothing else should."
  type        = bool
  default     = true
}

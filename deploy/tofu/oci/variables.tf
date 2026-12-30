variable "name" {
  description = "The installation's name: it names the server and tags every resource."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,14}[a-z0-9]$", var.name))
    error_message = "The name is 2 to 16 lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "tenancy_ocid" {
  description = "The tenancy, from ~/.oci/config. Every resource is made in its root compartment."
  type        = string
}

variable "region" {
  description = "The tenancy's home region, where Always Free resources exist."
  type        = string
}

variable "oci_profile" {
  description = "The profile in ~/.oci/config the provider signs requests with."
  type        = string
  default     = "DEFAULT"
}

variable "availability_domain" {
  description = "Which of the region's availability domains, from 0. Another one may have Ampere capacity when the first has none."
  type        = number
  default     = 0
  validation {
    condition     = var.availability_domain >= 0 && floor(var.availability_domain) == var.availability_domain
    error_message = "availability_domain is an index in the region, from 0."
  }
}

variable "ocpus" {
  description = "OCPUs of the server. Always Free covers 2 Ampere OCPUs in all, across every server in the tenancy (D-84)."
  type        = number
  default     = 2

  validation {
    condition     = var.ocpus >= 1 && floor(var.ocpus) == var.ocpus
    error_message = "ocpus is a whole number from 1."
  }
}

variable "memory_gbs" {
  description = "Memory of the server in GB. Always Free covers 12 GB of Ampere memory in all, across every server in the tenancy (D-84)."
  type        = number
  default     = 12

  # An Ampere flex shape takes from 1 to 64 GB for each OCPU.
  validation {
    condition     = floor(var.memory_gbs) == var.memory_gbs && var.memory_gbs >= var.ocpus && var.memory_gbs <= 64 * var.ocpus
    error_message = "memory_gbs is a whole number of GB, from 1 to 64 for each OCPU."
  }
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

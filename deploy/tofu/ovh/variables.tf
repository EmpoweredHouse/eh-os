variable "name" {
  description = "The installation's name: it names the server and tags every resource."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,14}[a-z0-9]$", var.name))
    error_message = "The name is 2 to 16 lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "os_cloud" {
  description = "The entry in clouds.yaml (~/.config/openstack/clouds.yaml) the provider authenticates with: an OVHcloud Public Cloud project's OpenStack user or application credential."
  type        = string
  default     = "ovh"
}

variable "region" {
  description = "The OpenStack region (D-127: GRA11, Gravelines, unless the client needs another)."
  type        = string
  default     = "GRA11"
}

variable "project_id" {
  description = "The project the server was made in, which `up` records after the first apply; a plan scoped to any other fails. Empty before then."
  type        = string
  default     = ""

  validation {
    condition     = var.project_id == "" || can(regex("^[0-9a-f]{32}$", var.project_id))
    error_message = "project_id is empty or an OpenStack project ID, 32 hexadecimal digits."
  }
}

# The regions D-127 names have a single availability zone, which OpenStack picks; the variable is
# kept so that every module takes the same ones.
variable "availability_domain" {
  description = "Which availability zone, from 0. OVHcloud's one-zone regions have only 0."
  type        = number
  default     = 0
  validation {
    condition     = var.availability_domain == 0
    error_message = "OVHcloud's regions here have one availability zone: availability_domain is 0."
  }
}

variable "flavor_name" {
  description = "The instance's flavor (D-127: d2-8, 4 vCores and 8 GB; D-84: `up --instance-type`). An x86 flavor, as the image is. Classic flavors resize to larger ones only."
  type        = string
  default     = "d2-8"
}

variable "image_name" {
  description = "The name of OVHcloud's public image the server is made from, the newest of that name."
  type        = string
  default     = "Ubuntu 24.04"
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

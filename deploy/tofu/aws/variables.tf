variable "name" {
  description = "The installation's name: it names the server and tags every resource."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,14}[a-z0-9]$", var.name))
    error_message = "The name is 2 to 16 lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "region" {
  description = "The AWS region (D-83: eu-central-1, Frankfurt, unless the client needs another)."
  type        = string
  default     = "eu-central-1"
}

variable "aws_profile" {
  description = "The profile in ~/.aws the provider signs requests with, SSO included."
  type        = string
  default     = "default"
}

variable "aws_account_id" {
  description = "The account the server was made in, which `up` records after the first apply; the provider refuses any other. Empty before then."
  type        = string
  default     = ""

  validation {
    condition     = var.aws_account_id == "" || can(regex("^[0-9]{12}$", var.aws_account_id))
    error_message = "aws_account_id is empty or a 12-digit AWS account ID."
  }
}

variable "availability_domain" {
  description = "Which of the region's availability zones, from 0, in name order."
  type        = number
  default     = 0
  validation {
    condition     = var.availability_domain >= 0 && floor(var.availability_domain) == var.availability_domain
    error_message = "availability_domain is a zone's index in the region, from 0."
  }
}

variable "instance_type" {
  description = "The EC2 instance type (D-83: t4g.large, Graviton, 2 vCPUs and 8 GB; D-84: `up --instance-type`). An arm64 type, as the image is, which the instance's precondition checks."
  type        = string
  default     = "t4g.large"
}

variable "disk_gb" {
  description = "The root volume's size in GB."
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
  description = "Whether AWS refuses terminating the server from its console, API or CLI (ehos-tools#430). The instance's `force_destroy` has OpenTofu's provider turn it off before it terminates the server, so only `ehosctl server down`'s destroy sets this false, where it changes nothing."
  type        = bool
  default     = true
}

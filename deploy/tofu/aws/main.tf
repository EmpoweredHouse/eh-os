# D-83: an EC2 Graviton instance in a VPC of the installation's own, with an Elastic IP.
#
# NOT YET RUN AGAINST AWS. It is validated in CI, and its real run is an issue of Stage 12; until
# that run passes, treat it as a draft (docs/INSTALLING.md says the same).

provider "aws" {
  region  = var.region
  profile = var.aws_profile

  # D-83: once `up` has recorded the account the server was made in, the provider refuses any
  # other, whatever the profile resolves to then.
  allowed_account_ids = var.aws_account_id == "" ? null : [var.aws_account_id]

  default_tags {
    tags = local.tags
  }
}

locals {
  tags = { "ehos-installation" = var.name }
}

data "aws_caller_identity" "current" {}

# The region's own zones, never a Local Zone the account opted into, that offer the instance type,
# whatever their health today, so an availability_domain index names the same zone on every run.
data "aws_availability_zones" "all" {
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_ec2_instance_type_offerings" "server" {
  location_type = "availability-zone"

  filter {
    name   = "instance-type"
    values = [var.instance_type]
  }
}

data "aws_ec2_instance_type" "server" {
  instance_type = var.instance_type
}

locals {
  zones = sort(setintersection(
    data.aws_availability_zones.all.names,
    data.aws_ec2_instance_type_offerings.server.locations
  ))
}

# Canonical publishes the current Ubuntu 24.04 image for each architecture in a public SSM
# parameter, so the AMI is Canonical's and the newest. A newer one published later does not
# replace a running server (see `lifecycle` below); a server made again takes it.
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}

resource "aws_vpc" "this" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "ehos-${var.name}" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "ehos-${var.name}" }
}

resource "aws_subnet" "this" {
  vpc_id            = aws_vpc.this.id
  cidr_block        = "10.0.0.0/24"
  availability_zone = local.zones[var.availability_domain]
  tags              = { Name = "ehos-${var.name}" }
}

resource "aws_route_table" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "ehos-${var.name}" }

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }
}

resource "aws_route_table_association" "this" {
  subnet_id      = aws_subnet.this.id
  route_table_id = aws_route_table.this.id
}

# D-77: the server's only firewall that matters. SSH from the operator's addresses, HTTP and HTTPS
# from anywhere, DNS from anywhere on a server with public certificates (D-158), and the ICMP that
# path MTU discovery needs. The API server's 6443 is reached
# through SSH and is never listed here.
resource "aws_security_group" "this" {
  name        = "ehos-${var.name}"
  description = "EHOS installation ${var.name}: SSH from the operator, HTTP and HTTPS from anywhere"
  vpc_id      = aws_vpc.this.id
  tags        = { Name = "ehos-${var.name}" }
}

resource "aws_vpc_security_group_ingress_rule" "ssh" {
  for_each = toset(var.ssh_from)

  security_group_id = aws_security_group.this.id
  cidr_ipv4         = each.value
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
}

resource "aws_vpc_security_group_ingress_rule" "web" {
  for_each = toset(["80", "443"])

  security_group_id = aws_security_group.this.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = tonumber(each.value)
  to_port           = tonumber(each.value)
}

# D-158: acme-dns, on a server with public certificates, answers the console's DNS-01 record over
# UDP and TCP.
resource "aws_vpc_security_group_ingress_rule" "dns" {
  for_each = var.public_certificates ? toset(["udp", "tcp"]) : toset([])

  security_group_id = aws_security_group.this.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = each.value
  from_port         = 53
  to_port           = 53
}

# Fragmentation needed: without it, a path with a smaller MTU stalls TLS connections.
resource "aws_vpc_security_group_ingress_rule" "fragmentation_needed" {
  security_group_id = aws_security_group.this.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "icmp"
  from_port         = 3
  to_port           = 4
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.this.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# EC2 writes a key into the server at its first boot only, so a new key needs a new server. The
# digest of the key itself, its type and its data but not its comment, is in the key pair's name:
# a new key changes the instance's key_name, so the plan shows the server replaced, which `up`
# refuses without --replace; a new comment on the same key changes nothing.
resource "aws_key_pair" "operator" {
  key_name   = "ehos-${var.name}-${substr(sha256(join(" ", slice(split(" ", trimspace(var.ssh_public_key)), 0, 2))), 0, 12)}"
  public_key = var.ssh_public_key
}

resource "aws_instance" "server" {
  ami                    = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.this.id
  vpc_security_group_ids = [aws_security_group.this.id]
  key_name               = aws_key_pair.operator.key_name
  tags                   = { Name = "ehos-${var.name}" }

  # Termination protection: AWS refuses terminating the server from its console, its API or its
  # CLI (ehos-tools#430). `force_destroy`, which lives in OpenTofu's state alone, has the provider
  # turn it off before it terminates the instance; without it the provider would not, and a
  # destroy would release the Elastic IP and remove the rules, then stop at the server, leaving it
  # running unreachable. So `ehosctl server down` needs no step of its own on AWS, and a `tofu
  # destroy` run by hand is not stopped either. The volume goes with the instance and the Elastic
  # IP is released with it; neither has a protection of its own.
  disable_api_termination = var.deletion_protection
  force_destroy           = true

  # A public address from the start, so the first boot reaches the internet before the Elastic IP
  # is attached, which replaces it.
  associate_public_ip_address = true

  # Standard credits: past its baseline (30% of each vCPU) the instance slows down rather than
  # billing extra CPU no one would notice, a crash loop's included. It starts with no credits, so
  # the first boot and the first install run at that baseline, slower than they could. Only a
  # burstable type (T4g) has credits; another (D-84: `up --instance-type`) has none to set.
  dynamic "credit_specification" {
    for_each = data.aws_ec2_instance_type.server.burstable_performance_supported ? [1] : []

    content {
      cpu_credits = "standard"
    }
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.disk_gb
    encrypted             = true
    delete_on_termination = true
  }

  # IMDSv2 only, with a hop limit of 1: the host reads its metadata, and a pod, one hop further
  # behind k3s's bridge, cannot (D-83; #215 asks the same of every provider).
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  user_data_base64 = base64encode(templatefile("${path.module}/../cloud-init/k3s.yaml.tftpl", {
    k3s_version                    = var.k3s_version
    k3s_install_sha256             = var.k3s_install_sha256
    provisioning_key_from_metadata = false
  }))

  # A newer image or a changed cloud-init document would each replace the server, and everything
  # on it, on the next `up`. They reach a server when it is made again, which `ehosctl server up
  # --replace` asks for explicitly (D-77).
  lifecycle {
    ignore_changes = [ami, user_data_base64]

    # D-84: the AMI is Canonical's for arm64, so another type is a Graviton one. Another type of
    # the same architecture is set in place: the provider stops the instance, changes it and
    # starts it, and the Elastic IP and the volume stay.
    precondition {
      condition     = contains(data.aws_ec2_instance_type.server.supported_architectures, "arm64")
      error_message = "The instance type is not arm64, and the image is: choose a Graviton type, such as t4g.large or m7g.large."
    }
  }
}

# The address stays the server's across a stop and a start, as the console's host and every
# application's are derived from it. Released with the rest by `ehosctl server down`.
resource "aws_eip" "server" {
  domain   = "vpc"
  instance = aws_instance.server.id
  tags     = { Name = "ehos-${var.name}" }

  depends_on = [aws_internet_gateway.this]
}

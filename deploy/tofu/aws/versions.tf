# D-77, D-83: one installation's server in AWS, made and removed by `mix ehos.server`, which
# passes the variables in variables.tf and keeps the state outside the repository.

terraform {
  required_version = "~> 1.13.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.66.0"
    }
  }

  # The state's path is given at `tofu init` (`-backend-config=path=…`), in the installation's
  # directory under ~/.ehos.
  backend "local" {}

  # The state records every resource's attributes in plain text otherwise. A state or plan that is
  # not encrypted is refused, so a missing passphrase cannot write one.
  encryption {
    key_provider "pbkdf2" "passphrase" {
      passphrase = var.state_passphrase
    }

    method "aes_gcm" "passphrase" {
      keys = key_provider.pbkdf2.passphrase
    }

    state {
      method   = method.aes_gcm.passphrase
      enforced = true
    }

    plan {
      method   = method.aes_gcm.passphrase
      enforced = true
    }
  }
}

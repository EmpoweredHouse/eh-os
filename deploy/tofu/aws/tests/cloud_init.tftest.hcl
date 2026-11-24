# #1839: the cloud-init document the server boots with turns off SSH password login and root
# login itself, whatever the image's defaults. The provider is a mock: the document is rendered
# in the plan, before anything is asked of a cloud.
mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["eu-central-1a"]
    }
  }

  mock_data "aws_ec2_instance_type_offerings" {
    defaults = {
      locations = ["eu-central-1a"]
    }
  }

  mock_data "aws_ec2_instance_type" {
    defaults = {
      supported_architectures = ["arm64"]
    }
  }
}

variables {
  name             = "trial"
  ssh_public_key   = "ssh-ed25519 AAAA test"
  state_passphrase = "a passphrase of sixteen"
  ssh_from         = ["192.0.2.4/32"]
}

run "turns_off_ssh_password_and_root_login" {
  command = plan

  assert {
    condition     = lookup(yamldecode(base64decode(aws_instance.server.user_data_base64)), "ssh_pwauth", null) == false
    error_message = "The cloud-init document does not set ssh_pwauth: false."
  }

  assert {
    condition     = lookup(yamldecode(base64decode(aws_instance.server.user_data_base64)), "disable_root", null) == true
    error_message = "The cloud-init document does not set disable_root: true."
  }
}

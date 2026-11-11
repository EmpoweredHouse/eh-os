# #1487: the module refuses an SSH block wider than /16, as `ehosctl server up --ssh-from` does.
# The provider is a mock: a refused block fails the plan before anything is asked of a cloud.
mock_provider "oci" {}

variables {
  name             = "trial"
  tenancy_ocid     = "ocid1.tenancy.oc1..test"
  region           = "eu-frankfurt-1"
  ssh_public_key   = "ssh-ed25519 AAAA test"
  state_passphrase = "a passphrase of sixteen"
}

run "refuses_an_ipv6_block" {
  command = plan

  variables {
    ssh_from = ["2001:db8::/32"]
  }

  expect_failures = [var.ssh_from]
}

run "refuses_a_block_wider_than_16" {
  command = plan

  variables {
    ssh_from = ["192.0.2.4/32", "172.16.0.0/15"]
  }

  expect_failures = [var.ssh_from]
}

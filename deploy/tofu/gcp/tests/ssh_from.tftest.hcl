# #1487: the module refuses an SSH block wider than /16, as `ehosctl server up --ssh-from` does.
# The provider is a mock: a refused block fails the plan before anything is asked of a cloud, and
# an admitted one plans against the mock alone.
mock_provider "google" {
  mock_data "google_compute_zones" {
    defaults = {
      names = ["europe-west3-a"]
    }
  }
}

variables {
  name             = "trial"
  project          = "trial-project"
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

# A rule that refused /16, or every block, would pass the run above.
run "admits_a_block_of_16_or_narrower" {
  command = plan

  variables {
    ssh_from = ["192.0.2.4/32", "172.16.0.0/16"]
  }
}

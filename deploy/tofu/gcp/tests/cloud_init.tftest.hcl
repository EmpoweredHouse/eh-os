# #1839: the cloud-init document the server boots with turns off SSH password login and root
# login itself, whatever the image's defaults. The provider is a mock: the document is rendered
# in the plan, before anything is asked of a cloud.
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
  ssh_from         = ["192.0.2.4/32"]
}

run "turns_off_ssh_password_and_root_login" {
  command = plan

  assert {
    condition     = lookup(yamldecode(google_compute_instance.server.metadata["user-data"]), "ssh_pwauth", null) == false
    error_message = "The cloud-init document does not set ssh_pwauth: false."
  }

  assert {
    condition     = lookup(yamldecode(google_compute_instance.server.metadata["user-data"]), "disable_root", null) == true
    error_message = "The cloud-init document does not set disable_root: true."
  }
}

# #1839: the cloud-init document the server boots with turns off SSH password login and root
# login itself, whatever the image's defaults. The provider is a mock: the document is rendered
# in the plan, before anything is asked of a cloud.
mock_provider "oci" {
  # The instance reads one availability domain and one image. OpenTofu requires every attribute of
  # a mocked object; those the module does not read are null.
  mock_data "oci_identity_availability_domains" {
    defaults = {
      availability_domains = [{
        id             = "ad-1"
        name           = "Uocm:EU-FRANKFURT-1-AD-1"
        compartment_id = null
      }]
    }
  }

  mock_data "oci_core_images" {
    defaults = {
      images = [{
        id                       = "ocid1.image.oc1..test"
        agent_features           = null
        base_image_id            = null
        billable_size_in_gbs     = null
        compartment_id           = null
        create_image_allowed     = null
        defined_tags             = null
        display_name             = null
        freeform_tags            = null
        image_source_details     = null
        instance_id              = null
        launch_mode              = null
        launch_options           = null
        listing_type             = null
        operating_system         = null
        operating_system_version = null
        size_in_mbs              = null
        state                    = null
        time_created             = null
      }]
    }
  }
}

variables {
  name             = "trial"
  tenancy_ocid     = "ocid1.tenancy.oc1..test"
  region           = "eu-frankfurt-1"
  ssh_public_key   = "ssh-ed25519 AAAA test"
  state_passphrase = "a passphrase of sixteen"
  ssh_from         = ["192.0.2.4/32"]
}

run "turns_off_ssh_password_and_root_login" {
  command = plan

  assert {
    condition     = lookup(yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])), "ssh_pwauth", null) == false
    error_message = "The cloud-init document does not set ssh_pwauth: false."
  }

  assert {
    condition     = lookup(yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])), "disable_root", null) == true
    error_message = "The cloud-init document does not set disable_root: true."
  }
}

# D-208: the provisioning key is in the extended metadata too, which Oracle changes in place, and
# the document installs the timer that adds a new key from there to the server.
run "takes_a_new_provisioning_key_in_place" {
  command = plan

  assert {
    condition     = oci_core_instance.server.extended_metadata["ehos-provisioning-key"] == var.ssh_public_key
    error_message = "The extended metadata does not hold the provisioning key."
  }

  assert {
    condition = contains(
      [for file in yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])).write_files : file.path],
      "/usr/local/sbin/ehos-provisioning-key"
    )
    error_message = "The cloud-init document does not install the script that adds a new provisioning key."
  }

  assert {
    condition = contains(
      yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])).runcmd,
      ["systemctl", "enable", "--now", "ehos-provisioning-key.timer"]
    )
    error_message = "The cloud-init document does not start the timer."
  }

  assert {
    condition     = output.provisioning_key_in_place
    error_message = "A new server does not say that it takes a new provisioning key in place."
  }
}

# D-241: the scheduler leaves 1Gi of the server's memory to k3s and the system. The assertion reads
# the configuration file as k3s does: YAML inside the document's YAML.
run "reserves_memory_for_k3s_and_the_system" {
  command = plan

  assert {
    condition = contains(
      lookup(
        yamldecode(one([
          for file in yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])).write_files :
          file.content if file.path == "/etc/rancher/k3s/config.yaml"
        ])),
        "kubelet-arg", []
      ),
      "system-reserved=memory=1Gi"
    )
    error_message = "k3s's configuration does not reserve 1Gi of memory: kubelet-arg has no system-reserved=memory=1Gi."
  }
}

# D-241 (#952): the kubelet evicts pods when less than 100Mi is available. The argument replaces the
# thresholds k3s sets itself, so it names k3s's two for the disks as well.
run "evicts_pods_before_memory_runs_out" {
  command = plan

  assert {
    condition = contains(
      lookup(
        yamldecode(one([
          for file in yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])).write_files :
          file.content if file.path == "/etc/rancher/k3s/config.yaml"
        ])),
        "kubelet-arg", []
      ),
      "eviction-hard=memory.available<100Mi,imagefs.available<5%,nodefs.available<5%"
    )
    error_message = "k3s's configuration does not set the memory eviction threshold of 100Mi beside k3s's own for the disks: kubelet-arg has no such eviction-hard."
  }
}

# D-241 (#952): after an eviction the only node refuses new pods for 5 minutes. This admission plugin
# has it take a pod that requests memory or CPU. The argument replaces the plugin k3s turns on
# itself, so it names that one as well.
run "starts_new_pods_after_an_eviction" {
  command = plan

  assert {
    condition = contains(
      lookup(
        yamldecode(one([
          for file in yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])).write_files :
          file.content if file.path == "/etc/rancher/k3s/config.yaml"
        ])),
        "kube-apiserver-arg", []
      ),
      "enable-admission-plugins=NodeRestriction,PodTolerationRestriction"
    )
    error_message = "k3s's configuration does not turn on PodTolerationRestriction beside k3s's own NodeRestriction: kube-apiserver-arg has no such enable-admission-plugins."
  }
}

# #952: each eviction leaves a pod that has ended, and Kubernetes removes them only past 12500.
run "removes_ended_pods" {
  command = plan

  assert {
    condition = contains(
      lookup(
        yamldecode(one([
          for file in yamldecode(base64decode(oci_core_instance.server.metadata["user_data"])).write_files :
          file.content if file.path == "/etc/rancher/k3s/config.yaml"
        ])),
        "kube-controller-manager-arg", []
      ),
      "terminated-pod-gc-threshold=200"
    )
    error_message = "k3s's configuration does not bound the pods that have ended: kube-controller-manager-arg has no terminated-pod-gc-threshold=200."
  }
}

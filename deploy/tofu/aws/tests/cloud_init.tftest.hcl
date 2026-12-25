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

# D-241: the scheduler leaves 1Gi of the server's memory to k3s and the system. The assertion reads
# the configuration file as k3s does: YAML inside the document's YAML.
run "reserves_memory_for_k3s_and_the_system" {
  command = plan

  assert {
    condition = contains(
      lookup(
        yamldecode(one([
          for file in yamldecode(base64decode(aws_instance.server.user_data_base64)).write_files :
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
          for file in yamldecode(base64decode(aws_instance.server.user_data_base64)).write_files :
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
          for file in yamldecode(base64decode(aws_instance.server.user_data_base64)).write_files :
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
          for file in yamldecode(base64decode(aws_instance.server.user_data_base64)).write_files :
          file.content if file.path == "/etc/rancher/k3s/config.yaml"
        ])),
        "kube-controller-manager-arg", []
      ),
      "terminated-pod-gc-threshold=200"
    )
    error_message = "k3s's configuration does not bound the pods that have ended: kube-controller-manager-arg has no terminated-pod-gc-threshold=200."
  }
}

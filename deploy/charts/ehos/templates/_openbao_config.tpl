{{/*
D-99, D-116, D-159: each account's policy in OpenBao, as self-initialisation writes it on the first
start, and as `ehos-openbao-policies` holds it for an installation made before a change to it
(docs/INSTALLING.md).
*/}}
{{- define "ehos.openbaoPolicy" -}}
{{- if eq .for "governance" }}
path "ehos/data/*" {
  capabilities = ["create", "update"]
}
path "ehos/metadata/*" {
  capabilities = ["delete"]
}
# D-116: a person's session's credential, issued, lengthened and ended. A lease's path in
# the request is not its ID, which the body names, so the two lease paths are not narrowed.
path "database/creds/*" {
  capabilities = ["read"]
}
path "sys/leases/renew" {
  capabilities = ["update"]
}
path "sys/leases/revoke" {
  capabilities = ["update"]
}
{{- else if eq .for "operator" }}
path "ehos/data/*" {
  capabilities = ["read"]
}
# D-116: each instance's connection and each binding's two roles, and every credential
# issued on a role revoked when its binding goes.
path "database/config/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}
path "database/roles/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}
path "sys/leases/revoke-prefix/database/creds/*" {
  capabilities = ["update", "sudo"]
}
# D-159: each managing role's password, kept once and read back; never replaced.
path "ehos-operator/data/instances/*" {
  capabilities = ["create", "read"]
}
{{- else if eq .for "admin" }}
path "sys/storage/raft/snapshot" {
  capabilities = ["read", "update", "sudo"]
}
path "sys/storage/raft/snapshot-force" {
  capabilities = ["update", "sudo"]
}
path "sys/policies/acl/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}
path "sys/mounts/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}
path "sys/auth/*" {
  capabilities = ["create", "read", "update", "delete", "sudo"]
}
path "auth/kubernetes/*" {
  capabilities = ["create", "read", "update", "delete", "list"]
}
# D-159: a managing role's password copied from its Secret, for an instance made before
# it was kept here, or where the two differ; never read.
path "ehos-operator/data/instances/*" {
  capabilities = ["create", "update"]
}
# Ending its own session; its tokens carry no `default` policy, which would allow it.
path "auth/token/revoke-self" {
  capabilities = ["update"]
}
{{- end }}
{{- end -}}

{{/*
D-99: OpenBao's configuration, which its ConfigMap holds and whose checksum restarts it when it
changes. `$name`, `$namespace`, the seal settings and the accounts are computed here as in
openbao.yaml.
*/}}
{{- define "ehos.openbaoConfig" -}}
{{- $name := include "ehos.openbao" . -}}
{{- $namespace := include "ehos.namespace" . -}}
{{- $seal := .Values.secrets.seal -}}
{{- $governance := include "ehos.name" (dict "context" . "component" "governance") -}}
{{- $operator := include "ehos.name" (dict "context" . "component" "operator") -}}
{{- $admin := printf "%s-admin" $name -}}
ui            = false
log_format    = "json"
api_addr      = "{{ include "ehos.openbaoUrl" . }}"
cluster_addr  = "https://127.0.0.1:8201"

# OpenBao reads its certificate when it starts.
listener "tcp" {
  address         = "0.0.0.0:8200"
  cluster_address = "127.0.0.1:8201"
  tls_cert_file   = "/openbao/tls/tls.crt"
  tls_key_file    = "/openbao/tls/tls.key"
  tls_min_version = "tls12"
}

storage "raft" {
  path    = "/openbao/data"
  node_id = "{{ $name }}"
}

seal "static" {
  current_key_id = "{{ $seal.currentKeyId }}"
  current_key    = "file:///openbao/seal/current"
  {{- if $seal.previousKeyId }}
  previous_key_id = "{{ $seal.previousKeyId }}"
  previous_key    = "file:///openbao/seal/previous"
  {{- end }}
}

# Every request and response, values hashed, to standard output, where the collector takes it
# into EHOS's own tenant (D-94). Since 2.3.2 a device can be made only here.
audit "file" "stdout" {
  options {
    file_path = "stdout"
  }
}

# Run once, on the first start, with a root token revoked afterwards.
initialize "secrets" {
  request "mount" {
    operation = "update"
    path      = "sys/mounts/ehos"
    data = {
      type    = "kv"
      options = { version = "2" }
    }
  }
  # D-116: people's database sessions' credentials, which OpenBao makes and drops on each instance.
  request "database" {
    operation = "update"
    path      = "sys/mounts/database"
    data      = { type = "database" }
  }
  # D-159: each instance's managing role's password, which the operator keeps here before it makes
  # the role, apart from what the governance plane writes.
  request "operator" {
    operation = "update"
    path      = "sys/mounts/ehos-operator"
    data = {
      type    = "kv"
      options = { version = "2" }
    }
  }
}

initialize "policies" {
  request "governance" {
    operation = "update"
    path      = "sys/policies/acl/ehos-governance"
    data = {
      policy = <<-EOT
        {{- include "ehos.openbaoPolicy" (dict "for" "governance") | trim | nindent 8 }}
      EOT
    }
  }
  request "operator" {
    operation = "update"
    path      = "sys/policies/acl/ehos-operator"
    data = {
      policy = <<-EOT
        {{- include "ehos.openbaoPolicy" (dict "for" "operator") | trim | nindent 8 }}
      EOT
    }
  }
  request "admin" {
    operation = "update"
    path      = "sys/policies/acl/ehos-admin"
    data = {
      policy = <<-EOT
        {{- include "ehos.openbaoPolicy" (dict "for" "admin") | trim | nindent 8 }}
      EOT
    }
  }
}

initialize "auth" {
  request "enable" {
    operation = "update"
    path      = "sys/auth/kubernetes"
    data      = { type = "kubernetes" }
  }
  # OpenBao reviews a token with its own account's, read where the kubelet mounts it.
  request "config" {
    operation = "update"
    path      = "auth/kubernetes/config"
    data      = { kubernetes_host = "https://kubernetes.default.svc" }
  }
  {{- range $role := list (list "governance" $governance) (list "operator" $operator) (list "admin" $admin) }}
  request "{{ index $role 0 }}" {
    operation = "update"
    path      = "auth/kubernetes/role/ehos-{{ index $role 0 }}"
    data = {
      bound_service_account_names      = ["{{ index $role 1 }}"]
      bound_service_account_namespaces = ["{{ $namespace }}"]
      audience                         = "{{ $name }}"
      token_policies                   = ["ehos-{{ index $role 0 }}"]
      # Its own policy alone, without OpenBao's `default` (cubbyhole, response wrapping, tools).
      token_no_default_policy          = true
      token_ttl                        = "15m"
      token_max_ttl                    = "15m"
    }
  }
  {{- end }}
}

# So many that OpenBao drops no version a deployment still pins. KV version 2 reads it here, not
# from the mount's own settings, which drop it without a word. Last: a new mount readies itself in
# the background, and this request made right after it was refused once in four starts, which
# failed self-initialisation and kept OpenBao sealed for good (#469).
initialize "versions" {
  request "versions" {
    operation = "update"
    path      = "ehos/config"
    data      = { max_versions = 1000 }
  }
}
{{- end -}}

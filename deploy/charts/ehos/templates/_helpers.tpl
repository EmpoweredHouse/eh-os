{{/*
Every EHOS object lives in ehos-system (D-28): the operator watches only that namespace and the
governance plane's Role covers only it. Installing anywhere else would give a release that runs
and does nothing, so it is refused.
*/}}
{{- define "ehos.namespace" -}}
{{- if ne .Release.Namespace "ehos-system" -}}
{{- fail (printf "EHOS must be installed in the namespace ehos-system, not %s (D-28)" .Release.Namespace) -}}
{{- end -}}
{{- .Release.Namespace -}}
{{- end -}}

{{/* Labels every object of the chart carries. */}}
{{- define "ehos.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
app.kubernetes.io/name: ehos
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/part-of: ehos
{{- end -}}

{{/* Selector labels of one component: governance or operator. */}}
{{- define "ehos.selectorLabels" -}}
app.kubernetes.io/name: ehos
app.kubernetes.io/instance: {{ .context.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{/* The name of one component's objects. */}}
{{- define "ehos.name" -}}
{{- printf "%s-%s" .context.Release.Name .component | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- /*
D-143 (#1039): the name of the PriorityClass `for` names, platform, production or ephemeral
(templates/priority-classes.yaml).
*/ -}}
{{- define "ehos.priorityClass" -}}
{{- include "ehos.name" (dict "context" .context "component" .for) -}}
{{- end -}}

{{/* The image, by digest only (docs/architecture/platform/releases-and-compatibility.md). */}}
{{- define "ehos.image" -}}
{{- printf "%s@%s" .Values.image.repository (include "ehos.imageDigest" .) -}}
{{- end -}}

{{/* The digest of the image, `sha256:` and 64 hex digits: what `ehos.image` runs, and what the
governance plane's report names (D-249). */}}
{{- define "ehos.imageDigest" -}}
{{- $digest := required "image.digest is required: EHOS runs an image by digest, never by tag" .Values.image.digest -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" $digest) -}}
{{- fail (printf "image.digest must be sha256:<64 hex digits>, not %q" $digest) -}}
{{- end -}}
{{- $digest -}}
{{- end -}}

{{/*
The pod settings both roles share: a non-root user, no service account token unless asked for,
and the image's own user and group (65534, see the Dockerfile).
*/}}
{{- define "ehos.podSecurityContext" -}}
runAsNonRoot: true
runAsUser: 65534
runAsGroup: 65534
fsGroup: 65534
seccompProfile:
  type: RuntimeDefault
{{- end -}}

{{/* The container settings both roles share: a read-only root, nothing to escalate to. */}}
{{- define "ehos.containerSecurityContext" -}}
allowPrivilegeEscalation: false
readOnlyRootFilesystem: true
capabilities:
  drop: ["ALL"]
{{- end -}}

{{- /*
#586: the scratch volume of one of EHOS's own pods, whose root filesystem is read-only: on the
node's disk, at most its container's `ephemeral-storage` limit from `.resources`, so a pod that
writes more is evicted rather than fill the disk. `.default` when the limit is unset, as under
`helm upgrade --reuse-values` from before it existed. `.name` is the volume's, `tmp` when unset.
*/ -}}
{{- define "ehos.tmpVolume" -}}
- name: {{ .name | default "tmp" }}
  emptyDir:
    sizeLimit: {{ index ((.resources | default dict).limits | default dict) "ephemeral-storage" | default .default | quote }}
{{- end -}}

{{/*
The console's public host name, which the chart cannot run without. It is also written into the
admission policy's expressions (D-55), so it must be a DNS name and nothing else.
*/}}
{{- define "ehos.host" -}}
{{- $host := required "governance.host is required: the public host name of the console" .Values.governance.host -}}
{{- if not (regexMatch `^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)*$` $host) -}}
{{- fail (printf "governance.host: %q is not a lowercase DNS name" $host) -}}
{{- end -}}
{{- $host -}}
{{- end -}}

{{/*
The secret holding the keys that sign credentials (D-33): the one the installer names, or the one
the chart generates. The value is missing under `--reuse-values` from before it existed, which
means the generated one.
*/}}
{{- define "ehos.signingKeysSecret" -}}
{{- dig "signingKeys" "existingSecret" "" .Values.governance | default (printf "%s-signing-keys" (include "ehos.name" (dict "context" . "component" "governance"))) -}}
{{- end -}}

{{/*
The secret holding the key that encrypts the secrets of second factors (D-257): the one the company
names, or the one the chart generates. The value is missing under `--reuse-values` from before it
existed, which means the generated one.
*/}}
{{- define "ehos.secondFactorKeySecret" -}}
{{- dig "secondFactorKey" "existingSecret" "" .Values.governance | default (printf "%s-second-factor-key" (include "ehos.name" (dict "context" . "component" "governance"))) -}}
{{- end -}}

{{/* Where the governance plane's server reads the keys that sign credentials from. */}}
{{- define "ehos.signingKeysDir" -}}
/etc/ehos/signing-keys
{{- end -}}

{{/* The name of the CloudNativePG Cluster that holds the governance database. */}}
{{- define "ehos.databaseCluster" -}}
{{- include "ehos.name" (dict "context" . "component" "governance-db") -}}
{{- end -}}

{{/*
The secret and key holding the URL migrations connect with, as the database's owner: the one
CloudNativePG generates for the Cluster (`<cluster>-app`), or one the installer names (D-39).
*/}}
{{- define "ehos.databaseUrl" -}}
{{- if .Values.governance.database.cloudnativepg.enabled -}}
name: {{ printf "%s-app" (include "ehos.databaseCluster" .) }}
key: uri
{{- else -}}
name: {{ required "governance.database.secretName is required when governance.database.cloudnativepg.enabled is false: the secret with the URL migrations connect with, as the governance database's owner" .Values.governance.database.secretName }}
key: {{ .Values.governance.database.secretKey }}
{{- end -}}
{{- end -}}

{{/*
The role the governance plane's server connects as, which may only insert into and read the audit
record (D-39). With CloudNativePG it is a managed role of the Cluster.
*/}}
{{- define "ehos.runtimeRole" -}}
ehos_app
{{- end -}}

{{/*
The secret holding the runtime role's password, with CloudNativePG: the one the installer names, or
the one the chart generates. The value is missing under `--reuse-values` from before it existed,
which means the generated one.
*/}}
{{- define "ehos.runtimeRoleSecret" -}}
{{- dig "runtimeRoleSecret" "" .Values.governance.database.cloudnativepg | default (printf "%s-runtime" (include "ehos.databaseCluster" .)) -}}
{{- end -}}

{{/*
The environment that gives a container its DATABASE_URL: the owner's for migrations, the runtime
role's for the server (D-39). CloudNativePG makes no URL for a managed role, so the runtime URL is
assembled from the Cluster's service and the generated password, which is alphanumeric and needs
no escaping. Kubernetes expands `$(DATABASE_PASSWORD)` from the variable defined before it.
*/}}
{{- define "ehos.databaseUrlEnv" -}}
{{- $context := .context -}}
{{- if eq .as "owner" -}}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      {{- include "ehos.databaseUrl" $context | nindent 6 }}
{{- else if $context.Values.governance.database.cloudnativepg.enabled -}}
- name: DATABASE_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ include "ehos.runtimeRoleSecret" $context }}
      key: password
- name: DATABASE_URL
  value: {{ printf "postgresql://%s:$(DATABASE_PASSWORD)@%s-rw.%s:5432/ehos" (include "ehos.runtimeRole" $context) (include "ehos.databaseCluster" $context) (include "ehos.namespace" $context) | quote }}
{{- else -}}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      name: {{ required "governance.database.runtimeSecretName is required when governance.database.cloudnativepg.enabled is false: the secret with the URL the governance plane connects with, as a role that may only insert into and read the audit record (D-39)" $context.Values.governance.database.runtimeSecretName }}
      key: {{ $context.Values.governance.database.runtimeSecretKey | default "uri" }}
{{- end -}}
{{- end -}}

{{/*
The secret and key holding the CA certificate the governance plane verifies its database with:
the CA CloudNativePG creates for the Cluster (`<cluster>-ca`), or one the installer names. Empty
when there is none, and then the image's trust store is used (D-30).
*/}}
{{- define "ehos.databaseCa" -}}
{{- if .Values.governance.database.cloudnativepg.enabled -}}
name: {{ printf "%s-ca" (include "ehos.databaseCluster" .) }}
key: ca.crt
{{- else if .Values.governance.database.caSecretName -}}
name: {{ .Values.governance.database.caSecretName }}
key: {{ .Values.governance.database.caSecretKey }}
{{- end -}}
{{- end -}}

{{/*
How the governance plane encrypts mail (D-36): `disable` only for an explicit `tls: false`,
`implicit` on port 465, and verified STARTTLS otherwise. A missing value, as `helm upgrade
--reuse-values` from an earlier release leaves, keeps TLS on rather than failing open (D-30).
*/}}
{{- define "ehos.smtpTls" -}}
{{- $smtp := dig "mail" "smtp" dict .Values.governance -}}
{{- if and (kindIs "bool" $smtp.tls) (not $smtp.tls) -}}
disable
{{- else if eq (toString ($smtp.port | default 587)) "465" -}}
implicit
{{- else -}}
starttls
{{- end -}}
{{- end -}}

{{/*
Whether the governance plane reaches its database unencrypted: only when the installer turns TLS
off for an external database without a CA of its own (D-30). Anything else that turns it off
asks for two contradictory things, and the chart refuses rather than pick one. Only an explicit
`false` turns it off: a missing value, as `helm upgrade --reuse-values` from 0.1.0 leaves, keeps
TLS on rather than failing open.
*/}}
{{- define "ehos.databaseTlsDisabled" -}}
{{- $database := .Values.governance.database -}}
{{- if and (kindIs "bool" $database.tls) (not $database.tls) -}}
{{- if $database.cloudnativepg.enabled -}}
{{- fail "governance.database.tls=false applies only to an external database: CloudNativePG's is always reached over TLS (D-30)" -}}
{{- else if $database.caSecretName -}}
{{- fail "governance.database.tls=false contradicts governance.database.caSecretName; unset one (D-30)" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
How the governance plane binds its login to its database to the TLS channel (D-240): `require`
for CloudNativePG's database, which nothing changes; for an external database, the installer's
`channelBinding`, `require` unless set, or `disable` unless set when TLS is off. A connection
without TLS has no channel to bind to, so `require` or `prefer` with `tls: false` is refused. A
missing value, as `helm upgrade --reuse-values` from an earlier release leaves, is the default.
*/}}
{{- define "ehos.databaseChannelBinding" -}}
{{- $database := .Values.governance.database -}}
{{- $value := toString ($database.channelBinding | default "") -}}
{{- if not (has $value (list "" "require" "prefer" "disable")) -}}
{{- fail "governance.database.channelBinding must be require, prefer or disable (D-240)" -}}
{{- else if $database.cloudnativepg.enabled -}}
{{- if and $value (ne $value "require") -}}
{{- fail "governance.database.channelBinding can lower channel binding only for an external database: EHOS requires it on CloudNativePG's (D-240)" -}}
{{- end -}}
require
{{- else if include "ehos.databaseTlsDisabled" . -}}
{{- if and $value (ne $value "disable") -}}
{{- fail "governance.database.channelBinding needs TLS: with governance.database.tls=false, set it to disable or leave it empty (D-240)" -}}
{{- end -}}
disable
{{- else -}}
{{- $value | default "require" -}}
{{- end -}}
{{- end -}}

{{/*
The operator's leader-election lease. bonny names it `<namespace>-<operator name>-<hash>`, where the
operator name is config/config.exs's `operator_name` and the hash is the first 16 bytes of the
SHA-1 of the operator module's name, in hex (Bonny.Operator.LeaderElector). The chart names it so
the operator may write that lease and no other, CloudNativePG's among them; if it named another,
the operator could not take its lease, and the cluster tests of realising an environment fail.
*/}}
{{- define "ehos.operatorLease" -}}
{{- printf "%s-ehos-operator-%s" (include "ehos.namespace" .) (sha1sum "Elixir.Ehos.Operator.Manager" | trunc 32) -}}
{{- end -}}

{{/* The ClusterRole the operator binds in each namespace it makes, and only there (D-55). */}}
{{- define "ehos.operatorNamespaceRole" -}}
{{- printf "%s-namespace" (include "ehos.name" (dict "context" . "component" "operator")) -}}
{{- end -}}

{{- /*
D-113: how long a sign-in to an application lasts, in seconds, from `governance.signIn`'s hours or
days: `absolute` from the sign-in at EHOS, `idle` unused. Refused here as the governance plane
refuses them at start (Ehos.SignIn.Client.workload_limits/2). Missing under `--reuse-values` from
before they existed, they are D-66's 12 hours and 1 hour.
*/ -}}
{{- define "ehos.signInLimits" -}}
{{- $given := .Values.governance.signIn | default dict -}}
{{- $seconds := dict -}}
{{- range $key, $default := dict "absolute" "12h" "idle" "1h" -}}
{{- $value := ternary (toString (index $given $key)) $default (hasKey $given $key) -}}
{{- if not (regexMatch "^[1-9][0-9]{0,3}[hd]$" $value) -}}
{{- fail (printf "governance.signIn.%s must be a whole number of hours or days, such as 12h or 30d, not %q (D-113)" $key $value) -}}
{{- end -}}
{{- $number := int64 (trimSuffix "h" (trimSuffix "d" $value)) -}}
{{- $unit := ternary 86400 3600 (hasSuffix "d" $value) -}}
{{- $_ := set $seconds $key (mul $number $unit) -}}
{{- end -}}
{{- if gt (int64 $seconds.absolute) 31622400 -}}
{{- fail "governance.signIn.absolute must be at most 366d (D-113)" -}}
{{- end -}}
{{- if gt (int64 $seconds.idle) (int64 $seconds.absolute) -}}
{{- fail "governance.signIn.idle must be at most governance.signIn.absolute (D-113)" -}}
{{- end -}}
{{- toJson $seconds -}}
{{- end -}}

{{/*
D-125: refuses each of `hosts`, the value named `value`, that is not a host name: the egress proxy
admits names, never addresses or patterns.
*/ -}}
{{- define "ehos.hostNames" -}}
{{- range .hosts -}}
{{- if not (regexMatch "^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$" (toString .)) -}}
{{- fail (printf "%s: %q is not a host name; the proxy admits names, never addresses or patterns" $.value (toString .)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
D-214: the hosts of the AI assistant clients that EHOS may list, from
`governance.assistants.clientHosts`, as JSON. Each must be a host name, as for the egress proxy:
the proxy admits them, and the governance plane lists a client's URL only on one of them.
*/ -}}
{{- define "ehos.assistantClientHosts" -}}
{{- $hosts := ((.Values.governance.assistants | default dict).clientHosts) | default list -}}
{{- if not (kindIs "slice" $hosts) -}}
{{- fail "governance.assistants.clientHosts must be a list of host names (D-214)" -}}
{{- end -}}
{{- include "ehos.hostNames" (dict "hosts" $hosts "value" "governance.assistants.clientHosts") -}}
{{- toJson $hosts -}}
{{- end -}}

{{/*
D-222: the installation's GitHub App, as JSON: its client id, empty when it has none, and the
Secret and key of its client secret, which `ehosctl` writes. A missing value is read as empty, so
`helm upgrade --reuse-values` from a release before it leaves the app unset. D-237: the
organization that owns it, lowercased, empty when none is given: a GitHub login, letters, digits
and single hyphens inside, at most 39 characters, since it becomes a registry prefix.
*/ -}}
{{- define "ehos.githubApp" -}}
{{- $github := .Values.governance.github | default dict -}}
{{- if not (kindIs "map" $github) -}}
{{- fail "governance.github must be a map, with the GitHub App under app (D-222)" -}}
{{- end -}}
{{- $app := $github.app | default dict -}}
{{- if not (kindIs "map" $app) -}}
{{- fail "governance.github.app must be a map: clientId and clientSecret (D-222)" -}}
{{- end -}}
{{- $clientId := $app.clientId | default "" -}}
{{- if not (kindIs "string" $clientId) -}}
{{- fail "governance.github.app.clientId must be the GitHub App's client id, a string such as Iv23li…: its App ID is a number, and EHOS does not use it (D-222)" -}}
{{- end -}}
{{- $secret := $app.clientSecret | default dict -}}
{{- if not (kindIs "map" $secret) -}}
{{- fail "governance.github.app.clientSecret must be a map: secretName and secretKey, never the secret itself (D-222)" -}}
{{- end -}}
{{- $secretName := $secret.secretName | default "ehos-github-app" -}}
{{- $secretKey := $secret.secretKey | default "clientSecret" -}}
{{- if not (and (kindIs "string" $secretName) (kindIs "string" $secretKey)) -}}
{{- fail "governance.github.app.clientSecret.secretName and secretKey must be strings: quote a name or key that YAML reads as a number (D-222)" -}}
{{- end -}}
{{- $owner := $app.owner -}}
{{- if kindIs "invalid" $owner -}}
{{- $owner = "" -}}
{{- end -}}
{{- if not (kindIs "string" $owner) -}}
{{- fail (printf "governance.github.app.owner must be the name of the GitHub organization that owns the GitHub App, as a string, not %v: quote a name that YAML reads as a number or a boolean (D-237)" $owner) -}}
{{- end -}}
{{- if not (and (le (len $owner) 39) (regexMatch "^([A-Za-z0-9]+(-[A-Za-z0-9]+)*)?$" $owner)) -}}
{{- fail (printf "governance.github.app.owner must be the name of the GitHub organization that owns the GitHub App, such as client-org: letters, digits and single hyphens inside, at most 39 characters, not %v (D-237)" $owner) -}}
{{- end -}}
{{- dict "clientId" $clientId "secretName" $secretName "secretKey" $secretKey "owner" (lower $owner) | toJson -}}
{{- end -}}

{{/*
D-222: the hosts the governance plane reaches GitHub on for a person's sign-in, as JSON: the token
endpoint and the API. None without a GitHub App.
*/ -}}
{{- define "ehos.githubAppHosts" -}}
{{- if (include "ehos.githubApp" . | fromJson).clientId -}}
["github.com","api.github.com"]
{{- else -}}
[]
{{- end -}}
{{- end -}}

{{/*
D-212: the host of the license server, from `governance.license.serverUrl`, as JSON: none while the
address is empty, which turns the call off, and the address's host name while it is set. A set
address must be an `https` URL on port 443 with a host name, which the egress proxy admits.
*/ -}}
{{- define "ehos.licenseServerHosts" -}}
{{- $url := dig "license" "serverUrl" "" (.Values.governance | default dict) -}}
{{- if not (kindIs "string" $url) -}}
{{- fail "governance.license.serverUrl must be an https URL, such as https://get-license.empowered.house, or empty (D-212)" -}}
{{- end -}}
{{- if eq $url "" -}}
[]
{{- else -}}
{{- if not (regexMatch "^https://[^/?#@:]+(:443)?(/[^?#]*[^/?#])?$" $url) -}}
{{- fail (printf "governance.license.serverUrl must be an https URL with a host name, no other port than 443 and no trailing slash, such as https://get-license.empowered.house, or empty to turn the call off, not %q (D-212)" $url) -}}
{{- end -}}
{{- $host := (urlParse $url).hostname -}}
{{- include "ehos.hostNames" (dict "hosts" (list $host) "value" "governance.license.serverUrl") -}}
{{- list $host | toJson -}}
{{- end -}}
{{- end -}}

{{/*
D-214: how long a person's sign-in to an AI assistant lasts, in seconds, from
`governance.assistants.signIn`'s hours or days: `absolute` at most 7 days and `idle` at most 1 day
and at most `absolute`. Refused here as the governance plane refuses them at start
(Ehos.SignIn.Client.assistant_limits/2). Missing, they are 7 days and 1 day.
*/ -}}
{{- define "ehos.assistantSignInLimits" -}}
{{- $given := ((.Values.governance.assistants | default dict).signIn) | default dict -}}
{{- $seconds := dict -}}
{{- range $key, $default := dict "absolute" "7d" "idle" "1d" -}}
{{- $value := ternary (toString (index $given $key)) $default (hasKey $given $key) -}}
{{- if not (regexMatch "^[1-9][0-9]{0,3}[hd]$" $value) -}}
{{- fail (printf "governance.assistants.signIn.%s must be a whole number of hours or days, such as 12h or 1d, not %q (D-214)" $key $value) -}}
{{- end -}}
{{- $number := int64 (trimSuffix "h" (trimSuffix "d" $value)) -}}
{{- $unit := ternary 86400 3600 (hasSuffix "d" $value) -}}
{{- $_ := set $seconds $key (mul $number $unit) -}}
{{- end -}}
{{- if gt (int64 $seconds.absolute) 604800 -}}
{{- fail "governance.assistants.signIn.absolute must be at most 7d (D-214)" -}}
{{- end -}}
{{- if gt (int64 $seconds.idle) 86400 -}}
{{- fail "governance.assistants.signIn.idle must be at most 1d (D-214)" -}}
{{- end -}}
{{- if gt (int64 $seconds.idle) (int64 $seconds.absolute) -}}
{{- fail "governance.assistants.signIn.idle must be at most governance.assistants.signIn.absolute (D-214)" -}}
{{- end -}}
{{- toJson $seconds -}}
{{- end -}}

{{/*
D-214: "true" or "false", whether the built-in client `mcp-inspector` signs people in, from
`governance.assistants.mcpInspector`, false when missing. The governance plane and the MCP server,
which then allows the Inspector's page, read it here.
*/ -}}
{{- define "ehos.mcpInspector" -}}
{{- $assistants := .Values.governance.assistants | default dict -}}
{{- $inspector := false -}}
{{- if hasKey $assistants "mcpInspector" }}{{ $inspector = $assistants.mcpInspector }}{{ end -}}
{{- if not (kindIs "bool" $inspector) -}}
{{- fail (printf "governance.assistants.mcpInspector must be true or false, not %q (D-214)" (toString $inspector)) -}}
{{- end -}}
{{- $inspector | toString -}}
{{- end -}}

{{/*
D-116: the longest a person's database session lasts, in seconds: a whole number of hours, from 1h
to 8h. A chart before it has no dataAccess, so it is 8h.
*/}}
{{- define "ehos.dataSessionMaxTtl" -}}
{{- $value := toString ((.Values.dataAccess | default dict).maxSessionTtl | default "8h") -}}
{{- if not (regexMatch "^[1-8]h$" $value) -}}
{{- fail (printf "dataAccess.maxSessionTtl must be a whole number of hours from 1h to 8h, not %q (D-116)" $value) -}}
{{- end -}}
{{- mul (int64 (trimSuffix "h" $value)) 3600 -}}
{{- end -}}

{{/*
D-203: how long a role binding of ehos.data_reader or ehos.data_writer in a production environment
lasts, in seconds, as JSON: its default and its maximum, each a whole number of hours, the maximum
from 1h to 2160h (90 days) and the default from 1h to the maximum. A chart before it has neither,
so they are 24h and 168h.
*/}}
{{- define "ehos.productionBindingDurations" -}}
{{- $binding := (.Values.dataAccess | default dict).productionBinding | default dict -}}
{{- /* hasKey, not default: default would take 0, which the application refuses, for unset. */ -}}
{{- $max := ternary (toString $binding.maxDuration) "168h" (hasKey $binding "maxDuration") -}}
{{- $default := ternary (toString $binding.defaultDuration) "24h" (hasKey $binding "defaultDuration") -}}
{{- if not (regexMatch "^[1-9][0-9]*h$" $max) -}}
{{- fail (printf "dataAccess.productionBinding.maxDuration must be a whole number of hours from 1h to 2160h, not %q (D-203)" $max) -}}
{{- end -}}
{{- $maxHours := int64 (trimSuffix "h" $max) -}}
{{- if gt $maxHours 2160 -}}
{{- fail (printf "dataAccess.productionBinding.maxDuration must be a whole number of hours from 1h to 2160h, not %q (D-203)" $max) -}}
{{- end -}}
{{- if not (regexMatch "^[1-9][0-9]*h$" $default) -}}
{{- fail (printf "dataAccess.productionBinding.defaultDuration must be a whole number of hours from 1h to maxDuration, not %q (D-203)" $default) -}}
{{- end -}}
{{- $defaultHours := int64 (trimSuffix "h" $default) -}}
{{- if gt $defaultHours $maxHours -}}
{{- fail (printf "dataAccess.productionBinding.defaultDuration must be a whole number of hours from 1h to maxDuration, not %q (D-203)" $default) -}}
{{- end -}}
{{- dict "defaultDuration" (mul $defaultHours 3600) "maxDuration" (mul $maxHours 3600) | toJson -}}
{{- end -}}

{{/*
D-170: the names of the Secrets a pod of EHOS's image in ehos-data pulls with, as the keeper does:
imagePullSecrets, whose copies there the installer makes. A JSON list, which is also a CEL list.
*/}}
{{- define "ehos.dataPullSecrets" -}}
{{- $names := list -}}
{{- range (.Values.imagePullSecrets | default list) -}}
{{- $names = append $names .name -}}
{{- end -}}
{{- toJson $names -}}
{{- end -}}

{{/*
What the operator makes for every environment (D-55), as the JSON it reads at start. These values
arrived in 0.3.0, so `helm upgrade --reuse-values` from an earlier release lacks them: the chart
refuses rather than start an operator with no quota or network rules to apply.
*/}}
{{- define "ehos.environmentSettings" -}}
{{- $reuse := "is required; `helm upgrade --reuse-values` from before 0.3.0 leaves it unset, so use --reset-then-reuse-values (D-55)" -}}
{{- $environments := .Values.environments | default dict -}}
{{- include "ehos.productionLimitsCover" (dict "limits" $environments.limits "quota" (include "ehos.environmentCeiling" . | fromJson)) -}}
{{- $collector := include "ehos.telemetryCollectorPeer" . -}}
{{- /* D-170: the operator takes a resource's provider and connection from here, never from the
governance plane. The CA is left out: the operator does not read it. */ -}}
{{- $external := list -}}
{{- range (include "ehos.dataExternal" . | fromJsonArray) -}}
{{- $external = append $external (omit . "ca") -}}
{{- end -}}
{{- $dataPullSecrets := include "ehos.dataPullSecrets" . | fromJsonArray -}}
{{- toJson (dict
      "quota" (required (printf "environments.quota %s" $reuse) $environments.quota)
      "limits" (required (printf "environments.limits %s" $reuse) $environments.limits)
      "ceiling" (include "ehos.environmentCeiling" . | fromJson)
      "ingressController" (required (printf "environments.ingressController %s" $reuse) $environments.ingressController)
      "dns" (required (printf "environments.dns %s" $reuse) $environments.dns)
      "databaseRoles" (required (printf "environments.databaseRoles %s" $reuse) $environments.databaseRoles)
      "ephemeral" (include "ehos.ephemeralQuota" . | fromJson)
      "domain" (include "ehos.host" .)
      "issuer" (include "ehos.issuer" .)
      "ingress" (include "ehos.applicationIngress" . | fromJson)
      "domains" (dict "allowed" (include "ehos.allowedDomains" . | fromJsonArray))
      "ehosCa" (not (empty $environments.caCertificate))
      "signIn" (include "ehos.signInLimits" . | fromJson)
      "tmpSizeLimit" (include "ehos.tmpSizeLimit" .)
      "dataSessionMaxTtl" (include "ehos.dataSessionMaxTtl" . | int64)
      "externalResources" $external
      "dataPullSecrets" $dataPullSecrets
      "priorityClasses" (dict "production" (include "ehos.priorityClass" (dict "context" . "for" "production")) "ephemeral" (include "ehos.priorityClass" (dict "context" . "for" "ephemeral")))
      "telemetry" (ternary ($collector | fromJson) nil (ne $collector ""))
      "events" (include "ehos.natsPeer" . | fromJson | default nil)) -}}
{{- end -}}

{{- /*
D-206: where the NATS server runs, as a bus proxy's rule names it, when the installation runs
events; "{}" when it does not, which the environment settings carry as null.
*/ -}}
{{- define "ehos.natsPeer" -}}
{{- if .Values.events.enabled -}}
{{- toJson (dict
      "namespace" (include "ehos.namespace" .)
      "podLabels" (include "ehos.selectorLabels" (dict "context" . "component" "nats") | fromYaml)
      "ports" (list (dict "port" 4222 "protocol" "TCP"))) -}}
{{- else -}}
{}
{{- end -}}
{{- end -}}

{{- /*
D-143: the quota and limits of every environment that is not ephemeral, as EHOS_ENVIRONMENT_QUOTA, so
the governance plane counts a deployment against what the operator writes into its namespace; held as
the operator's settings hold them.
*/ -}}
{{- define "ehos.environmentQuota" -}}
{{- $reuse := "is required; `helm upgrade --reuse-values` from before 0.3.0 leaves it unset, so use --reset-then-reuse-values (D-55)" -}}
{{- $environments := .Values.environments | default dict -}}
{{- include "ehos.productionLimitsCover" (dict "limits" $environments.limits "quota" (include "ehos.environmentCeiling" . | fromJson)) -}}
{{- toJson (dict
      "quota" (required (printf "environments.quota %s" $reuse) $environments.quota)
      "limits" (required (printf "environments.limits %s" $reuse) $environments.limits)
      "ceiling" (include "ehos.environmentCeiling" . | fromJson)) -}}
{{- end -}}

{{- /*
D-143: the most an environment that is not ephemeral may be given, its own quota included:
environments.ceiling, each key it leaves out held at environments.quota's value, so an empty one is
environments.quota and an environment's own quota may only narrow it. Refused here as the
governance plane refuses it at start: an object of at most 16 quantities, which environments.quota
is within, key by key.
*/ -}}
{{- define "ehos.environmentCeiling" -}}
{{- $environments := .Values.environments | default dict -}}
{{- $quota := $environments.quota | default dict -}}
{{- $given := $environments.ceiling | default dict -}}
{{- if not (kindIs "map" $given) -}}
{{- fail "environments.ceiling is not an object of quantities (D-143)" -}}
{{- end -}}
{{- $ceiling := merge (deepCopy $given) $quota -}}
{{- if gt (len $ceiling) 16 -}}
{{- fail "environments.ceiling names more than 16 keys with environments.quota's (D-143)" -}}
{{- end -}}
{{- range $key, $value := $given -}}
{{- $most := include "ehos.quantity" (dict "name" (printf "environments.ceiling.%s" $key) "value" $value) | float64 -}}
{{- if hasKey $quota $key -}}
{{- $amount := include "ehos.quantity" (dict "name" (printf "environments.quota.%s" $key) "value" (index $quota $key)) | float64 -}}
{{- if gt $amount $most -}}
{{- fail (printf "environments.quota.%s must be at most environments.ceiling's %v (D-143)" $key $value) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson $ceiling -}}
{{- end -}}

{{- /*
D-143: an environment's limits give no container a CPU limit, so none names cpu under default or
max: a pod asking for more CPU than a LimitRange's default limit would be invalid (#1013).
*/ -}}
{{- define "ehos.noCpuLimit" -}}
{{- range $item := (.limits | default list) -}}
{{- if kindIs "map" $item -}}
{{- range $kind := list "default" "max" -}}
{{- if hasKey (get $item $kind | default dict) "cpu" -}}
{{- fail (printf "%s: a container's %s.cpu gives it a CPU limit, which EHOS sets none of (D-143)" $.name $kind) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
#586: production's limits give a default for each requests.* and limits.* key its quota bounds,
and each its ceiling bounds, which an environment's own quota is filled with (D-143), as
Kubernetes defaults a LimitRange item of type Container: a default request from any of
defaultRequest, default, max and min, a default limit from default or max. A quota bounding a key no container is given refuses
every pod, so the chart refuses first: a list in a values file replaces the chart's whole, so
limits of an installation's own lack a resource the chart's quota gained, ephemeral-storage among
them. The ephemeral ones are held by ehos.ephemeralQuota.
*/ -}}
{{- define "ehos.productionLimitsCover" -}}
{{- include "ehos.noCpuLimit" (dict "name" "environments.limits" "limits" .limits) -}}
{{- $covered := dict -}}
{{- range $item := (.limits | default list) -}}
{{- if and (kindIs "map" $item) (eq (get $item "type") "Container") -}}
{{- range $kind := list "defaultRequest" "default" "max" "min" -}}
{{- range $resource, $_ := (get $item $kind | default dict) -}}
{{- $_ := set $covered (printf "requests.%s" $resource) true -}}
{{- $_ := set $covered $resource true -}}
{{- if has $kind (list "default" "max") -}}{{- $_ := set $covered (printf "limits.%s" $resource) true -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $key, $_ := (.quota | default dict) -}}
{{- if and (regexMatch `^((requests|limits)\.)?(cpu|memory|ephemeral-storage)$` $key) (not (hasKey $covered $key)) -}}
{{- fail (printf "environments.limits give no default for %s, which environments.quota bounds, so every pod would be refused: add it to the limits (#586)" $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- /*
#586: the `sizeLimit` of the scratch volume of every pod the operator makes in an environment, held
as the operator holds it (Ehos.Operator.Environment.settings/5): a quantity of at least a byte. Missing
under `--reuse-values` from before it existed, it is the chart's default; set but empty or 0, it is
refused.
*/ -}}
{{- define "ehos.tmpSizeLimit" -}}
{{- $environments := .Values.environments | default dict -}}
{{- $size := ternary $environments.tmpSizeLimit "512Mi" (hasKey $environments "tmpSizeLimit") -}}
{{- $bytes := include "ehos.quantity" (dict "name" "environments.tmpSizeLimit" "value" $size) | float64 -}}
{{- if lt $bytes 1000.0 -}}
{{- fail "environments.tmpSizeLimit must be at least a byte, such as 512Mi (#586)" -}}
{{- end -}}
{{- /* A whole number from a values file is a float64, which toString would write as an exponent. */ -}}
{{- if and (kindIs "float64" $size) (contains "e+" (toString $size)) -}}{{- printf "%.0f" $size -}}{{- else -}}{{- toString $size -}}{{- end -}}
{{- end -}}

{{/*
Where an environment's workloads send OpenTelemetry (D-93): the collector's pods and port, which
the operator's egress rule names, and the address it gives each workload. Empty when no logs are
collected.
*/}}
{{- define "ehos.telemetryCollectorPeer" -}}
{{- if include "ehos.telemetryEnabled" . -}}
{{- $namespace := include "ehos.namespace" . -}}
{{- toJson (dict
      "namespace" $namespace
      "podLabels" (include "ehos.selectorLabels" (dict "context" . "component" "telemetry-collector") | fromYaml)
      "collectorPodLabels" (include "ehos.logCollectorLabels" . | fromYaml)
      "ports" (list (dict "port" 4318 "protocol" "TCP"))
      "traces" (not (empty .Values.telemetry.destination.endpoint))
      "endpoint" (printf "http://%s.%s.svc.cluster.local:4318" (include "ehos.telemetryCollector" .) $namespace)) -}}
{{- end -}}
{{- end -}}

{{/*
The scheme of the console's public address: https, or http on a loopback host alone, which EHOS
refuses to start without (#118, Ehos.Credentials.check_issuer/1), so the chart refuses it first.
Never http beside the console's own TLS listener (#1206): EHOS names and marks its cookies from
the address, so the HTTPS listener would set them without Secure and the __Host- prefix (D-158).
*/}}
{{- define "ehos.urlScheme" -}}
{{- $scheme := (.Values.governance.url | default dict).scheme | default "https" -}}
{{- if not (has $scheme (list "https" "http")) -}}
{{- fail (printf "governance.url.scheme: %q is neither https nor http" $scheme) -}}
{{- end -}}
{{- if and (eq $scheme "http") (not (has (include "ehos.host" .) (list "localhost" "127.0.0.1"))) -}}
{{- fail (printf "governance.url.scheme: http serves the credentials' keys over plain HTTP; it is refused but on localhost or 127.0.0.1, not on %q" (include "ehos.host" .)) -}}
{{- end -}}
{{- if and (eq $scheme "http") (.Values.governance.ingress.tls | default dict).secretName -}}
{{- fail "governance.url.scheme: http is refused while governance.ingress.tls.secretName is set. The console then answers over HTTPS, and its cookies there are not Secure. Set the scheme to https, or set no secretName." -}}
{{- end -}}
{{- $scheme -}}
{{- end -}}

{{/*
The issuer credentials carry, EHOS's public address, as the governance plane forms it from
governance.url (config/runtime.exs): the port only when it is not the scheme's own. A workload is
given it as EHOS_ISSUER (D-56).
*/}}
{{- define "ehos.issuer" -}}
{{- $url := .Values.governance.url | default dict -}}
{{- $scheme := include "ehos.urlScheme" . -}}
{{- $port := $url.port | default 443 | int -}}
{{- if or (and (eq $scheme "https") (eq $port 443)) (and (eq $scheme "http") (eq $port 80)) -}}
{{- printf "%s://%s" $scheme (include "ehos.host" .) -}}
{{- else -}}
{{- printf "%s://%s:%d" $scheme (include "ehos.host" .) $port -}}
{{- end -}}
{{- end -}}

{{/*
Whether a value is a Kubernetes object name that is a DNS subdomain (IsDNS1123Subdomain), as a
Secret's and an IngressClass's are: lowercase alphanumerics, '-' and '.', each part between dots
starting and ending with an alphanumeric, at most 253 characters. "true" or "".
*/}}
{{- define "ehos.dnsSubdomain" -}}
{{- $name := . | toString -}}
{{- if and (le (len $name) 253) (regexMatch `^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$` $name) -}}true{{- end -}}
{{- end -}}

{{/*
D-158 (#1195): whether the installation's certificates come from the ACME server, "true" or "". A
missing value, under `--reuse-values` from before it existed, is off. On, the console ends its own
TLS (`governance.ingress.tls.secretName`), the addresses do too (`environments.ingress.tls`), and a
workload trusts what `environments.caCertificate` holds, the ACME server's roots.
*/}}
{{- define "ehos.publicCertificates" -}}
{{- $public := .Values.publicCertificates | default dict -}}
{{- if and (hasKey $public "enabled") (not (kindIs "invalid" $public.enabled)) (not (kindIs "bool" $public.enabled)) -}}
{{- fail "publicCertificates.enabled must be true or false" -}}
{{- end -}}
{{- if $public.enabled -}}
{{- if not (regexMatch `^https://[^\s"'\\]+$` ($public.server | default "" | toString)) -}}
{{- fail "publicCertificates.server must be the https:// URL of the ACME server's directory" -}}
{{- end -}}
{{- $acmeDNS := ($public.console | default dict).acmeDNS | default dict -}}
{{- if not (regexMatch `^https?://[a-z0-9]([-a-z0-9.]*[a-z0-9])?(:[0-9]+)?$` ($acmeDNS.host | default "" | toString)) -}}
{{- fail "publicCertificates.console.acmeDNS.host must be the address of acme-dns's API, a scheme and a host with an optional port" -}}
{{- end -}}
{{- range $value := list (($public.console | default dict).accountKeySecret) ((($public.console | default dict).acmeDNS | default dict).accountSecret) (($public.addresses | default dict).accountKeySecret) -}}
{{- if not (include "ehos.dnsSubdomain" ($value | default "")) -}}
{{- fail (printf "publicCertificates: %q is not a Secret's name" ($value | default "")) -}}
{{- end -}}
{{- end -}}
{{- if or (not (regexMatch `^[-._a-zA-Z0-9]{1,253}$` ($acmeDNS.accountSecretKey | default "" | toString))) (has ($acmeDNS.accountSecretKey | toString) (list "." "..")) -}}
{{- fail "publicCertificates.console.acmeDNS.accountSecretKey must be a key of a Secret" -}}
{{- end -}}
{{- if not (regexMatch `^[a-z0-9]([a-z0-9._-]*[a-z0-9])?(:[0-9]+)?(/[a-z0-9._-]+)+@sha256:[a-f0-9]{64}$` (($public.addresses | default dict).solverImage | default "" | toString)) -}}
{{- fail "publicCertificates.addresses.solverImage must be an image by digest" -}}
{{- end -}}
{{- $addresses := $public.addresses | default dict -}}
{{- /* An explicit 0 is a value to refuse, not a missing one, which `default` would read it as. */ -}}
{{- $maxSolvers := ternary ($addresses.maxSolvers | toString) "30" (and (hasKey $addresses "maxSolvers") (not (kindIs "invalid" $addresses.maxSolvers))) -}}
{{- if not (and (regexMatch `^[1-9][0-9]{0,3}$` $maxSolvers) (le (atoi $maxSolvers) 1000)) -}}
{{- fail (printf "publicCertificates.addresses.maxSolvers: %q must be a whole number from 1 to 1000" $maxSolvers) -}}
{{- end -}}
{{- if not (and $.Values.governance.ingress.enabled ($.Values.governance.ingress.tls | default dict).secretName (eq ((($.Values.environments | default dict).ingress | default dict).tls | toString) "true")) -}}
{{- fail "publicCertificates.enabled needs governance.ingress.enabled, governance.ingress.tls.secretName and environments.ingress.tls: the chart makes the console's certificate, and the console and the addresses end their own TLS" -}}
{{- end -}}
{{- if not ($.Values.environments | default dict).caCertificate -}}
{{- fail "publicCertificates.enabled needs environments.caCertificate: the ACME server's roots, which every workload verifies EHOS with" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
D-155 (#1250): the company's domains a person may map an application's entry to,
`environments.domains.allowed`, as a JSON list, each checked: a lowercase A-label of at least two
labels and at most 200 characters, whose last label starts with a letter, so never an address; and
never the console's host or a name under it. Whether one is a public suffix, which Helm has no list
to tell, D-155 leaves to the installer and the governance plane, neither built yet. A list that is not empty needs public certificates, since only the ACME
account certifies a domain of the company's own, and needs addresses on HTTPS alone, since a
mapping's route carries an address's annotations.
*/}}
{{- define "ehos.allowedDomains" -}}
{{- $allowed := ((.Values.environments | default dict).domains | default dict).allowed | default list -}}
{{- if not (kindIs "slice" $allowed) -}}
{{- fail "environments.domains.allowed must be a list of domains" -}}
{{- end -}}
{{- if $allowed -}}
{{- if not (include "ehos.publicCertificates" .) -}}
{{- fail "environments.domains.allowed needs publicCertificates.enabled: a mapped domain's certificate is the ACME account's (D-155)" -}}
{{- end -}}
{{- /* D-155's third driver: plain HTTP never serves a production application. Without httpsOnly an
address's Ingress, and so a mapping's, which carries the same annotations, is served on port 80 too. */ -}}
{{- if not (include "ehos.applicationHttpsOnly" .) -}}
{{- fail "environments.domains.allowed needs environments.ingress.httpsOnly: a mapped domain answers on HTTPS alone (D-155)" -}}
{{- end -}}
{{- $host := include "ehos.host" . -}}
{{- range $domain := $allowed -}}
{{- if not (and (kindIs "string" $domain) (le (len $domain) 200) (regexMatch `^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\.)+[a-z]([-a-z0-9]{0,61}[a-z0-9])?$` $domain)) -}}
{{- fail (printf "environments.domains.allowed: %v is not a lowercase A-label of at least two labels and at most 200 characters, such as client.example" $domain) -}}
{{- end -}}
{{- if or (eq $domain $host) (hasSuffix (printf ".%s" $host) $domain) -}}
{{- fail (printf "environments.domains.allowed: %s is the console's host or a name under it, %s, which no mapping may claim" $domain $host) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson (uniq $allowed) -}}
{{- end -}}

{{/*
D-155 (#1250): an RE2 pattern of a name under an allowed domain, the domain itself or any name
under it on a label boundary, each label a lowercase DNS label; or "" when none is allowed.
*/}}
{{- define "ehos.allowedDomainsPattern" -}}
{{- $quoted := list -}}
{{- range (include "ehos.allowedDomains" . | fromJsonArray) -}}
{{- $quoted = append $quoted (regexQuoteMeta .) -}}
{{- end -}}
{{- if $quoted -}}
{{- printf "^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\\.)*(%s)$" (join "|" $quoted) -}}
{{- end -}}
{{- end -}}

{{/*
The names of the two ACME ClusterIssuers (D-158). The admission policies name them, as the local
CA's names `ehos-local-ca`.
*/}}
{{- define "ehos.acmeConsoleIssuer" -}}ehos-acme-console{{- end -}}
{{- define "ehos.acmeAddressesIssuer" -}}ehos-acme-addresses{{- end -}}

{{/*
What every Ingress the operator makes for an application carries (D-62), as JSON. A missing value,
under `--reuse-values` from before it existed, is no class, no annotation and no certificate.
Where TLS ends at these Ingresses and `httpsOnly` holds (#578), the installer's annotations gain
Traefik's: the TLS entrypoint alone, and HSTS ahead of any middlewares the installer names.
*/}}
{{- define "ehos.applicationIngress" -}}
{{- $ingress := (.Values.environments | default dict).ingress | default dict -}}
{{- $class := $ingress.className | default "" | toString -}}
{{- if and $class (not (include "ehos.dnsSubdomain" $class)) -}}
{{- fail (printf "environments.ingress.className: %q is not a class name: a DNS subdomain of at most 253 characters" $class) -}}
{{- end -}}
{{- $annotations := deepCopy ($ingress.annotations | default dict) -}}
{{- range $key, $value := $annotations -}}
{{- if not (kindIs "string" $value) -}}
{{- fail (printf "environments.ingress.annotations.%s must be a string" $key) -}}
{{- end -}}
{{- end -}}
{{- /* D-158: with public certificates, every address's certificate is the ACME account's. */ -}}
{{- if include "ehos.publicCertificates" . -}}
{{- $issuer := include "ehos.acmeAddressesIssuer" . -}}
{{- $given := get $annotations "cert-manager.io/cluster-issuer" | default "" -}}
{{- if not (has $given (list "" $issuer)) -}}
{{- fail (printf "environments.ingress.annotations names the ClusterIssuer %q: with publicCertificates.enabled every address's certificate is %s's, so name it or none" $given $issuer) -}}
{{- end -}}
{{- range $key := list "cert-manager.io/issuer" "cert-manager.io/issuer-kind" "cert-manager.io/issuer-group" -}}
{{- if hasKey $annotations $key -}}
{{- fail (printf "environments.ingress.annotations names %s: with publicCertificates.enabled every address's certificate is the ACME ClusterIssuer's, which cert-manager would no longer read" $key) -}}
{{- end -}}
{{- end -}}
{{- $_ := set $annotations "cert-manager.io/cluster-issuer" $issuer -}}
{{- end -}}
{{- if include "ehos.applicationHttpsOnly" . -}}
{{- $_ := set $annotations "traefik.ingress.kubernetes.io/router.entrypoints" "websecure" -}}
{{- $_ := set $annotations "traefik.ingress.kubernetes.io/router.tls" "true" -}}
{{- $key := "traefik.ingress.kubernetes.io/router.middlewares" -}}
{{- $hsts := printf "%s-%s@kubernetescrd" (include "ehos.ingressNamespace" .) (include "ehos.name" (dict "context" . "component" "application-hsts")) -}}
{{- $_ := set $annotations $key (compact (list $hsts (get $annotations $key)) | join ",") -}}
{{- end -}}
{{- toJson (dict "className" $class "annotations" $annotations "tls" (eq ($ingress.tls | toString) "true")) -}}
{{- end -}}

{{/*
Whether application addresses answer on HTTPS alone (#578): TLS ends at the Ingresses the operator
makes (`environments.ingress.tls`) and `environments.ingress.httpsOnly` is not `false`; a missing
value, under `--reuse-values` from before it existed, holds. "true" or "".
*/}}
{{- define "ehos.applicationHttpsOnly" -}}
{{- $ingress := (.Values.environments | default dict).ingress | default dict -}}
{{- if and (hasKey $ingress "httpsOnly") (not (kindIs "invalid" $ingress.httpsOnly)) (not (kindIs "bool" $ingress.httpsOnly)) -}}
{{- fail "environments.ingress.httpsOnly must be true or false" -}}
{{- end -}}
{{- if and (eq ($ingress.tls | toString) "true") (ne ($ingress.httpsOnly | toString) "false") -}}true{{- end -}}
{{- end -}}

{{/*
The registry prefixes an environment runs images from, as a JSON list: the policy's pattern, the
policy's message and the governance plane's `EHOS_IMAGES_ALLOWED` are all made from it, so EHOS
refuses what the policy would (D-55, D-237). Each is checked here, before it reaches an expression.
The operator's prefixes come first, then `ghcr.io/<owner>/` when the GitHub App's owner is given
(D-237, #2559).
*/}}
{{- define "ehos.allowedImagePrefixes" -}}
{{- $prefixes := list -}}
{{- range (required "environments.allowedImagePrefixes is required: the registries a pod in an environment may pull from (D-55)" (.Values.environments | default dict).allowedImagePrefixes) -}}
{{- if not (regexMatch "^[a-z0-9]([a-z0-9._-]*[a-z0-9])?(:[0-9]+)?(/[a-z0-9._-]+)*/$" .) -}}
{{- fail (printf "environments.allowedImagePrefixes: %q must be a registry, with an optional port and path, ending in a slash" .) -}}
{{- end -}}
{{- $prefixes = append $prefixes . -}}
{{- end -}}
{{- with (include "ehos.githubApp" . | fromJson).owner -}}
{{- $prefixes = append $prefixes (printf "ghcr.io/%s/" .) -}}
{{- end -}}
{{- if not $prefixes -}}
{{- fail "environments.allowedImagePrefixes is empty: no pod could run in an environment (D-55)" -}}
{{- end -}}
{{- $prefixes | uniq | toJson -}}
{{- end -}}

{{/*
The images a pod in an environment may run, as an RE2 pattern: one of the allowed prefixes, then a
repository, then a digest, never a tag (D-55, docs/architecture/operation/operator-and-cluster-objects.md).
`Ehos.Images` makes the same pattern from `EHOS_IMAGES_ALLOWED`.
*/}}
{{- define "ehos.allowedImagesPattern" -}}
{{- $prefixes := list -}}
{{- range (include "ehos.allowedImagePrefixes" . | fromJsonArray) -}}
{{- $prefixes = append $prefixes (regexQuoteMeta .) -}}
{{- end -}}
{{- $pattern := printf "^(%s)[^@]+@sha256:[a-f0-9]{64}$" (join "|" $prefixes) -}}
{{- /* D-54: a binding's grants Job runs EHOS's own image in the environment, by this pattern. */ -}}
{{- if not (regexMatch $pattern (include "ehos.image" .)) -}}
{{- fail (printf "the image %s does not match environments.allowedImagePrefixes: a binding's grants Job, which runs it in an environment, would be refused (D-54)" (include "ehos.image" .)) -}}
{{- end -}}
{{- $pattern -}}
{{- end -}}

{{/*
The namespace of the managed data resources (D-54), fixed as ehos-system is: the operator's
admission policies name it.
*/}}
{{- /*
D-117: every environment's addresses, apart from what its applications hold (#828).
*/ -}}
{{- define "ehos.addressesNamespace" -}}
ehos-addresses
{{- end }}

{{/* D-135 (#918): the namespace of the applications' egress proxies. */}}
{{- define "ehos.egressNamespace" -}}
ehos-egress
{{- end }}

{{/*
D-206: the namespace of every application's bus proxy, as Ehos.Operator.BusProxy names it.
*/}}
{{- define "ehos.busNamespace" -}}
ehos-bus
{{- end }}

{{/*
D-117: the namespace the installer installs Traefik in, which it reads beside ehos-addresses. It is
named, never a value: `environments.ingressController.namespace` may still be kube-system on a
release from before ehosctl installed Traefik, and what the chart writes here is read only here.
*/}}
{{- define "ehos.ingressNamespace" -}}
ehos-ingress
{{- end }}

{{- define "ehos.dataNamespace" -}}
ehos-data
{{- end -}}

{{/*
D-171, #1604: the instances the keeper sweeps, as a JSON list of names: the listed instances, then
each instance taken out of the list whose Cluster is kept with the chart's ehos-pods-<name>
Service (D-178), by name. EHOS opens no session on an instance it does not list (#1817), but a
connection open when the instance left the list stays until the keeper ends it, and the keeper
has no token for the cluster's API to find the instance itself. A chart rendered without the
cluster (helm template, Argo CD) gets nothing from lookup, and so gives the listed instances only.
*/}}
{{- define "ehos.keeperInstances" -}}
{{- $data := include "ehos.dataNamespace" . -}}
{{- $names := list -}}
{{- range (include "ehos.dataInstances" . | fromJsonArray) -}}
{{- $names = append $names .name -}}
{{- end -}}
{{- $kept := list -}}
{{- range ((lookup "v1" "Service" $data "").items | default list) -}}
{{- $instance := trimPrefix "ehos-pods-" .metadata.name -}}
{{- $labels := .metadata.labels | default dict -}}
{{- if and (hasPrefix "ehos-pods-" .metadata.name) (eq (get $labels "app.kubernetes.io/component") "data") (eq (get $labels "ehos.empowered.house/resource") $instance) (not (has $instance $names)) (regexMatch "^[a-z]([-a-z0-9]{0,48}[a-z0-9])?$" $instance) (lookup "postgresql.cnpg.io/v1" "Cluster" $data $instance) -}}
{{- $kept = append $kept $instance -}}
{{- end -}}
{{- end -}}
{{- toJson (concat $names (sortAlpha $kept)) -}}
{{- end -}}

{{/*
The managed PostgreSQL instances, checked, as a JSON list: each with its name, the major version
its image runs, and what its Cluster needs, its PostgreSQL settings (`parameters`) among them.
`dataResources` arrived in 0.3.0; under
`helm upgrade --reuse-values` from before it the list is empty, so nothing is installed and an
environment has nothing to bind a database to, which refuses a deployment that needs one (FM-28).
*/}}
{{- define "ehos.dataInstances" -}}
{{- $instances := list -}}
{{- $names := dict -}}
{{- range ((.Values.dataResources | default dict).postgres | default list) -}}
{{- $name := required "dataResources.postgres[].name is required" .name -}}
{{- if not (regexMatch "^[a-z]([-a-z0-9]{0,48}[a-z0-9])?$" $name) -}}
{{- fail (printf "dataResources.postgres: %q must be a DNS label starting with a letter, of at most 50 characters (D-54)" $name) -}}
{{- end -}}
{{- /* The operator creates Secrets in ehos-data under ehos-role-, and made them under ehos-sessions- (D-55, D-171):
an instance named so would have CloudNativePG's own Secrets, its client CA's among them, there too. */ -}}
{{- if hasPrefix "ehos-" $name -}}
{{- fail (printf "dataResources.postgres: %q must not start with ehos-, which names the operator's Secrets in ehos-data" $name) -}}
{{- end -}}
{{- if hasKey $names $name -}}
{{- fail (printf "dataResources.postgres: %q is listed twice" $name) -}}
{{- end -}}
{{- $_ := set $names $name true -}}
{{- $version := required (printf "dataResources.postgres %s: version, the major version its image runs, is required" $name) .version -}}
{{- /* A values file gives a float64, `--set` an int64. Ehos.Resources.settings/1 takes 1 to 999. */ -}}
{{- if not (and (or (kindIs "float64" $version) (kindIs "int64" $version) (kindIs "int" $version)) (eq (float64 (int $version)) (float64 $version)) (ge (int $version) 1) (le (int $version) 999)) -}}
{{- fail (printf "dataResources.postgres %s: version must be a PostgreSQL major version from 1 to 999, such as 18" $name) -}}
{{- end -}}
{{- $image := required (printf "dataResources.postgres %s: imageName is required" $name) .imageName -}}
{{- if not (regexMatch "@sha256:[a-f0-9]{64}$" $image) -}}
{{- fail (printf "dataResources.postgres %s: imageName must be pinned by digest (D-54)" $name) -}}
{{- end -}}
{{- /* Only a missing key, or null, is none: `default` would also take false, 0 or "" for none. */ -}}
{{- $given := dict -}}
{{- if and (hasKey . "parameters") (not (kindIs "invalid" .parameters)) -}}
{{- $given = .parameters -}}
{{- end -}}
{{- if not (kindIs "map" $given) -}}
{{- fail (printf "dataResources.postgres %s: parameters must be a map of PostgreSQL's settings, such as shared_buffers: 64MB" $name) -}}
{{- end -}}
{{- /* #524: each a setting's name and a scalar, as text, a whole number without an exponent, since a
values file gives numbers as float64. Refused too, by family since each PostgreSQL release adds to
them: what would weaken TLS (D-59) or the passwords' hashing, and what would log the statements that
set roles' passwords (D-54): every `ssl*`, `scram_*`, `password_*`, `log_*` and `debug_*`, and
the extensions' that log statements, `pgaudit.*` (which CloudNativePG loads when one is set) and
`auto_explain.*`.
CloudNativePG refuses the settings it fixes itself. */ -}}
{{- $parameters := dict -}}
{{- range $setting, $value := $given -}}
{{- if not (regexMatch "^[a-z_][a-z0-9_.]*$" $setting) -}}
{{- fail (printf "dataResources.postgres %s: %q is not a PostgreSQL setting's name" $name $setting) -}}
{{- end -}}
{{- if regexMatch "^(ssl|scram_|password_|log_|debug_|pgaudit\\.|auto_explain\\.)" $setting -}}
{{- fail (printf "dataResources.postgres %s: %s is EHOS's to keep: it would weaken TLS or the passwords' hashing, or log the statements that set roles' passwords" $name $setting) -}}
{{- end -}}
{{- if or (kindIs "map" $value) (kindIs "slice" $value) (kindIs "invalid" $value) -}}
{{- fail (printf "dataResources.postgres %s: %s must be a single value" $name $setting) -}}
{{- end -}}
{{- if has $setting (list "reserved_connections" "authentication_timeout" "max_prepared_transactions") -}}
{{- fail (printf "dataResources.postgres %s: %s is EHOS's to keep (D-149); reservedConnections and sessionConnections size an instance's connections" $name $setting) -}}
{{- end -}}
{{- if and (kindIs "float64" $value) (eq (float64 (int64 $value)) $value) -}}
{{- $_ := set $parameters $setting (printf "%d" (int64 $value)) -}}
{{- else -}}
{{- $_ := set $parameters $setting (toString $value) -}}
{{- end -}}
{{- end -}}
{{- /* D-149: the connections an instance keeps for its applications' roles and the 3 of EHOS's own
role that ends people's sessions (D-171), and how many its people's sessions may take. Both are fixed when the instance starts, so they are named
here, and must fit beside the superuser's within max_connections, PostgreSQL's defaults where
`parameters` does not set them. */ -}}
{{- if lt (int $version) 16 -}}
{{- fail (printf "dataResources.postgres %s: version must be 16 or later, which keeps connections for the applications (D-149)" $name) -}}
{{- end -}}
{{- $reserved := 40 -}}
{{- if hasKey . "reservedConnections" -}}
{{- $reserved = include "ehos.wholeNumber" (dict "value" .reservedConnections "what" (printf "dataResources.postgres %s: reservedConnections" $name)) | int -}}
{{- end -}}
{{- $sessions := 10 -}}
{{- if hasKey . "sessionConnections" -}}
{{- $sessions = include "ehos.wholeNumber" (dict "value" .sessionConnections "what" (printf "dataResources.postgres %s: sessionConnections" $name)) | int -}}
{{- end -}}
{{- if le $reserved 3 -}}
{{- fail (printf "dataResources.postgres %s: reservedConnections must be more than the 3 EHOS keeps for itself, to keep connections for the applications too (D-149)" $name) -}}
{{- end -}}
{{- $max := include "ehos.wholeNumber" (dict "value" (get $parameters "max_connections" | default "100") "what" (printf "dataResources.postgres %s: max_connections" $name)) | int -}}
{{- $superuser := include "ehos.wholeNumber" (dict "value" (get $parameters "superuser_reserved_connections" | default "3") "what" (printf "dataResources.postgres %s: superuser_reserved_connections" $name)) | int -}}
{{- if or (gt (add $superuser $reserved $sessions) $max) (ge (add $superuser $reserved) $max) -}}
{{- fail (printf "dataResources.postgres %s: superuser_reserved_connections (%d), reservedConnections (%d) and sessionConnections (%d) must fit within max_connections (%d), leaving at least one connection unreserved (D-149)" $name $superuser $reserved $sessions $max) -}}
{{- end -}}
{{- $_ := set $parameters "reserved_connections" (toString $reserved) -}}
{{- $_ := set $parameters "authentication_timeout" "5s" -}}
{{- $_ := set $parameters "max_prepared_transactions" "0" -}}
{{- /* Each sign-in, with its role, leads to a session's person (D-149); before 18 the setting is on or off. */ -}}
{{- $_ := set $parameters "log_connections" (ternary "authorization" "on" (ge (int $version) 18)) -}}
{{- $instances = append $instances (dict
      "name" $name
      "version" (int $version)
      "imageName" $image
      "instances" (.instances | default 1)
      "storageSize" (required (printf "dataResources.postgres %s: storageSize is required" $name) .storageSize)
      "storageClass" (.storageClass | default "")
      "resources" (.resources | default dict)
      "parameters" $parameters
      "reservedConnections" $reserved
      "sessionConnections" $sessions) -}}
{{- end -}}
{{- toJson $instances -}}
{{- end -}}

{{/*
D-170: the PostgreSQL databases outside the installation, checked, as a JSON list: each with its
name, the major version it runs, the one database EHOS is given there (`host`, `port`,
`database`), the certificates that signed its server's (`ca`), the IPv4 ranges it answers from,
the Secret in ehos-data that holds the managing role, the administrator's own role, "" when
none is given, and whether the administrator marked it gone for good (D-192).
*/}}
{{- define "ehos.dataExternal" -}}
{{- $resources := .Values.dataResources | default dict -}}
{{- $given := $resources.external | default list -}}
{{- if not (kindIs "slice" $given) -}}
{{- fail "dataResources.external must be a list of databases outside the installation" -}}
{{- end -}}
{{- $names := dict -}}
{{- range (include "ehos.dataInstances" . | fromJsonArray) -}}
{{- $_ := set $names .name "dataResources.postgres" -}}
{{- end -}}
{{- $databases := list -}}
{{- $locations := dict -}}
{{- range $given -}}
{{- if not (kindIs "map" .) -}}
{{- fail "dataResources.external: each entry must be a map with a name, a version, a host, a database, a ca, addressRanges and a managingRoleSecret" -}}
{{- end -}}
{{- $name := required "dataResources.external[].name is required" .name -}}
{{- if not (and (kindIs "string" $name) (regexMatch "^[a-z]([-a-z0-9]{0,48}[a-z0-9])?$" $name)) -}}
{{- fail (printf "dataResources.external: %q must be a DNS label starting with a letter, of at most 50 characters (D-54)" (toString $name)) -}}
{{- end -}}
{{- if hasPrefix "ehos-" $name -}}
{{- fail (printf "dataResources.external: %q must not start with ehos-, which names EHOS's own objects in ehos-data" $name) -}}
{{- end -}}
{{- if eq (get $names $name) "dataResources.postgres" -}}
{{- fail (printf "dataResources.external: %q is also in dataResources.postgres; a resource has one name in both lists (D-170)" $name) -}}
{{- end -}}
{{- if hasKey $names $name -}}
{{- fail (printf "dataResources.external: %q is listed twice" $name) -}}
{{- end -}}
{{- $_ := set $names $name "dataResources.external" -}}
{{- $version := required (printf "dataResources.external %s: version, the major version of PostgreSQL it runs, is required" $name) .version -}}
{{- if not (and (or (kindIs "float64" $version) (kindIs "int64" $version) (kindIs "int" $version)) (eq (float64 (int $version)) (float64 $version)) (ge (int $version) 1) (le (int $version) 999)) -}}
{{- fail (printf "dataResources.external %s: version must be a PostgreSQL major version from 1 to 999, such as 17" $name) -}}
{{- end -}}
{{- if lt (int $version) 16 -}}
{{- fail (printf "dataResources.external %s: version must be 16 or later, which keeps connections for the applications (D-149)" $name) -}}
{{- end -}}
{{- /* The name that the server's certificate carries, and that the administrator controls: a
restore makes a new instance, and the name then points at it (D-170). An address is refused, since
a managed database changes it when it fails over. The last label starts with a letter, so an IPv4
address is never a name here. One trailing dot is kept as given: Cloud SQL's certificate names the
instance with it, and libpq and Erlang's TLS match the name only in that form (#1774). */ -}}
{{- $host := required (printf "dataResources.external %s: host, the DNS name of the database's server, is required" $name) .host -}}
{{- if not (and (kindIs "string" $host) (le (len $host) 253) (regexMatch `^([a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?\.)+[a-z]([-a-z0-9]{0,61}[a-z0-9])?\.?$` $host)) -}}
{{- fail (printf "dataResources.external %s: host must be a lowercase DNS name with a dot, such as db.example.com, not an address" $name) -}}
{{- end -}}
{{- $port := 5432 -}}
{{- if and (hasKey . "port") (not (kindIs "invalid" .port)) -}}
{{- $port = include "ehos.wholeNumber" (dict "value" .port "what" (printf "dataResources.external %s: port" $name)) | int -}}
{{- end -}}
{{- if or (lt $port 1) (gt $port 65535) -}}
{{- fail (printf "dataResources.external %s: port must be from 1 to 65535" $name) -}}
{{- end -}}
{{- /* An identifier PostgreSQL takes unquoted, so a connection's URI and every statement name it
as it is. */ -}}
{{- $database := required (printf "dataResources.external %s: database, the database EHOS is given on the server, is required" $name) .database -}}
{{- if not (and (kindIs "string" $database) (regexMatch "^[a-z_][a-z0-9_]{0,62}$" $database)) -}}
{{- fail (printf "dataResources.external %s: database must be a lowercase PostgreSQL name of at most 63 characters: letters, digits and _, not starting with a digit" $name) -}}
{{- end -}}
{{- $ca := required (printf "dataResources.external %s: ca, the certificates that signed the server's, in PEM, is required" $name) .ca -}}
{{- if not (and (kindIs "string" $ca) (contains "-----BEGIN CERTIFICATE-----" $ca)) -}}
{{- fail (printf "dataResources.external %s: ca must hold one or more certificates in PEM" $name) -}}
{{- end -}}
{{- if contains "PRIVATE KEY" $ca -}}
{{- fail (printf "dataResources.external %s: ca holds a private key; give the certificates alone" $name) -}}
{{- end -}}
{{- $ranges := list -}}
{{- if not (and (kindIs "slice" .addressRanges) .addressRanges) -}}
{{- fail (printf "dataResources.external %s: addressRanges must list the IPv4 ranges the database answers from, such as 10.20.0.0/24" $name) -}}
{{- end -}}
{{- range .addressRanges -}}
{{- $range := include "ehos.ipv4Range" (dict "range" . "what" (printf "dataResources.external %s: addressRanges" $name)) -}}
{{- if has $range $ranges -}}
{{- fail (printf "dataResources.external %s: addressRanges lists %s twice" $name $range) -}}
{{- end -}}
{{- $ranges = append $ranges $range -}}
{{- end -}}
{{- /* A Secret the administrator makes in ehos-data. The operator writes the passwords' Secrets
under ehos-role-, and EHOS 0.24.0 to 0.28.0 wrote ehos-sessions- (D-170). */ -}}
{{- $secret := required (printf "dataResources.external %s: managingRoleSecret, the Secret in ehos-data that holds the managing role, is required" $name) .managingRoleSecret -}}
{{- if not (and (kindIs "string" $secret) (le (len $secret) 253) (regexMatch `^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)*$` $secret)) -}}
{{- fail (printf "dataResources.external %s: managingRoleSecret must be the name of a Secret: lowercase letters, digits, - and ." $name) -}}
{{- end -}}
{{- if or (hasPrefix "ehos-role-" $secret) (hasPrefix "ehos-sessions-" $secret) -}}
{{- fail (printf "dataResources.external %s: managingRoleSecret must not start with ehos-role- or ehos-sessions-, which name the operator's Secrets in ehos-data" $name) -}}
{{- end -}}
{{- /* CloudNativePG names an instance's own Secrets after it, its superuser's among them: a Job
that signs in with one would send that password to a server outside. An instance taken out of
dataResources.postgres keeps its Cluster and its Secrets, so its endings are refused whatever the
name before them (#1637). */ -}}
{{- /* ehosctl names its Secrets ehos-external-<name>, and no instance's name starts with ehos-:
the chart refuses one since 0.24.0. An instance named so before that, and taken out of the list,
would keep Secrets this lets through; none is known. */ -}}
{{- if not (hasPrefix "ehos-external-" $secret) -}}
{{- range list "superuser" "app" "replication" "ca" "server" "pull-secret" "pooler" -}}
{{- if hasSuffix (printf "-%s" .) $secret -}}
{{- fail (printf "dataResources.external %s: managingRoleSecret must not end with -superuser, -app, -replication, -ca, -server, -pull-secret or -pooler, which CloudNativePG gives the Secrets of an instance, one taken out of the list included" $name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $listed, $list := $names -}}
{{- if and (eq $list "dataResources.postgres") (hasPrefix (printf "%s-" $listed) $secret) -}}
{{- fail (printf "dataResources.external %s: managingRoleSecret must not start with %s-, which names the Secrets of the instance %s" $name $listed $listed) -}}
{{- end -}}
{{- end -}}
{{- /* A role on a cloud can be an identity's name, such as alice@example.com (D-170). EHOS's
roles start with ehos_, PostgreSQL's own with pg_, and public names every role. */ -}}
{{- $administrator := "" -}}
{{- if and (hasKey . "administratorRole") (not (kindIs "invalid" .administratorRole)) -}}
{{- $administrator = .administratorRole -}}
{{- if not (and (kindIs "string" $administrator) (regexMatch `^[A-Za-z0-9_][A-Za-z0-9_.@+-]{0,62}$` $administrator)) -}}
{{- fail (printf "dataResources.external %s: administratorRole must be a role's name of at most 63 characters: letters, digits, _ . @ + and -" $name) -}}
{{- end -}}
{{- if regexMatch "^(?i)(ehos_|pg_|public$)" $administrator -}}
{{- fail (printf "dataResources.external %s: administratorRole must not start with ehos_ or pg_, nor be public: those name EHOS's roles and PostgreSQL's own" $name) -}}
{{- end -}}
{{- end -}}
{{- /* D-187: one entry for one database. Roles are the server's, and two entries' checks would
each grant the same groups to their own administratorRole and take them back from the other's.
The chart cannot tell that two names or ports reach one server; the README asks for one name. A
name and the same name with its trailing dot are one name (#1774). */ -}}
{{- $location := printf "%s:%v/%s" (trimSuffix "." $host) $port $database -}}
{{- if hasKey $locations $location -}}
{{- fail (printf "dataResources.external %s: %s is also %s's database; list a database once" $name $location (get $locations $location)) -}}
{{- end -}}
{{- $_ := set $locations $location $name -}}
{{- /* D-192: the administrator says the database is gone for good. The entry stays listed and
registered; the operator checks nothing there, and a teardown drops nothing. */ -}}
{{- $gone := false -}}
{{- if and (hasKey . "gone") (not (kindIs "invalid" .gone)) -}}
{{- if not (kindIs "bool" .gone) -}}
{{- fail (printf "dataResources.external %s: gone must be true or false" $name) -}}
{{- end -}}
{{- $gone = .gone -}}
{{- end -}}
{{- /* D-240: how the Jobs' and the workloads' logins there are bound to TLS. require unless
the administrator lowers it, for a server behind a proxy, or one that cannot bind. */ -}}
{{- $channelBinding := "require" -}}
{{- if and (hasKey . "channelBinding") (not (kindIs "invalid" .channelBinding)) -}}
{{- $channelBinding = .channelBinding -}}
{{- if not (has $channelBinding (list "require" "prefer" "disable")) -}}
{{- fail (printf "dataResources.external %s: channelBinding must be require, prefer or disable" $name) -}}
{{- end -}}
{{- end -}}
{{- $databases = append $databases (dict
      "name" $name
      "version" (int $version)
      "host" $host
      "port" $port
      "database" $database
      "ca" $ca
      "addressRanges" $ranges
      "managingRoleSecret" $secret
      "administratorRole" $administrator
      "gone" $gone
      "channelBinding" $channelBinding) -}}
{{- end -}}
{{- toJson $databases -}}
{{- end -}}

{{/*
An IPv4 range a database outside the installation answers from (D-170), `range`, named by `what`
when it is refused: not loopback, not in the link-local range, where a cloud serves its instances'
metadata, no wider than /20, and written with its address bits after the prefix at zero, as an
environment's network rule writes it, so admission compares the two as text.
*/}}
{{- define "ehos.ipv4Range" -}}
{{- $range := .range -}}
{{- if not (and (kindIs "string" $range) (regexMatch `^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}/(3[0-2]|[12]?[0-9])$` $range)) -}}
{{- fail (printf "%s: %q is not an IPv4 range, such as 10.20.0.0/24" .what (toString $range)) -}}
{{- end -}}
{{- $parts := splitList "/" $range -}}
{{- $octets := splitList "." (first $parts) -}}
{{- $prefix := last $parts | int -}}
{{- if lt $prefix 20 -}}
{{- fail (printf "%s: %s is wider than /20; list the database's own subnets" .what $range) -}}
{{- end -}}
{{- if eq (index $octets 0) "127" -}}
{{- fail (printf "%s: %s is loopback" .what $range) -}}
{{- end -}}
{{- if and (eq (index $octets 0) "169") (eq (index $octets 1) "254") -}}
{{- fail (printf "%s: %s is in the link-local range 169.254.0.0/16, where a cloud serves its instances' metadata" .what $range) -}}
{{- end -}}
{{- $address := 0 | int64 -}}
{{- range $octets -}}
{{- $address = add (mul $address 256) (int64 .) -}}
{{- end -}}
{{- $size := 1 | int64 -}}
{{- range until (sub 32 $prefix | int) -}}
{{- $size = mul $size 2 -}}
{{- end -}}
{{- $base := sub $address (mod $address $size) -}}
{{- if ne $base $address -}}
{{- fail (printf "%s: %s has address bits after its prefix; write it as %d.%d.%d.%d/%d" .what $range (div $base 16777216) (mod (div $base 65536) 256) (mod (div $base 256) 256) (mod $base 256) $prefix) -}}
{{- end -}}
{{- $range -}}
{{- end -}}

{{/*
A whole number of zero or more, given as a number or as its digits, as text: `value`, named by
`what` when it is not one.
*/}}
{{- define "ehos.wholeNumber" -}}
{{- $value := .value -}}
{{- if and (or (kindIs "float64" $value) (kindIs "int64" $value) (kindIs "int" $value)) (eq (float64 (int64 $value)) (float64 $value)) (ge (int64 $value) 0) -}}
{{- printf "%d" (int64 $value) -}}
{{- else if and (kindIs "string" $value) (regexMatch "^[0-9]{1,6}$" $value) -}}
{{- $value -}}
{{- else -}}
{{- fail (printf "%s must be a whole number of zero or more" .what) -}}
{{- end -}}
{{- end -}}

{{/*
D-162: the values of the company's DNS records, as the governance role reads them
(`EHOS_DOMAIN_RECORDS`, Ehos.Installation.Domain.values_from_env/1): all four, or `{}` when none is
given. The governance plane refuses to start on anything else; the chart refuses some of them.
*/}}
{{- define "ehos.domainRecords" -}}
{{- $records := (.Values.publicCertificates | default dict).records | default dict -}}
{{- $keys := list "address" "challenge" "consoleAccount" "addressesAccount" -}}
{{- $given := dict -}}
{{- range $key := $keys -}}
{{- with (get $records $key) -}}
{{- $_ := set $given $key (toString .) -}}
{{- end -}}
{{- end -}}
{{- if and $given (ne (len $given) (len $keys)) -}}
{{- fail "publicCertificates.records: give address, challenge, consoleAccount and addressesAccount, or none" -}}
{{- end -}}
{{- if $given -}}
{{- /* As :inet.parse_ipv4strict_address/1 reads one: no octet with a leading zero. */ -}}
{{- if not (regexMatch `^(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])(\.(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])){3}$` $given.address) -}}
{{- fail "publicCertificates.records.address must be an IPv4 address" -}}
{{- end -}}
{{- if not (regexMatch `^([a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9])?\.)+[a-z0-9-]{2,63}$` $given.challenge) -}}
{{- fail "publicCertificates.records.challenge must be a lowercase DNS name with no trailing dot" -}}
{{- end -}}
{{- range $key := list "consoleAccount" "addressesAccount" -}}
{{- if not (regexMatch `^https://[^\s"';]+$` (get $given $key)) -}}
{{- fail (printf "publicCertificates.records.%s must be an https URL" $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- toJson $given -}}
{{- end -}}

{{/*
What the installation is (D-90), as the governance role reads it (`EHOS_INSTALLATION`,
Ehos.Installation.settings/1): the fields given, the empty ones left out. `installation` is missing
under `helm upgrade --reuse-values` from before it, which says nothing.
*/}}
{{- define "ehos.installationSettings" -}}
{{- $fields := dict -}}
{{- range $key, $value := (.Values.installation | default dict) -}}
{{- if not (has $key (list "name" "provider" "region" "size")) -}}
{{- fail (printf "installation.%s: the installation is described by name, provider, region and size only (D-90)" $key) -}}
{{- end -}}
{{- if $value -}}
{{- if or (gt (len (toString $value)) 100) (regexMatch "[[:cntrl:]]" (toString $value)) -}}
{{- fail (printf "installation.%s must be one line of text of at most 100 characters (D-90)" $key) -}}
{{- end -}}
{{- $_ := set $fields $key (toString $value) -}}
{{- end -}}
{{- end -}}
{{- toJson $fields -}}
{{- end -}}

{{/*
The register's entries, as the governance role reads them (`EHOS_DATA_RESOURCES`,
Ehos.Resources.settings/1).
*/}}
{{- define "ehos.dataResourcesSettings" -}}
{{- $entries := list -}}
{{- range (include "ehos.dataInstances" . | fromJsonArray) -}}
{{- $entries = append $entries (dict "name" .name "kind" "postgres" "provider" "cloudnativepg" "version" (int .version) "sessionConnections" (int .sessionConnections)) -}}
{{- end -}}
{{- /* D-170: where the database is holds no secret, and a person sees it. EHOS opens no person's
session there, so none takes a connection. */ -}}
{{- range (include "ehos.dataExternal" . | fromJsonArray) -}}
{{- $entries = append $entries (dict "name" .name "kind" "postgres" "provider" "external" "version" (int .version) "host" .host "port" (int .port) "database" .database "sessionConnections" 0 "gone" .gone) -}}
{{- end -}}
{{- toJson $entries -}}
{{- end -}}

{{/*
Where CloudNativePG's operator runs (D-54, D-60), as JSON. It arrived in 0.3.0: under
`helm upgrade --reuse-values` from before it the chart refuses, as for `environments`, rather than
install network rules that would shut the operator out of its databases.
*/}}
{{- define "ehos.cloudnativepgOperator" -}}
{{- $operator := required "cloudnativepgOperator is required; `helm upgrade --reuse-values` from before 0.3.0 leaves it unset, so use --reset-then-reuse-values (D-60)" .Values.cloudnativepgOperator -}}
{{- $_ := required "cloudnativepgOperator.namespace is required" $operator.namespace -}}
{{- $_ := required "cloudnativepgOperator.podLabels is required" $operator.podLabels -}}
{{- toJson $operator -}}
{{- end -}}

{{/*
The data resources' CA (D-59), as JSON: the namespace cert-manager keeps its key in, which is
trust-manager's trust namespace, and how long its certificate lasts before cert-manager renews it
with the same key.
*/}}
{{- define "ehos.dataCa" -}}
{{- $ca := (.Values.dataResources | default dict).ca | default dict -}}
{{- toJson (dict
      "namespace" ($ca.namespace | default "cert-manager")
      "duration" ($ca.duration | default "87600h")) -}}
{{- end -}}

{{/*
Logs (D-93, D-94): whether they are collected, and the names and address the collector and the
store share. Collecting with neither the store nor a destination would read every pod's logs to
send them nowhere, so it is refused.
*/}}
{{- define "ehos.telemetryEnabled" -}}
{{- if .Values.telemetry.enabled -}}
{{- if and (not .Values.telemetry.store.enabled) (not .Values.telemetry.destination.endpoint) -}}
{{- fail "telemetry.enabled needs telemetry.store.enabled or telemetry.destination.endpoint: logs collected must go somewhere (D-93)" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{- define "ehos.telemetryCollector" -}}
{{- include "ehos.name" (dict "context" . "component" "telemetry-collector") -}}
{{- end -}}

{{- /* D-246: the collector of EHOS's own lines, beside the applications' on each node. */ -}}
{{- define "ehos.telemetryPlatformCollector" -}}
{{- include "ehos.name" (dict "context" . "component" "telemetry-platform-collector") -}}
{{- end -}}

{{- /*
D-246: the labels both log collectors' pods carry, by which the operator reads their counts and
the store's proxy lets them in.
*/ -}}
{{- define "ehos.logCollectorLabels" -}}
app.kubernetes.io/name: ehos
app.kubernetes.io/instance: {{ .Release.Name }}
ehos.empowered.house/log-collector: "true"
{{- end -}}

{{- define "ehos.telemetryStore" -}}
{{- include "ehos.name" (dict "context" . "component" "telemetry-store") -}}
{{- end -}}

{{/* D-233: the store of EHOS's own lines, tenant 2, which only the proxy reaches. */}}
{{- define "ehos.telemetryPlatformStore" -}}
{{- include "ehos.name" (dict "context" . "component" "telemetry-platform-store") -}}
{{- end -}}

{{/* D-232: the proxy in front of the store, which the collector and the governance plane reach. */}}
{{- define "ehos.telemetryStoreProxy" -}}
{{- include "ehos.name" (dict "context" . "component" "telemetry-store-proxy") -}}
{{- end -}}

{{/* The applications' store's own address, which only the proxy reaches. */}}
{{- define "ehos.telemetryStoreBackendUrl" -}}
{{- printf "http://%s.%s.svc.cluster.local:9428" (include "ehos.telemetryStore" .) (include "ehos.namespace" .) -}}
{{- end -}}

{{/* EHOS's own store's address, which only the proxy reaches (D-233). */}}
{{- define "ehos.telemetryPlatformStoreBackendUrl" -}}
{{- printf "http://%s.%s.svc.cluster.local:9428" (include "ehos.telemetryPlatformStore" .) (include "ehos.namespace" .) -}}
{{- end -}}

{{/* D-244: the security tenant's store, and its address behind the proxy. */}}
{{- define "ehos.telemetrySecurityStore" -}}
{{- include "ehos.name" (dict "context" . "component" "telemetry-security-store") -}}
{{- end -}}

{{- define "ehos.telemetrySecurityStoreBackendUrl" -}}
{{- printf "http://%s.%s.svc.cluster.local:9428" (include "ehos.telemetrySecurityStore" .) (include "ehos.namespace" .) -}}
{{- end -}}

{{/*
D-244: the namespaces whose pods' lines are the security tenant's, as a JSON list: k3s's own
(`kube-system`), the ingress controller's, EHOS's in `ehos-ingress` and the one
`environments.ingressController` names where it differs, CloudNativePG's operator's and
cert-manager's. EHOS's own namespace is never one of them, nor the applications' databases', nor
an environment's. Each name goes into a path the collector reads, so a name that is not a
namespace's is refused rather than let match every pod.
*/}}
{{- define "ehos.telemetrySecurityNamespaces" -}}
{{- $ingressController := (include "ehos.environmentSettings" . | fromJson).ingressController -}}
{{- $names := list "kube-system" (include "ehos.ingressNamespace" .) $ingressController.namespace .Values.cloudnativepgOperator.namespace (include "ehos.dataCa" . | fromJson).namespace -}}
{{- $kept := list -}}
{{- range ($names | uniq) -}}
{{- if and . (not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" .)) -}}
{{- fail (printf "the namespace %q, whose pods' lines are the security logs, is not a namespace's name: correct environments.ingressController.namespace, cloudnativepgOperator.namespace or dataResources.ca.namespace" .) -}}
{{- end -}}
{{- if and . (ne . (include "ehos.namespace" $)) (ne . (include "ehos.dataNamespace" $)) (not (hasPrefix "ehos-env-" .)) -}}
{{- $kept = append $kept . -}}
{{- end -}}
{{- end -}}
{{- toJson $kept -}}
{{- end -}}

{{/* The store's address for the collector and the governance plane: the proxy's (D-232). */}}
{{- define "ehos.telemetryStoreUrl" -}}
{{- printf "http://%s.%s.svc.cluster.local:8427" (include "ehos.telemetryStoreProxy" .) (include "ehos.namespace" .) -}}
{{- end -}}

{{/* #464: whether the governance plane reads logs, which only a store the chart runs keeps. */}}
{{- define "ehos.telemetryReadable" -}}
{{- if and (include "ehos.telemetryEnabled" .) .Values.telemetry.store.enabled -}}
true
{{- end -}}
{{- end -}}

{{/*
The Secret holding the store's credentials (D-232): the one named, or the one the chart generates.
`collector-password` inserts, `governance-password` selects, and `admin-key` is the store's alone.
*/}}
{{- define "ehos.telemetryStoreSecret" -}}
{{- .Values.telemetry.store.existingSecret | default (include "ehos.telemetryStore" .) -}}
{{- end -}}


{{/* An image of a component EHOS does not build, which must be pinned by digest. */}}
{{- define "ehos.pinnedImage" -}}
{{- $image := required (printf "%s is required, pinned by digest" .name) .image -}}
{{- if not (regexMatch "@sha256:[a-f0-9]{64}$" $image) -}}
{{- fail (printf "%s must be pinned by digest, <image>@sha256:<64 hex digits>, not %q" .name $image) -}}
{{- end -}}
{{- $image -}}
{{- end -}}

{{- /*
D-98: the ephemeral environments' settings, as EHOS_EPHEMERAL. A number from values is a float64 in a
values file and an int64 with --set: both are accepted, and what the governance plane would refuse
at start is refused here.
*/ -}}
{{- define "ehos.ephemeralSettings" -}}
{{- $given := (.Values.environments.ephemeral | default dict) -}}
{{- $fields := dict -}}
{{- range $key := list "defaultHours" "maxHours" "perApplication" "perInstallation" -}}
{{- $value := index $given $key -}}
{{- if not (kindIs "invalid" $value) -}}
{{- if or (not (or (kindIs "float64" $value) (kindIs "int64" $value) (kindIs "int" $value))) (ne (float64 $value) (float64 (int64 $value))) (lt (int64 $value) 1) -}}
{{- fail (printf "environments.ephemeral.%s must be a whole number from 1 (D-98)" $key) -}}
{{- end -}}
{{- $_ := set $fields $key (int64 $value) -}}
{{- end -}}
{{- end -}}
{{- $max := (get $fields "maxHours") | default 168 -}}
{{- if gt (int64 $max) 8784 -}}
{{- fail "environments.ephemeral.maxHours must be at most 8784 (D-98)" -}}
{{- end -}}
{{- if gt (int64 ((get $fields "defaultHours") | default 24)) (int64 $max) -}}
{{- fail "environments.ephemeral.defaultHours must be at most maxHours (D-98)" -}}
{{- end -}}
{{- toJson (merge $fields (include "ehos.ephemeralQuota" . | fromJson)) -}}
{{- end -}}

{{- /*
D-98: an ephemeral environment's quota and limits, unless its template names its own, and the
ceiling a template's quota is held to, by default production's quota. Refused here as the
governance plane and the operator refuse them at start (Ehos.Cluster.Quota): a ceiling or quota
that is not an object of at most 16 quantities, a quota key the ceiling does not name or a value
above the ceiling's; and limits that are not a list of at most 16 container items of
defaultRequest, default, max and min, each naming cpu, memory or ephemeral-storage (#586), in the order min ≤ defaultRequest
≤ default ≤ max, within the quota filled with the ceiling's keys (default and max within limits.*,
a default request within requests.*), with a default for each requests.* and limits.* it bounds.
*/ -}}
{{- define "ehos.ephemeralQuota" -}}
{{- $environments := .Values.environments | default dict -}}
{{- $given := $environments.ephemeral | default dict -}}
{{- $reuse := "is required; `helm upgrade --reuse-values` from a release before it leaves it unset, so use --reset-then-reuse-values (D-98)" -}}
{{- $ceiling := $given.ceiling | default $environments.quota | default dict -}}
{{- /*
#586: a ceiling of the installation's own, which may date from before ephemeral-storage was
bounded, takes production's bound for each disk key it leaves out, so an ephemeral environment's
quota bounds the disk and its limits must give every container a default for it.
*/ -}}
{{- if and (kindIs "map" $ceiling) (kindIs "map" $environments.quota) -}}
{{- $ceiling = deepCopy $ceiling -}}
{{- range $key := list "requests.ephemeral-storage" "limits.ephemeral-storage" -}}
{{- if and (not (hasKey $ceiling $key)) (hasKey $environments.quota $key) -}}
{{- $_ := set $ceiling $key (index $environments.quota $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- $quota := required (printf "environments.ephemeral.quota %s" $reuse) $given.quota -}}
{{- range $name, $map := dict "ceiling" $ceiling "quota" $quota -}}
{{- if not (kindIs "map" $map) -}}
{{- fail (printf "environments.ephemeral.%s is not an object of quantities (D-98)" $name) -}}
{{- end -}}
{{- if gt (len $map) 16 -}}
{{- fail (printf "environments.ephemeral.%s names more than 16 keys (D-98)" $name) -}}
{{- end -}}
{{- end -}}
{{- range $key, $value := $ceiling -}}
{{- $_ := include "ehos.quantity" (dict "name" (printf "environments.ephemeral.ceiling.%s" $key) "value" $value) -}}
{{- end -}}
{{- range $key, $value := $quota -}}
{{- if not (hasKey $ceiling $key) -}}
{{- fail (printf "environments.ephemeral.quota.%s is not a key environments.ephemeral.ceiling names (D-98)" $key) -}}
{{- end -}}
{{- $amount := include "ehos.quantity" (dict "name" (printf "environments.ephemeral.quota.%s" $key) "value" $value) | float64 -}}
{{- $most := include "ehos.quantity" (dict "name" (printf "environments.ephemeral.ceiling.%s" $key) "value" (index $ceiling $key)) | float64 -}}
{{- if gt $amount $most -}}
{{- fail (printf "environments.ephemeral.quota.%s must be at most the ceiling's %v (D-98)" $key (index $ceiling $key)) -}}
{{- end -}}
{{- end -}}
{{- $limits := required (printf "environments.ephemeral.limits %s" $reuse) $given.limits -}}
{{- if not (kindIs "slice" $limits) -}}
{{- fail "environments.ephemeral.limits is not a list (D-98)" -}}
{{- end -}}
{{- if gt (len $limits) 16 -}}
{{- fail "environments.ephemeral.limits has more than 16 items (D-98)" -}}
{{- end -}}
{{- include "ehos.noCpuLimit" (dict "name" "environments.ephemeral.limits" "limits" $limits) -}}
{{- $filled := merge (deepCopy $quota) $ceiling -}}
{{- $covered := dict -}}
{{- range $item := $limits -}}
{{- if or (ne (get $item "type") "Container") (gt (len $item) 5) -}}
{{- fail "environments.ephemeral.limits holds items of type Container only, with defaultRequest, default, max and min (D-98)" -}}
{{- end -}}
{{- range $kind, $resources := omit $item "type" -}}
{{- if not (has $kind (list "defaultRequest" "default" "max" "min")) -}}
{{- fail (printf "environments.ephemeral.limits: a container's %s is not one of defaultRequest, default, max, min (D-98)" $kind) -}}
{{- end -}}
{{- if not (kindIs "map" $resources) -}}
{{- fail (printf "environments.ephemeral.limits: a container's %s is not an object (D-98)" $kind) -}}
{{- end -}}
{{- range $resource, $value := $resources -}}
{{- if not (has $resource (list "cpu" "memory" "ephemeral-storage")) -}}
{{- fail (printf "environments.ephemeral.limits: a container's %s.%s is not one of cpu, memory, ephemeral-storage (D-98)" $kind $resource) -}}
{{- end -}}
{{- $_ := include "ehos.quantity" (dict "name" (printf "environments.ephemeral.limits[].%s.%s" $kind $resource) "value" $value) -}}
{{- end -}}
{{- end -}}
{{- /*
As Kubernetes defaults the item (SetDefaults_LimitRangeItem): a missing default is its max, a
missing default request its default, or else its min. Each is held to the quota, default and max
to limits.*, default request and min to requests.* or the quota's bare names, and gives the
defaults the quota needs.
*/ -}}
{{- range $resource := list "cpu" "memory" "ephemeral-storage" -}}
{{- $effective := dict -}}
{{- range $kind := list "min" "defaultRequest" "default" "max" -}}
{{- $resources := get $item $kind | default dict -}}
{{- if hasKey $resources $resource -}}{{- $_ := set $effective $kind (index $resources $resource) -}}{{- end -}}
{{- end -}}
{{- if and (not (hasKey $effective "default")) (hasKey $effective "max") -}}{{- $_ := set $effective "default" (index $effective "max") -}}{{- end -}}
{{- if not (hasKey $effective "defaultRequest") -}}
{{- if hasKey $effective "default" -}}{{- $_ := set $effective "defaultRequest" (index $effective "default") -}}
{{- else if hasKey $effective "min" -}}{{- $_ := set $effective "defaultRequest" (index $effective "min") -}}{{- end -}}
{{- end -}}
{{- range $bound := list (list "max" "limits") (list "default" "limits") (list "defaultRequest" "requests") (list "min" "requests") -}}
{{- $kind := index $bound 0 -}}
{{- if hasKey $effective $kind -}}
{{- $asked := include "ehos.quantity" (dict "name" "environments.ephemeral.limits[]" "value" (index $effective $kind)) | float64 -}}
{{- $keys := list (printf "%s.%s" (index $bound 1) $resource) -}}
{{- if eq (index $bound 1) "requests" -}}{{- $keys = append $keys $resource -}}{{- end -}}
{{- range $key := $keys -}}
{{- if hasKey $filled $key -}}
{{- $most := include "ehos.quantity" (dict "name" (printf "environments.ephemeral.quota.%s" $key) "value" (index $filled $key)) | float64 -}}
{{- if gt $asked $most -}}
{{- fail (printf "environments.ephemeral.limits: a container's %s.%s is more than the quota's %s (D-98)" $kind $resource $key) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if hasKey $effective "defaultRequest" -}}{{- $_ := set $covered (printf "requests.%s" $resource) true -}}{{- $_ := set $covered $resource true -}}{{- end -}}
{{- if hasKey $effective "default" -}}{{- $_ := set $covered (printf "limits.%s" $resource) true -}}{{- end -}}
{{- end -}}
{{- range $resource := list "cpu" "memory" "ephemeral-storage" -}}
{{- $previous := "" -}}
{{- $previousAmount := 0.0 -}}
{{- range $kind := list "min" "defaultRequest" "default" "max" -}}
{{- $resources := get $item $kind | default dict -}}
{{- if hasKey $resources $resource -}}
{{- $value := index $resources $resource -}}
{{- $amount := include "ehos.quantity" (dict "name" "environments.ephemeral.limits[]" "value" $value) | float64 -}}
{{- if and $previous (gt $previousAmount $amount) -}}
{{- fail (printf "environments.ephemeral.limits: a container's %s.%s is more than its %s (D-98)" $previous $resource $kind) -}}
{{- end -}}
{{- $previous = $kind -}}
{{- $previousAmount = $amount -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $key := list "cpu" "ephemeral-storage" "limits.cpu" "limits.ephemeral-storage" "limits.memory" "memory" "requests.cpu" "requests.ephemeral-storage" "requests.memory" -}}
{{- if and (hasKey $filled $key) (not (hasKey $covered $key)) -}}
{{- fail (printf "environments.ephemeral.limits give no default for %s, which the quota bounds (D-98)" $key) -}}
{{- end -}}
{{- end -}}
{{- toJson (dict "quota" $quota "limits" $limits "ceiling" $ceiling) -}}
{{- end -}}

{{- /*
A Kubernetes quantity (`500m`, `2`, `1.5Gi`, `512Mi`) in thousandths of its unit, as a number to
compare, from `.value`; refused, naming `.name`, when it is not one, as Ehos.Cluster.Quantity refuses
it: at most 19 digits and 9 after the point, and at most a signed 64-bit integer of thousandths. A
large whole number from a values file, a float64 Helm writes as an exponent, is written out whole.
Exponents written by hand (`1e3`) are not taken: values use suffixes.
*/ -}}
{{- define "ehos.quantity" -}}
{{- $text := toString .value -}}
{{- if and (kindIs "float64" .value) (contains "e+" $text) -}}{{- $text = printf "%.0f" .value -}}{{- end -}}
{{- $number := regexFind "^[0-9]{1,19}(\\.[0-9]{1,9})?" $text -}}
{{- $factors := dict "n" "0.000001" "u" "0.001" "m" "1" "" "1000" "k" "1000000" "M" "1000000000" "G" "1000000000000" "T" "1000000000000000" "P" "1000000000000000000" "E" "1000000000000000000000" "Ki" "1024000" "Mi" "1048576000" "Gi" "1073741824000" "Ti" "1099511627776000" "Pi" "1125899906842624000" "Ei" "1152921504606846976000" -}}
{{- $suffix := trimPrefix $number $text -}}
{{- if or (eq $number "") (not (hasKey $factors $suffix)) -}}
{{- fail (printf "%s: %q is not a quantity, such as 500m, 2, 512Mi or 1Gi (D-98)" .name $text) -}}
{{- end -}}
{{- $amount := mulf (float64 $number) (float64 (index $factors $suffix)) -}}
{{- /* EHOS holds a quantity in thousandths of its unit in a signed 64-bit integer. */ -}}
{{- if gt $amount 9223372036854775807.0 -}}
{{- fail (printf "%s: %q is more than EHOS holds (D-98)" .name $text) -}}
{{- end -}}
{{- $amount -}}
{{- end -}}

{{/*
The cluster's DNS, as a NetworkPolicy's egress rule, from `environments.dns`, which
`ehos.environmentSettings` requires. A rule with no ports admits every port, so an empty list is
refused rather than open every port of the DNS pods to each component.
*/}}
{{- define "ehos.dnsEgress" -}}
{{- $dns := (include "ehos.environmentSettings" . | fromJson).dns -}}
{{- if empty $dns.ports -}}
{{- fail "environments.dns.ports must name the DNS pods' ports: a rule with none admits every port" -}}
{{- end -}}
- to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: {{ $dns.namespace }}
      podSelector:
        matchLabels:
          {{- toYaml $dns.podLabels | nindent 10 }}
  ports:
    {{- toYaml $dns.ports | nindent 4 }}
{{- end -}}

{{/*
The API server's own addresses and port, as a NetworkPolicy's egress rule, from the cluster's
`kubernetes` EndpointSlice, after kube-router's translation, as they are when the chart is
installed or upgraded: a control plane that moves needs the chart applied again. A render without
the cluster falls back to dataResources.apiServer, whose default admits any address on 6443 (#431).
*/}}
{{- define "ehos.apiServerEgress" -}}
{{- $api := required "dataResources.apiServer is required" (.Values.dataResources | default dict).apiServer -}}
{{- $apiTo := list -}}
{{- $apiPorts := list -}}
{{- with lookup "discovery.k8s.io/v1" "EndpointSlice" "default" "kubernetes" -}}
{{- range .endpoints }}{{- range .addresses -}}
{{- $apiTo = append $apiTo (dict "ipBlock" (dict "cidr" (ternary (printf "%s/128" .) (printf "%s/32" .) (contains ":" .)))) -}}
{{- end }}{{- end -}}
{{- range .ports }}{{- $apiPorts = append $apiPorts (dict "port" (int .port) "protocol" (.protocol | default "TCP")) }}{{- end -}}
{{- end -}}
{{- if or (not $apiTo) (not $apiPorts) -}}
{{- $apiTo = list -}}
{{- range $api.cidrs }}{{- $apiTo = append $apiTo (dict "ipBlock" (dict "cidr" .)) }}{{- end -}}
{{- $apiPorts = $api.ports -}}
{{- end -}}
- to:
    {{- toYaml $apiTo | nindent 4 }}
  ports:
    {{- toYaml $apiPorts | nindent 4 }}
{{- end -}}

{{/*
D-99: OpenBao keeps the values of the secrets people supply. Whether it runs, its name, which is
also the audience of the tokens shown to it, its address, and its seal key's Secret.
*/}}
{{- define "ehos.secretsEnabled" -}}
{{- if (.Values.secrets | default dict).enabled -}}true{{- end -}}
{{- end -}}

{{- define "ehos.openbao" -}}
{{- include "ehos.name" (dict "context" . "component" "openbao") -}}
{{- end -}}

{{- define "ehos.openbaoUrl" -}}
{{- printf "https://%s.%s.svc:8200" (include "ehos.openbao" .) (include "ehos.namespace" .) -}}
{{- end -}}

{{- define "ehos.openbaoSealSecret" -}}
{{- .Values.secrets.seal.existingSecret | default (printf "%s-seal" (include "ehos.openbao" .)) -}}
{{- end -}}

{{/*
D-99: what the governance plane's server and the operator are given to reach OpenBao, `.role`
being `governance` or `operator`: its address, the CA its certificate verifies against, and a token
of their service account for OpenBao's audience alone, which the API server refuses, as OpenBao
refuses the API server's.
*/}}
{{- define "ehos.secretsEnv" -}}
- name: EHOS_SECRETS_URL
  value: {{ include "ehos.openbaoUrl" .context | quote }}
- name: EHOS_SECRETS_ROLE
  value: ehos-{{ .role }}
- name: EHOS_SECRETS_CA_FILE
  value: /etc/ehos/secrets/ca.crt
- name: EHOS_SECRETS_TOKEN_FILE
  value: /etc/ehos/secrets/token
{{- end -}}

{{- define "ehos.secretsVolumeMount" -}}
- name: secrets-backend
  mountPath: /etc/ehos/secrets
  readOnly: true
{{- end -}}

{{- define "ehos.secretsVolume" -}}
- name: secrets-backend
  projected:
    defaultMode: 292
    sources:
      - serviceAccountToken:
          path: token
          audience: {{ include "ehos.openbao" . }}
          expirationSeconds: 3600
      # The CA's certificate alone; its key stays in the Secret, which neither account may read.
      - secret:
          name: {{ include "ehos.openbao" . }}-ca
          items:
            - key: ca.crt
              path: ca.crt
{{- end -}}

{{- /*
D-125: every public IPv4 address, as one NetworkPolicy peer: everything but the private ranges,
the shared range carriers use, loopback, link-local (the cloud's metadata service, 169.254.169.254,
among it), the protocol and benchmarking ranges, the ranges reserved for documentation, and
multicast and above. The cluster's pods and Services are in the private ranges on every
installation EHOS makes. No IPv6 address is admitted at all.
*/ -}}
{{- define "ehos.publicAddresses" -}}
- ipBlock:
    cidr: 0.0.0.0/0
    except:
      - 0.0.0.0/8
      - 10.0.0.0/8
      - 100.64.0.0/10
      - 127.0.0.0/8
      - 169.254.0.0/16
      - 172.16.0.0/12
      - 192.0.0.0/24
      - 192.0.2.0/24
      - 192.168.0.0/16
      - 198.18.0.0/15
      - 198.51.100.0/24
      - 203.0.113.0/24
      - 224.0.0.0/3
{{- end -}}

{{/* D-125: the egress proxy's name, and its address as the governance plane is given it. */}}
{{- define "ehos.egressProxy" -}}
{{- include "ehos.name" (dict "context" . "component" "egress-proxy") -}}
{{- end -}}

{{- define "ehos.egressProxyAddress" -}}
{{- printf "%s.%s.svc.cluster.local:3128" (include "ehos.egressProxy" .) (include "ehos.namespace" .) -}}
{{- end -}}

{{- /*
D-135 (#692): Squid's external ACL helper. Each line is a lookup's channel, then the client hello's
server name, URL-quoted, "-" when the hello names none; the answer is the channel and OK when it
names one, ERR otherwise.
*/ -}}
{{- define "ehos.egressProxySniGiven" -}}
#!/bin/sh
while read -r channel name _rest; do
  if [ "$name" = "-" ]; then echo "$channel ERR"; else echo "$channel OK"; fi
done
{{- end -}}

{{- /*
D-125, D-135: Squid's configuration, the same as each application's proxy's, which the operator
writes (`Ehos.Operator.EgressProxy.config/1`, whose test holds the two equal): each host admitted on
port 443 alone, by the name in the CONNECT line and by the name the TLS client hello inside the
tunnel asks for, a hello that names none refused; everything else refused, plain HTTP among it.
That module's documentation says why each line is there (#692).
*/ -}}
{{- define "ehos.egressProxyConfig" -}}
http_port 3128 ssl-bump tls-cert=/tmp/proxy.pem generate-host-certificates=off
acl client_hello at_step SslBump1
external_acl_type sni_given ttl=3600 negative_ttl=3600 cache=1024 children-max=1 concurrency=1000 queue-size=8192 %#ssl::>sni /bin/sh /etc/squid/ehos/sni-given.sh
acl names_a_server external sni_given
{{- range $i, $host := .hosts }}
acl host_{{ add1 $i }} dstdomain -n {{ $host }}
acl port_{{ add1 $i }} port 443
acl name_{{ add1 $i }} ssl::server_name --client-requested {{ $host }}
{{- end }}
http_access deny !CONNECT
{{- range $i, $host := .hosts }}
http_access allow CONNECT host_{{ add1 $i }} port_{{ add1 $i }}
{{- end }}
http_access deny all
ssl_bump peek client_hello
ssl_bump terminate !names_a_server
{{- range $i, $host := .hosts }}
ssl_bump splice host_{{ add1 $i }} port_{{ add1 $i }} name_{{ add1 $i }}
{{- end }}
ssl_bump terminate all
cache deny all
cache_mem 0
logformat egress %Ss/%03>Hs %rm %#>rd:%>rP sni=%#.255ssl::>sni tls=%ssl::bump_mode from=%>a to=%<a:%<p sent=%>st received=%<st ms=%tr
acl asked has request
access_log stdio:/dev/stdout logformat=egress asked
cache_log stdio:/dev/stderr
pid_filename /tmp/squid.pid
coredump_dir /tmp
pinger_enable off
max_filedescriptors 1024
shutdown_lifetime 1 seconds
{{- end -}}

{{/*
"true" when the data gateway runs (D-149): `gateway.enabled`, data instances to reach, and the
console's TLS ended by the governance plane, whose address is passed through as the gateway's is;
empty otherwise.
*/}}
{{- define "ehos.gatewayEnabled" -}}
{{- $gateway := .Values.gateway | default dict -}}
{{- $instances := include "ehos.dataInstances" . | fromJsonArray -}}
{{- $tls := (.Values.governance.ingress.tls | default dict).secretName -}}
{{- if and (ne (toString $gateway.enabled) "false") $instances .Values.governance.ingress.enabled $tls -}}
true
{{- end -}}
{{- end -}}

{{/*
"true" when the MCP server runs (D-214): where the data gateway runs, whose internal listener it
reaches EHOS through, and the applications' Ingresses end TLS and serve HTTPS alone
(`ehos.applicationHttpsOnly`), unless `mcp.enabled` is `false`; empty otherwise. A missing value,
under `--reuse-values` from before it existed, means `true`. #2125: where a proxy in front ends the
applications' TLS, the server's network rule cannot reach the proxy, so each call to an application
would fail; and wherever Traefik also serves `mcp.<host>` on plain HTTP, an assistant token could
cross it in the clear: the server does not run there.
*/}}
{{- define "ehos.mcpEnabled" -}}
{{- $given := .Values.mcp | default dict -}}
{{- if and (hasKey $given "enabled") (not (kindIs "bool" $given.enabled)) -}}
{{- fail "mcp.enabled must be true or false" -}}
{{- end -}}
{{- if and (include "ehos.gatewayEnabled" .) (include "ehos.applicationHttpsOnly" .) (ne (toString $given.enabled) "false") -}}
true
{{- end -}}
{{- end -}}

{{/*
The data gateway's settings, as JSON. `helm upgrade --reuse-values` from a release before the
gateway leaves `gateway` or a key of it missing; a missing key is the default values.yaml gives,
and a key that is there is kept as it is, `0` included, for the range checks in gateway.yaml.
*/}}
{{- define "ehos.gatewaySettings" -}}
{{- $given := .Values.gateway | default dict -}}
{{- $settings := dict
  "replicas" 2
  "maxTunnels" 500
  "connectionsPerClient" 20
  "resources" (dict
    "requests" (dict "cpu" "100m" "memory" "80Mi" "ephemeral-storage" "32Mi")
    "limits" (dict "memory" "512Mi" "ephemeral-storage" "64Mi"))
  "relayResources" (dict
    "requests" (dict "cpu" "50m" "memory" "80Mi" "ephemeral-storage" "32Mi")
    "limits" (dict "memory" "512Mi" "ephemeral-storage" "64Mi"))
-}}
{{- range $key := list "replicas" "maxTunnels" "connectionsPerClient" "resources" "relayResources" -}}
{{- if hasKey $given $key -}}
{{- $_ := set $settings $key (get $given $key) -}}
{{- end -}}
{{- end -}}
{{- $settings | toJson -}}
{{- end -}}

{{/* The data gateway's host name, `data.<host>` (D-179). */}}
{{- define "ehos.gatewayHost" -}}
{{- printf "data.%s" (include "ehos.host" .) -}}
{{- end -}}

{{/* The MCP server's host name, `mcp.<host>` (D-214, D-215). */}}
{{- define "ehos.mcpHost" -}}
{{- printf "mcp.%s" (include "ehos.host" .) -}}
{{- end -}}

{{/*
"true" when the role `ei` runs (D-EI), which reads the production applications' exported views for
a recipient: only when `ei.enabled` is `true`, off by default, so no installation opens a path for
data that its installer did not ask for. It reaches EHOS through the data gateway's internal
listener and the applications at their public addresses, as the MCP server does
(`ehos.mcpEnabled`): turned on without the gateway, or where the applications' Ingresses do not
serve HTTPS alone, the chart fails rather than install a role that could not run or would carry a
recipient's token in the clear.
*/}}
{{- define "ehos.eiEnabled" -}}
{{- $given := .Values.ei | default dict -}}
{{- if and (hasKey $given "enabled") (not (kindIs "bool" $given.enabled)) -}}
{{- fail "ei.enabled must be true or false" -}}
{{- end -}}
{{- if eq (toString $given.enabled) "true" -}}
{{- if not (include "ehos.gatewayEnabled" .) -}}
{{- fail "ei.enabled needs the data gateway, whose internal listener the role reaches EHOS through: give the console's TLS to the governance plane (governance.ingress.tls), or set ei.enabled to false" -}}
{{- end -}}
{{- if not (include "ehos.applicationHttpsOnly" .) -}}
{{- fail "ei.enabled needs the applications' Ingresses to end TLS and serve HTTPS alone (environments.ingress.tls and httpsOnly), or the role cannot reach them: set them, or set ei.enabled to false" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/* The role `ei`'s host name, `ei.<host>` (D-EI). */}}
{{- define "ehos.eiHost" -}}
{{- printf "ei.%s" (include "ehos.host" .) -}}
{{- end -}}

{{/*
The role `ei`'s address, `https://ei.<host>/`, with its trailing slash: the audience of a
recipient's access token, and the one `resource` the token endpoint accepts, byte for byte (D-EI).
*/}}
{{- define "ehos.eiAddress" -}}
{{- printf "https://%s/" (include "ehos.eiHost" .) -}}
{{- end -}}

{{/*
The connections each pod of the role `ei` holds to the governance plane's internal listener: the
size of its pool there (`Ehos.Ei`). The chart adds them to the listener's connections (D-EI),
so the role's reads never take the gateway's or the MCP server's share.
*/}}
{{- define "ehos.eiGovernanceConnections" -}}
8
{{- end -}}

{{/* The audience of the token the data gateway presents to the governance plane's internal listener. */}}
{{- define "ehos.internalAudience" -}}
ehos-governance-internal
{{- end -}}

{{- /* D-206: the limits of the streams and of the accounts the operator makes for environments,
checked, as JSON: each a whole number above 0, and one account of each type within the store. */ -}}
{{- define "ehos.natsAccounts" -}}
{{- $events := .Values.events -}}
{{- $store := include "ehos.natsStoreBytes" . | int64 -}}
{{- $max := $events.streams.maxBytes -}}
{{- if not (and (or (kindIs "float64" $max) (kindIs "int64" $max) (kindIs "int" $max)) (gt (int64 $max) 0) (eq (float64 (int64 $max)) (float64 $max))) -}}
{{- fail (printf "events.streams.maxBytes must be a whole number of bytes above 0, not %v" $max) -}}
{{- end -}}
{{- $age := $events.streams.maxAgeHours -}}
{{- if not (and (or (kindIs "float64" $age) (kindIs "int64" $age) (kindIs "int" $age)) (gt (int64 $age) 0) (eq (float64 (int64 $age)) (float64 $age))) -}}
{{- fail (printf "events.streams.maxAgeHours must be a whole number of hours above 0, not %v" $age) -}}
{{- end -}}
{{- $result := dict "streamMaxBytes" (int64 $max) "streamMaxAgeHours" (int64 $age) -}}
{{- range $type := list "production" "ephemeral" -}}
{{- $account := index $events.accounts $type -}}
{{- range $field := list "streams" "consumers" -}}
{{- $value := index $account $field -}}
{{- if not (and (or (kindIs "float64" $value) (kindIs "int64" $value) (kindIs "int" $value)) (gt (int64 $value) 0) (eq (float64 (int64 $value)) (float64 $value))) -}}
{{- fail (printf "events.accounts.%s.%s must be a whole number above 0, not %v" $type $field $value) -}}
{{- end -}}
{{- end -}}
{{- /* An environment's status records each consumer of its account, up to 256 (#2107, #2113). */ -}}
{{- if gt (int64 $account.consumers) 256 -}}
{{- fail (printf "events.accounts.%s.consumers must be at most 256, the consumers an environment's status records, not %v" $type $account.consumers) -}}
{{- end -}}
{{- /* streams times maxBytes above the store, without a product that could pass int64's range */ -}}
{{- if gt (int64 $account.streams) (div $store (int64 $max)) -}}
{{- fail (printf "events.accounts.%s.streams times events.streams.maxBytes is more than the server's store, events.nats.storageSize times storePercent: one %s environment's account would not fit (D-206)" $type $type) -}}
{{- end -}}
{{- $_ := set $result $type (dict "streams" (int64 $account.streams) "consumers" (int64 $account.consumers)) -}}
{{- end -}}
{{- toJson $result -}}
{{- end -}}

{{- /*
D-206: the bytes JetStream may fill on each NATS server's volume: `storePercent` of `storageSize`.
*/ -}}
{{- define "ehos.natsStoreBytes" -}}
{{- $nats := .Values.events.nats -}}
{{- $size := toString $nats.storageSize -}}
{{- if not (regexMatch "^[1-9][0-9]*(Mi|Gi)$" $size) -}}
{{- fail (printf "events.nats.storageSize must be a whole number of Mi or Gi, such as 10Gi, not %q" $size) -}}
{{- end -}}
{{- $percent := int $nats.storePercent -}}
{{- if or (lt $percent 1) (gt $percent 95) -}}
{{- fail (printf "events.nats.storePercent must be between 1 and 95, not %v: the volume also holds the accounts and a margin (D-206)" $nats.storePercent) -}}
{{- end -}}
{{- $unit := ternary 1048576 1073741824 (hasSuffix "Mi" $size) -}}
{{- div (mul (int64 (trimSuffix "Mi" (trimSuffix "Gi" $size))) $unit $percent) 100 -}}
{{- end -}}

{{/*
A component's PodDisruptionBudget: a drain, or another eviction, stops one of its pods at a time,
so a role with several answers while each moves. With one pod it still lets the drain evict it; on
a server of one node, a role whose replacement cannot start while the node is cordoned waits for
it. A pod that is not ready may always be evicted, so a role that is down does not hold a drain.
NATS's pods count as healthy once they take connections, not once JetStream has caught them up.
`name`, `namespace` and `component` are the workload's.
*/}}
{{- define "ehos.disruptionBudget" -}}
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ .name }}
  namespace: {{ .namespace }}
  labels:
    {{- include "ehos.labels" .context | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
spec:
  maxUnavailable: 1
  unhealthyPodEvictionPolicy: AlwaysAllow
  selector:
    matchLabels:
      {{- include "ehos.selectorLabels" (dict "context" .context "component" .component) | nindent 6 }}
{{- end -}}

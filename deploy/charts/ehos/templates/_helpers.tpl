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

{{/* The image, by digest only (ARCHITECTURE.md §5.5). */}}
{{- define "ehos.image" -}}
{{- $digest := required "image.digest is required: EHOS runs an image by digest, never by tag" .Values.image.digest -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" $digest) -}}
{{- fail (printf "image.digest must be sha256:<64 hex digits>, not %q" $digest) -}}
{{- end -}}
{{- printf "%s@%s" .Values.image.repository $digest -}}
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

{{/* The console's public host name, which the chart cannot run without. */}}
{{- define "ehos.host" -}}
{{- required "governance.host is required: the public host name of the console" .Values.governance.host -}}
{{- end -}}

{{/* The name of the CloudNativePG Cluster that holds the governance database. */}}
{{- define "ehos.databaseCluster" -}}
{{- include "ehos.name" (dict "context" . "component" "governance-db") -}}
{{- end -}}

{{/*
Where the governance plane finds its database URL: the secret CloudNativePG generates for the
Cluster's application user (`<cluster>-app`, key `uri`), or a secret the installer names (D-30).
*/}}
{{- define "ehos.databaseUrl" -}}
{{- if .Values.governance.database.cloudnativepg.enabled -}}
name: {{ printf "%s-app" (include "ehos.databaseCluster" .) }}
key: uri
{{- else -}}
name: {{ required "governance.database.secretName is required when governance.database.cloudnativepg.enabled is false: the secret with the governance database's URL" .Values.governance.database.secretName }}
key: {{ .Values.governance.database.secretKey }}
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

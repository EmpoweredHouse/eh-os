{{- /*
D-128: whether four eyes holds on promotions, "true" or "false". `governance.promotion.fourEyes`
when it is given. Otherwise, from the cluster, so that no upgrade or reinstall turns it off:
- what the installation was last given or decided, kept in the ConfigMap `<name>-four-eyes`
  (governance-four-eyes.yaml), which outlives an uninstall;
- without it, an installation from before D-128: what its server runs with, or "true" for a server
  from before the setting, which had four eyes by D-105's default;
- "false" for a new installation: the cluster answers, and nothing an earlier installation keeps
  across an uninstall is there (the session key, or a session key of its own it names);
- "true" otherwise: a render without the cluster (`helm template`, Argo CD), or a reinstall over
  what an installation from before D-128 kept, where it cannot tell what it had. Such a tool gives
  the value instead, as values.yaml says.
`name` is the governance plane's.
*/ -}}
{{- define "ehos.fourEyes" -}}
{{- $given := (.context.Values.governance.promotion | default dict).fourEyes -}}
{{- if has (toString $given) (list "true" "false") -}}
{{ toString $given }}
{{- else if not (kindIs "invalid" $given) -}}
{{ fail (printf "governance.promotion.fourEyes must be true or false, not %q" (toString $given)) }}
{{- else -}}
{{- $namespace := include "ehos.namespace" .context -}}
{{- $answer := "true" -}}
{{- $recorded := dig "data" "fourEyes" "" (lookup "v1" "ConfigMap" $namespace (printf "%s-four-eyes" .name)) -}}
{{- if $recorded -}}
{{- $answer = ternary "false" "true" (eq $recorded "false") -}}
{{- else -}}
{{- with lookup "apps/v1" "Deployment" $namespace .name -}}
{{- range .spec.template.spec.containers -}}
{{- if eq .name "governance" -}}
{{- range .env -}}
{{- if eq .name "EHOS_PROMOTION_FOUR_EYES" -}}
{{- $answer = ternary "false" "true" (eq (toString .value) "false") -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- else -}}
{{- $cluster := lookup "v1" "Namespace" "" "kube-system" -}}
{{- $named := dig "secretKeyBase" "existingSecret" "" .context.Values.governance -}}
{{- $kept := lookup "v1" "Secret" $namespace (printf "%s-secret-key-base" .name) -}}
{{- if and $cluster (not $named) (not $kept) -}}
{{- $answer = "false" -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{ $answer }}
{{- end -}}
{{- end -}}

{{- /*
The settings of the governance role, shared by the server and its migrations. `as` is `owner` for
the migrations and `runtime` for the server: only the database role differs (D-39).
*/ -}}
{{- define "ehos.governanceEnv" -}}
{{- $as := .as -}}
{{- with .context -}}
{{- $name := include "ehos.name" (dict "context" . "component" "governance") -}}
- name: EHOS_ROLE
  value: governance
- name: PHX_HOST
  value: {{ include "ehos.host" . | quote }}
{{- /* D-30: `helm upgrade --reuse-values` from 0.1.0 leaves `url` missing; that means https:443. */}}
{{- $url := .Values.governance.url | default dict }}
- name: PHX_URL_SCHEME
  value: {{ include "ehos.urlScheme" . | quote }}
- name: PHX_URL_PORT
  value: {{ $url.port | default 443 | quote }}
- name: PORT
  value: "4000"
- name: HEALTH_PORT
  value: "4001"
{{- if include "ehos.gatewayEnabled" . }}
{{- /* D-149, D-179, D-181: the internal listener, and the two CAs a client keeps. D-214: the `mcp`
role's account beside the gateway's, its calls on a pool of their own; 3 where the values hold no
pool, as after `helm upgrade --reuse-values` from a release before it. */}}
{{- $mcpPoolSize := include "ehos.wholeNumber" (dict "value" (dig "assistants" "poolSize" 3 .Values.governance) "what" "governance.assistants.poolSize") | int }}
{{- if or (lt $mcpPoolSize 1) (gt $mcpPoolSize 20) }}
{{- fail "governance.assistants.poolSize must be from 1 to 20" }}
{{- end }}
{{- $listener := dict "port" 4444 "directory" "/etc/ehos/internal-tls" "audience" (include "ehos.internalAudience" .) "account" (printf "system:serviceaccount:%s:%s" (include "ehos.namespace" .) (include "ehos.name" (dict "context" . "component" "gateway"))) "mcpAccount" (printf "system:serviceaccount:%s:%s" (include "ehos.namespace" .) (include "ehos.name" (dict "context" . "component" "mcp"))) "mcpPoolSize" $mcpPoolSize }}
{{- /* D-EI: the role `ei`'s account, a third caller with a pool of its own, where it runs. The
listener's connections, 32 for the gateway and the MCP server as before, grow by what each pod of
the role holds, so its reads never take their share; the listener takes at most 1000. */}}
{{- if include "ehos.eiEnabled" . }}
{{- $ei := .Values.ei | default dict }}
{{- $eiPoolSize := include "ehos.wholeNumber" (dict "value" (dig "poolSize" 3 $ei) "what" "ei.poolSize") | int }}
{{- if or (lt $eiPoolSize 1) (gt $eiPoolSize 20) }}
{{- fail "ei.poolSize must be from 1 to 20" }}
{{- end }}
{{- $eiReplicas := include "ehos.wholeNumber" (dict "value" (dig "replicas" 2 $ei) "what" "ei.replicas") | int }}
{{- $connections := add 32 (mul $eiReplicas (include "ehos.eiGovernanceConnections" . | int)) }}
{{- if gt $connections 1000 }}
{{- fail (printf "ei.replicas is %d: the internal listener would need %d connections, 32 and %s for each pod of the role ei, and it takes at most 1000. Run fewer pods of the role" $eiReplicas $connections (include "ehos.eiGovernanceConnections" .)) }}
{{- end }}
{{- $_ := set $listener "eiAccount" (printf "system:serviceaccount:%s:%s" (include "ehos.namespace" .) (include "ehos.name" (dict "context" . "component" "ei"))) }}
{{- $_ := set $listener "eiPoolSize" $eiPoolSize }}
{{- $_ := set $listener "connections" $connections }}
{{- end }}
- name: EHOS_INTERNAL_LISTENER
  value: {{ $listener | toJson | quote }}
{{- if include "ehos.eiEnabled" . }}
{{- /* D-EI: the role's address, the audience of a recipient's token and the one `resource` the
token endpoint accepts. Without it the token endpoint refuses every recipient. */}}
- name: EHOS_EI_ADDRESS
  value: {{ include "ehos.eiAddress" . | quote }}
{{- end }}
- name: EHOS_DATA_CA_FILE
  value: /etc/ehos/data-ca/ca.crt
- name: EHOS_GATEWAY_CA_FILE
  value: /etc/ehos/gateway-ca/ca.crt
- name: EHOS_DATA_NAMESPACE
  value: {{ include "ehos.dataNamespace" . | quote }}
{{- end }}
- name: POOL_SIZE
  value: {{ .Values.governance.database.poolSize | quote }}
{{- /* D-249: the digest of the image the pod runs, which the report to the license server names. */}}
- name: EHOS_IMAGE_DIGEST
  value: {{ include "ehos.imageDigest" . | quote }}
{{- /* D-90: what the installation is, for its page. */}}
- name: EHOS_INSTALLATION
  value: {{ include "ehos.installationSettings" . | quote }}
{{- if include "ehos.publicCertificates" . }}
{{- /* D-162: the values of the company's DNS records, which the governance plane checks. */}}
- name: EHOS_DOMAIN_RECORDS
  value: {{ include "ehos.domainRecords" . | quote }}
{{- /* D-155 (#1371): the company's domains a person may map an application's entry to. */}}
- name: EHOS_DOMAINS_ALLOWED
  value: {{ include "ehos.allowedDomains" . | quote }}
{{- end }}
{{- /* D-237: the prefixes an environment runs images from, which the governance plane checks an
image against before it registers a build or decides a deployment. Always set. */}}
- name: EHOS_IMAGES_ALLOWED
  value: {{ include "ehos.allowedImagePrefixes" . | quote }}
{{- /* D-98: how long ephemeral environments live, and how many there may be. */}}
- name: EHOS_EPHEMERAL
  value: {{ include "ehos.ephemeralSettings" . | quote }}
{{- /* D-143: production's quota and limits, which a deployment is counted against. */}}
- name: EHOS_ENVIRONMENT_QUOTA
  value: {{ include "ehos.environmentQuota" . | quote }}
{{- /* D-54: the data resources bin/migrate registers. */}}
- name: EHOS_DATA_RESOURCES
  value: {{ include "ehos.dataResourcesSettings" . | quote }}
{{- /* D-116: the longest a person's data session lasts; D-203: how long a role binding to a
production environment's data lasts. */}}
- name: EHOS_DATA_ACCESS
  value: {{ dict "maxSessionTtl" (include "ehos.dataSessionMaxTtl" . | int64) "productionBinding" (include "ehos.productionBindingDurations" . | fromJson) | toJson | quote }}
{{ include "ehos.databaseUrlEnv" (dict "context" . "as" $as) }}
{{- if include "ehos.databaseCa" . }}
- name: DATABASE_CA_CERT_FILE
  value: /etc/ehos/database-ca/ca.crt
{{- end }}
{{- if include "ehos.databaseTlsDisabled" . }}
- name: DATABASE_TLS
  value: disable
{{- end }}
{{- /* D-240: whether the login is bound to the TLS channel; always set. */}}
- name: DATABASE_CHANNEL_BINDING
  value: {{ include "ehos.databaseChannelBinding" . | quote }}
{{- /* D-33: only the server signs credentials; the migrations never see the keys. */}}
{{- if eq $as "runtime" }}
{{- /* D-105, D-128: whether the candidate's deployer and the requester are kept from approving;
only the server decides promotions. */}}
- name: EHOS_PROMOTION_FOUR_EYES
  value: {{ include "ehos.fourEyes" (dict "context" . "name" $name) | quote }}
{{- /* D-113: how long a sign-in to an application lasts, which only the server enforces. */}}
{{- $signIn := include "ehos.signInLimits" . | fromJson }}
- name: EHOS_SIGN_IN_ABSOLUTE
  value: {{ $signIn.absolute | int64 | quote }}
- name: EHOS_SIGN_IN_IDLE
  value: {{ $signIn.idle | int64 | quote }}
{{- /* D-214: how long a sign-in to an AI assistant lasts, and whether `mcp-inspector` signs in. */}}
{{- $assistants := include "ehos.assistantSignInLimits" . | fromJson }}
- name: EHOS_ASSISTANT_SIGN_IN_ABSOLUTE
  value: {{ $assistants.absolute | int64 | quote }}
- name: EHOS_ASSISTANT_SIGN_IN_IDLE
  value: {{ $assistants.idle | int64 | quote }}
- name: EHOS_MCP_INSPECTOR
  value: {{ include "ehos.mcpInspector" . | quote }}
- name: EHOS_ASSISTANT_CLIENT_HOSTS
  value: {{ include "ehos.assistantClientHosts" . | fromJsonArray | join "," | quote }}
{{- /* D-214: whether the MCP server runs, so a person's page says whether an assistant has an address. */}}
- name: EHOS_MCP_SERVER
  value: {{ include "ehos.mcpEnabled" . | eq "true" | toString | quote }}
{{- /* D-117: the server ends the console's TLS itself, with the certificate mounted here. */}}
{{- if (.Values.governance.ingress.tls | default dict).secretName }}
- name: EHOS_TLS_DIR
  value: /etc/ehos/tls
- name: EHOS_TLS_PORT
  value: "4443"
{{- $perClient := 100 }}
{{- if hasKey .Values.governance.ingress "connectionsPerClient" }}{{ $perClient = .Values.governance.ingress.connectionsPerClient }}{{ end }}
{{- if or (not (regexMatch "^[0-9]+$" (toString $perClient))) (lt (int $perClient) 1) }}
{{- fail (printf "governance.ingress.connectionsPerClient must be a whole number of at least 1, not %v: below it, every connection to the console is refused" $perClient) }}
{{- end }}
- name: EHOS_TLS_CONNECTIONS_PER_CLIENT
  value: {{ $perClient | int | quote }}
{{- /* D-262: the addresses whose requests without a sign-in are not counted. */}}
{{- $uncounted := .Values.governance.ingress.uncountedAddresses | default list }}
{{- if not (kindIs "slice" $uncounted) }}
{{- fail "governance.ingress.uncountedAddresses must be a list of addresses or ranges" }}
{{- end }}
{{- /* An IPv6 address has eight groups, or fewer around one `::`; one that holds an IPv4
address has a prefix of at least 96. */}}
{{- range $uncounted }}
{{- $address := toString . }}
{{- $v4 := regexMatch "^(([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])[.]){3}([0-9]|[1-9][0-9]|1[0-9][0-9]|2[0-4][0-9]|25[0-5])(/([0-9]|[12][0-9]|3[0-2]))?$" $address }}
{{- $v6 := and (regexMatch "^[0-9a-fA-F:]+(/([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8]))?$" $address) (or (regexMatch "^([0-9a-fA-F]{1,4}:){7}[0-9a-fA-F]{1,4}(/.*)?$" $address) (and (regexMatch "^([0-9a-fA-F]{1,4}(:[0-9a-fA-F]{1,4})*)?::([0-9a-fA-F]{1,4}(:[0-9a-fA-F]{1,4})*)?(/.*)?$" $address) (lt (len (regexFindAll "[0-9a-fA-F]{1,4}" (regexReplaceAll "/.*$" $address "") -1)) 8))) (not (regexMatch "(?i)^((0{1,4}:){5}ffff:[^/]*|(0{1,4}(:0{1,4})*)?::(0{1,4}:)*ffff:[0-9a-f]{1,4}:[0-9a-f]{1,4})/([0-9]|[1-8][0-9]|9[0-5])$" $address)) }}
{{- if not (or $v4 $v6) }}
{{- fail (printf "governance.ingress.uncountedAddresses must list addresses or ranges, such as 203.0.113.7 or 198.51.100.0/24, not %q" (toString .)) }}
{{- end }}
{{- end }}
{{- with $uncounted }}
- name: EHOS_UNCOUNTED_ADDRESSES
  value: {{ join "," . | quote }}
{{- end }}
{{- end }}
{{- /* D-125: the proxy the server reaches the internet through; the migrations never leave. */}}
- name: EHOS_EGRESS_PROXY
  value: {{ include "ehos.egressProxyAddress" . | quote }}
{{- /* D-212: the license server the server registers with and reports to, only while its
address is set; the migrations never call it. */}}
{{- if include "ehos.licenseServerHosts" . | fromJsonArray }}
- name: EHOS_LICENSE_SERVER
  value: {{ .Values.governance.license.serverUrl | quote }}
{{- end }}
{{- /* D-222: the GitHub App a person links their GitHub account through, only when the
installation has one; the migrations never reach GitHub. */}}
{{- $githubApp := include "ehos.githubApp" . | fromJson }}
{{- if $githubApp.clientId }}
- name: GITHUB_APP_CLIENT_ID
  value: {{ $githubApp.clientId | quote }}
- name: GITHUB_APP_CLIENT_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ $githubApp.secretName | quote }}
      key: {{ $githubApp.secretKey | quote }}
{{- end }}
- name: SIGNING_KEYS_DIR
  value: {{ include "ehos.signingKeysDir" . | quote }}
{{- /* D-257: the server decrypts the secrets of second factors; the migrations never do. */}}
- name: SECOND_FACTOR_KEY
  valueFrom:
    secretKeyRef:
      name: {{ include "ehos.secondFactorKeySecret" . | quote }}
      key: second-factor-key
{{- /* #464: the server reads the logs; the migrations never talk to the store. */}}
{{- if include "ehos.telemetryReadable" . }}
- name: EHOS_TELEMETRY_STORE_URL
  value: {{ include "ehos.telemetryStoreUrl" . | quote }}
- name: EHOS_TELEMETRY_STORE_PASSWORD_FILE
  value: /etc/ehos/telemetry-store/password
{{- end }}
{{- /* D-99: the server writes secrets' values; the migrations never talk to OpenBao. */}}
{{- if include "ehos.secretsEnabled" . }}
{{ include "ehos.secretsEnv" (dict "context" . "role" "governance") }}
{{- end }}
{{- end }}
- name: SECRET_KEY_BASE
  valueFrom:
    secretKeyRef:
      name: {{ .Values.governance.secretKeyBase.existingSecret | default (printf "%s-secret-key-base" $name) }}
      key: secret-key-base
{{- /* D-36: mail only when an SMTP server is named; `mail` is missing under --reuse-values. */}}
{{- $smtp := dig "mail" "smtp" dict .Values.governance }}
{{- if $smtp.host }}
- name: SMTP_HOST
  value: {{ $smtp.host | quote }}
- name: SMTP_PORT
  value: {{ $smtp.port | default 587 | quote }}
- name: SMTP_TLS
  value: {{ include "ehos.smtpTls" . | quote }}
- name: MAIL_FROM
  value: {{ required "governance.mail.from is required when governance.mail.smtp.host is set: the address EHOS sends mail from" (dig "mail" "from" "" .Values.governance) | quote }}
{{- with $smtp.username }}
- name: SMTP_USERNAME
  value: {{ . | quote }}
{{- end }}
{{- $password := $smtp.password | default dict }}
{{- if and $password.secretName (not $smtp.username) }}
{{- fail "governance.mail.smtp.password.secretName is set without governance.mail.smtp.username: name the user it belongs to (D-36)" }}
{{- end }}
{{- with $password.secretName }}
- name: SMTP_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ . }}
      key: {{ $password.secretKey | default "password" }}
{{- end }}
{{- end }}
{{- end -}}
{{- end -}}

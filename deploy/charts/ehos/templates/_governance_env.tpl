{{- /* The settings of the governance role, shared by the server and its migrations. */ -}}
{{- define "ehos.governanceEnv" -}}
{{- $name := include "ehos.name" (dict "context" . "component" "governance") -}}
- name: EHOS_ROLE
  value: governance
- name: PHX_HOST
  value: {{ include "ehos.host" . | quote }}
- name: PORT
  value: "4000"
- name: HEALTH_PORT
  value: "4001"
- name: POOL_SIZE
  value: {{ .Values.governance.database.poolSize | quote }}
- name: DATABASE_URL
  valueFrom:
    secretKeyRef:
      {{- include "ehos.databaseUrl" . | nindent 6 }}
{{- if include "ehos.databaseCa" . }}
- name: DATABASE_CA_CERT_FILE
  value: /etc/ehos/database-ca/ca.crt
{{- end }}
{{- if include "ehos.databaseTlsDisabled" . }}
- name: DATABASE_TLS
  value: disable
{{- end }}
- name: SECRET_KEY_BASE
  valueFrom:
    secretKeyRef:
      name: {{ .Values.governance.secretKeyBase.existingSecret | default (printf "%s-secret-key-base" $name) }}
      key: secret-key-base
{{- end -}}

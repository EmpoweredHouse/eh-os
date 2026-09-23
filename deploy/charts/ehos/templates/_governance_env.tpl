{{- /* The settings of the governance role, shared by the server and its migrations. */ -}}
{{- define "ehos.governanceEnv" -}}
{{- $name := include "ehos.name" (dict "context" . "component" "governance") -}}
- name: EHOS_ROLE
  value: governance
- name: PHX_HOST
  value: {{ required "governance.host is required: the public host name of the console" .Values.governance.host | quote }}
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
- name: SECRET_KEY_BASE
  valueFrom:
    secretKeyRef:
      name: {{ .Values.governance.secretKeyBase.existingSecret | default (printf "%s-secret-key-base" $name) }}
      key: secret-key-base
{{- end -}}

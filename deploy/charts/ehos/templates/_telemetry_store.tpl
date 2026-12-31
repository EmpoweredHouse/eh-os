{{- /*
A size of a store's data, a whole number of Mi, Gi or Ti, in bytes (D-233), or a failure that names
`name`, the value it came from. Given, in a dict: `name` and `value`. At most six digits, so the
product stays well inside an int64: a size that overflowed would turn the limit off.
*/ -}}
{{- define "ehos.telemetryStoreBytes" -}}
{{- $size := toString .value -}}
{{- if not (regexMatch "^[1-9][0-9]{0,5}(Mi|Gi|Ti)$" $size) -}}
{{- fail (printf "%s must be a whole number of Mi, Gi or Ti, at most six digits, such as 4Gi, not %q" .name $size) -}}
{{- end -}}
{{- $units := dict "Mi" 1048576 "Gi" 1073741824 "Ti" 1099511627776 -}}
{{- mul (atoi (regexFind "^[0-9]+" $size)) (index $units (regexFind "[MGT]i$" $size)) -}}
{{- end -}}

{{- /*
The size of a volume in bytes, where it is a whole number of M, G, T, Mi, Gi or Ti of at most six
digits, or nothing: a size in other units is left to the person who sets it (D-233).
*/ -}}
{{- define "ehos.telemetryVolumeBytes" -}}
{{- $size := toString . -}}
{{- if regexMatch "^[1-9][0-9]{0,5}(M|G|T|Mi|Gi|Ti)$" $size -}}
{{- $units := dict "M" 1000000 "G" 1000000000 "T" 1000000000000 "Mi" 1048576 "Gi" 1073741824 "Ti" 1099511627776 -}}
{{- mul (atoi (regexFind "^[0-9]+" $size)) (index $units (regexFind "[MGT]i?$" $size)) -}}
{{- end -}}
{{- end -}}

{{- /*
A retention VictoriaLogs takes: at least a day, in whole hours, days, weeks or years. Given, in a
dict: `name` and `value`.
*/ -}}
{{- define "ehos.telemetryStoreRetention" -}}
{{- if not (regexMatch "^([1-9][0-9]*[dwy]|(2[4-9]|[3-9][0-9]|[1-9][0-9]{2,})h)$" (toString .value)) -}}
{{- fail (printf "%s must be at least a day, in whole hours, days, weeks or years, such as 7d or 48h, not %q" .name (toString .value)) -}}
{{- end -}}
{{- toString .value -}}
{{- end -}}

{{- /*
A VictoriaLogs store (D-94, D-232, D-233): its volume, its Deployment, its Service and its network
rule, the same for the applications' store and EHOS's own. Given, in a dict: `context`, the root;
`name` and `component`; `image`; `retention`; `maxBytes`, past which its oldest days are dropped,
and `maxSizeName`, the value it came from; `storageSize`, `storageSizeName`, `storageClass` and
`resources`; and `minFreeBytes`, optional, the free disk below which it takes no line. Its volume
outlives an uninstall, so a reinstall keeps the logs. A limit at or past the
volume's size is refused where the size is a whole number of M, G, T, Mi, Gi or Ti: on a storage
class that enforces the size, the volume would fill first, and the store would turn read-only.
*/ -}}
{{- define "ehos.telemetryStoreObjects" -}}
{{- $root := .context -}}
{{- $storageSize := toString .storageSize -}}
{{- $storageBytes := include "ehos.telemetryVolumeBytes" $storageSize -}}
{{- if $storageBytes -}}
{{- if ge (atoi .maxBytes) (atoi $storageBytes) -}}
{{- fail (printf "%s must be less than %s, %s: a full volume turns the store read-only before it drops a day" .maxSizeName .storageSizeName $storageSize) -}}
{{- end -}}
{{- end -}}
{{- $namespace := include "ehos.namespace" $root -}}
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: {{ .name }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
  annotations:
    helm.sh/resource-policy: keep
spec:
  accessModes: ["ReadWriteOnce"]
  {{- with .storageClass }}
  storageClassName: {{ . }}
  {{- end }}
  resources:
    requests:
      storage: {{ .storageSize }}
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ .name }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
spec:
  replicas: 1
  # One volume, one writer: the old pod stops before the new one opens the data.
  strategy:
    type: Recreate
  selector:
    matchLabels:
      {{- include "ehos.selectorLabels" (dict "context" $root "component" .component) | nindent 6 }}
  template:
    metadata:
      labels:
        {{- include "ehos.labels" $root | nindent 8 }}
        app.kubernetes.io/component: {{ .component }}
    spec:
      automountServiceAccountToken: false
      priorityClassName: {{ include "ehos.priorityClass" (dict "context" $root "for" "platform-waits") }}
      securityContext:
        {{- include "ehos.podSecurityContext" $root | nindent 8 }}
      containers:
        - name: store
          image: {{ .image }}
          imagePullPolicy: IfNotPresent
          args:
            - -storageDataPath=/data
            - -retentionPeriod={{ .retention }}
            # D-233: past this size of its own data its oldest days are dropped, whatever else the
            # disk holds; VictoriaLogs always keeps its last two.
            - -retention.maxDiskSpaceUsageBytes={{ .maxBytes }}
            - -httpListenAddr=:9428
            # D-232: the store checks no password (-httpAuth.*), so each path that detaches a day,
            # merges, flushes, logs streams or deletes takes a key that no client holds. Without
            # it, such a path would be open to whoever reaches the store.
            - -partitionManageAuthKey=file:///etc/victorialogs/admin-key
            - -forceMergeAuthKey=file:///etc/victorialogs/admin-key
            - -forceFlushAuthKey=file:///etc/victorialogs/admin-key
            - -logNewStreamsAuthKey=file:///etc/victorialogs/admin-key
            - -deleteAuthKey=file:///etc/victorialogs/admin-key
            - -pprofAuthKey=file:///etc/victorialogs/admin-key
            # The paths a cluster of VictoriaLogs uses between its nodes, which write and read
            # every tenant: a single node has no use for them.
            - -internalinsert.disable
            - -internalselect.disable
            {{- with .minFreeBytes }}
            # D-244: a store a stranger fills stops taking lines while the node's disk has less
            # free than this, before the disk that the other stores and the databases share is full.
            - -storage.minFreeDiskSpaceBytes={{ . }}
            {{- end }}
          ports:
            - name: http
              containerPort: 9428
          readinessProbe:
            httpGet:
              path: /health
              port: http
            timeoutSeconds: 5
          livenessProbe:
            httpGet:
              path: /health
              port: http
            timeoutSeconds: 5
          resources:
            {{- toYaml .resources | nindent 12 }}
          securityContext:
            {{- include "ehos.containerSecurityContext" $root | nindent 12 }}
          volumeMounts:
            - name: data
              mountPath: /data
            - name: admin-key
              mountPath: /etc/victorialogs
              readOnly: true
      volumes:
        - name: data
          persistentVolumeClaim:
            claimName: {{ .name }}
        - name: admin-key
          secret:
            secretName: {{ include "ehos.telemetryStoreSecret" $root }}
            items:
              - key: admin-key
                path: admin-key
---
apiVersion: v1
kind: Service
metadata:
  name: {{ .name }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
spec:
  selector:
    {{- include "ehos.selectorLabels" (dict "context" $root "component" .component) | nindent 4 }}
  ports:
    - name: http
      port: 9428
      targetPort: http
---
# D-232: only the proxy reaches the store, which checks no password of its own on insert and
# select; the store reaches nothing.
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ .name }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $root | nindent 4 }}
    app.kubernetes.io/component: {{ .component }}
spec:
  podSelector:
    matchLabels:
      {{- include "ehos.selectorLabels" (dict "context" $root "component" .component) | nindent 6 }}
  policyTypes: ["Ingress", "Egress"]
  ingress:
    - from:
        - podSelector:
            matchLabels:
              {{- include "ehos.selectorLabels" (dict "context" $root "component" "telemetry-store-proxy") | nindent 14 }}
      ports:
        - port: 9428
          protocol: TCP
  egress: []
{{- end -}}

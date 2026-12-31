{{- /*
D-246: the objects of one log collector, `role` "applications" or "platform", which
telemetry-collector.yaml and telemetry-platform-collector.yaml each render once: its configuration,
its DaemonSet, the applications' Service, and its network rule. The account and its role are the
applications' collector's, and both use them.
*/ -}}
{{- define "ehos.telemetryCollectorObjects" -}}
{{- $ctx := .context -}}
{{- $role := .role -}}
{{- $name := include "ehos.telemetryCollector" $ctx -}}
{{- $platformName := include "ehos.telemetryPlatformCollector" $ctx -}}
{{- $namespace := include "ehos.namespace" $ctx -}}
{{- $telemetry := $ctx.Values.telemetry -}}
{{- $image := include "ehos.pinnedImage" (dict "name" "telemetry.collector.imageName" "image" $telemetry.collector.imageName) -}}
{{- /*
D-238: the most of each node's disk the queues take together. Each queue gets an even share, halved
for the room its storage's pages take beyond the bytes it counts, with one share more for each
collector's compaction, which copies one queue while it runs (D-246): a queue for each tenant of
the store, the applications' in its collector, EHOS's and the security tenant's (D-244) in EHOS's,
and, for the destination, one for each collector's logs, one for the security tenant's (D-244),
and one for the applications' traces.
*/ -}}
{{- $diskSize := toString $telemetry.collector.queue.diskSize -}}
{{- if not (regexMatch "^[1-9][0-9]*(Mi|Gi)$" $diskSize) -}}
{{- fail (printf "telemetry.collector.queue.diskSize must be a whole number of Mi or Gi, such as 2Gi, not %q" $diskSize) -}}
{{- end -}}
{{- $diskBytes := mul (atoi (regexFind "^[0-9]+" $diskSize)) (ternary 1073741824 1048576 (hasSuffix "Gi" $diskSize)) -}}
{{- if lt $diskBytes 268435456 -}}
{{- fail (printf "telemetry.collector.queue.diskSize must be at least 256Mi, not %s: each queue would hold too little to ride out an outage" $diskSize) -}}
{{- end -}}
{{- $queues := add (ternary 3 0 $telemetry.store.enabled) (ternary 4 0 (not (empty $telemetry.destination.endpoint))) -}}
{{- $queueBytes := div $diskBytes (mul 2 (add $queues 2)) -}}
{{- $collector := ternary $platformName $name (eq $role "platform") }}
{{- $component := ternary "telemetry-platform-collector" "telemetry-collector" (eq $role "platform") }}
{{- $config := tpl ($ctx.Files.Get "files/telemetry/collector.yaml") (dict
  "Template" $ctx.Template
  "role" $role
  "namespace" $namespace
  "egressNamespace" (include "ehos.egressNamespace" $ctx)
  "applicationsCollector" $name
  "platformCollector" $platformName
  "store" $telemetry.store.enabled
  "storeUrl" (include "ehos.telemetryStoreUrl" $ctx)
  "destination" $telemetry.destination.endpoint
  "destinationSecret" $telemetry.destination.secretName
  "queueBytes" $queueBytes
  "databaseOperatorNamespace" $ctx.Values.cloudnativepgOperator.namespace
  "securityNamespaces" (include "ehos.telemetrySecurityNamespaces" $ctx | fromJsonArray)) }}
---
apiVersion: v1
kind: ConfigMap
metadata:
  name: {{ $collector }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $ctx | nindent 4 }}
    app.kubernetes.io/component: {{ $component }}
data:
  config.yaml: |
    {{- $config | nindent 4 }}
---
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: {{ $collector }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $ctx | nindent 4 }}
    app.kubernetes.io/component: {{ $component }}
spec:
  selector:
    matchLabels:
      {{- include "ehos.selectorLabels" (dict "context" $ctx "component" $component) | nindent 6 }}
  template:
    metadata:
      labels:
        {{- /* The labels the operator and the store's proxy select both collectors by (D-246). */}}
        {{- include "ehos.labels" $ctx | fromYaml | merge (include "ehos.logCollectorLabels" $ctx | fromYaml) | toYaml | nindent 8 }}
        app.kubernetes.io/component: {{ $component }}
      annotations:
        checksum/config: {{ $config | sha256sum }}
    spec:
      serviceAccountName: {{ $name }}
      priorityClassName: {{ include "ehos.priorityClass" (dict "context" $ctx "for" "platform-waits") }}
      # Every node's pods write logs, a tainted one's too.
      tolerations:
        - operator: Exists
      securityContext:
        runAsNonRoot: true
        runAsUser: 10001
        runAsGroup: 10001
        # The kubelet writes the pods' log files root:root 0640: group 0 reads them, and the
        # collector stays non-root (#425).
        supplementalGroups: [0]
        seccompProfile:
          type: RuntimeDefault
      # The kubelet makes the node's directory for the read offsets root's; this hands it to the
      # collector's user, with no capability but CHOWN and nothing else run as root (#430, D-96).
      # A small public image, so the collector neither needs EHOS's pull credential nor restarts
      # with every EHOS release.
      initContainers:
        - name: state-owner
          image: {{ include "ehos.pinnedImage" (dict "name" "telemetry.collector.stateOwnerImageName" "image" $telemetry.collector.stateOwnerImageName) }}
          imagePullPolicy: IfNotPresent
          command: ["chown", "10001:10001", "/var/lib/otelcol"]
          securityContext:
            runAsNonRoot: false
            runAsUser: 0
            runAsGroup: 0
            allowPrivilegeEscalation: false
            readOnlyRootFilesystem: true
            capabilities:
              drop: ["ALL"]
              add: ["CHOWN"]
          resources:
            requests:
              cpu: 10m
              memory: 16Mi
              ephemeral-storage: 1Mi
            limits:
              memory: 32Mi
              ephemeral-storage: 16Mi
          volumeMounts:
            - name: state
              mountPath: /var/lib/otelcol
      containers:
        - name: collector
          image: {{ $image }}
          imagePullPolicy: IfNotPresent
          args: ["--config=/etc/otelcol/config.yaml"]
          env:
            - name: POD_IP
              valueFrom:
                fieldRef:
                  fieldPath: status.podIP
            - name: K8S_NODE_NAME
              valueFrom:
                fieldRef:
                  fieldPath: spec.nodeName
            # Go's garbage collector works to stay under this, below the container's limit, beside
            # the memory limiter's own check each second.
            - name: GOMEMLIMIT
              value: {{ $telemetry.collector.goMemLimit | quote }}
          ports:
            {{- if eq $role "applications" }}
            - name: otlp-http
              containerPort: 4318
            {{- end }}
            # D-238: its own metrics, for the operator.
            - name: metrics
              containerPort: 8888
          # D-238: a queue on the node is compacted at start, before the collector answers; it has
          # up to five minutes for that before its liveness counts.
          startupProbe:
            httpGet:
              path: /
              port: 13133
            timeoutSeconds: 5
            periodSeconds: 10
            failureThreshold: 30
          readinessProbe:
            httpGet:
              path: /
              port: 13133
            timeoutSeconds: 5
          livenessProbe:
            httpGet:
              path: /
              port: 13133
            timeoutSeconds: 5
          resources:
            {{- toYaml (ternary $telemetry.collector.platformResources $telemetry.collector.resources (eq $role "platform")) | nindent 12 }}
          securityContext:
            {{- include "ehos.containerSecurityContext" $ctx | nindent 12 }}
          volumeMounts:
            - name: configuration
              mountPath: /etc/otelcol
              readOnly: true
            - name: pods
              mountPath: /var/log/pods
              readOnly: true
            {{- if eq $role "platform" }}
            - name: node-logs
              mountPath: /var/log/ehos
              readOnly: true
            - name: apiserver-logs
              mountPath: /var/log/ehos-apiserver
              readOnly: true
            {{- end }}
            - name: state
              mountPath: /var/lib/otelcol
            {{- if $telemetry.store.enabled }}
            - name: store-password
              mountPath: /etc/otelcol/store
              readOnly: true
            {{- end }}
            {{- if and $telemetry.destination.endpoint $telemetry.destination.secretName }}
            - name: destination
              mountPath: /etc/otelcol/destination
              readOnly: true
            {{- end }}
      volumes:
        - name: configuration
          configMap:
            name: {{ $collector }}
        {{- if $telemetry.store.enabled }}
        - name: store-password
          secret:
            secretName: {{ include "ehos.telemetryStoreSecret" $ctx }}
            items:
              - key: collector-password
                path: password
        {{- end }}
        {{- if and $telemetry.destination.endpoint $telemetry.destination.secretName }}
        - name: destination
          secret:
            secretName: {{ $telemetry.destination.secretName }}
            items:
              - key: authorization
                path: authorization
        {{- end }}
        - name: pods
          hostPath:
            path: /var/log/pods
            type: Directory
        {{- if eq $role "platform" }}
        # D-245: the server's own lines, in a directory its first boot makes. No type, so a node
        # without it starts the collector with an empty one.
        - name: node-logs
          hostPath:
            path: /var/log/ehos
        # D-264: the API server's audit log, which its first boot makes too. No type, for the same reason.
        - name: apiserver-logs
          hostPath:
            path: /var/log/ehos-apiserver
        {{- end }}
        - name: state
          hostPath:
            path: /var/lib/ehos/{{ $collector }}
            type: DirectoryOrCreate
{{- if eq $role "applications" }}
---
apiVersion: v1
kind: Service
metadata:
  name: {{ $collector }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $ctx | nindent 4 }}
    app.kubernetes.io/component: {{ $component }}
spec:
  selector:
    {{- include "ehos.selectorLabels" (dict "context" $ctx "component" $component) | nindent 4 }}
  # A workload's data goes to the collector on its own node, which is the one that can look it up.
  internalTrafficPolicy: Local
  ports:
    - name: otlp-http
      port: 4318
      targetPort: otlp-http
{{- end }}
---
# Only the environments' workloads reach the applications' collector, on its OTLP port: a namespace
# the operator made as an environment, whose labels only the operator sets (D-55, #454). Nothing
# reaches EHOS's (D-246). Only the operator reaches their metrics (D-238). Each collector reaches
# DNS, the Kubernetes API, the store and its destination, and nothing else (#431).
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: {{ $collector }}
  namespace: {{ $namespace }}
  labels:
    {{- include "ehos.labels" $ctx | nindent 4 }}
    app.kubernetes.io/component: {{ $component }}
spec:
  podSelector:
    matchLabels:
      {{- include "ehos.selectorLabels" (dict "context" $ctx "component" $component) | nindent 6 }}
  policyTypes: ["Ingress", "Egress"]
  ingress:
    {{- if eq $role "applications" }}
    - from:
        - namespaceSelector:
            matchLabels:
              app.kubernetes.io/managed-by: ehos-operator
            matchExpressions:
              - key: ehos.empowered.house/environment
                operator: Exists
      ports:
        - port: 4318
          protocol: TCP
    {{- end }}
    # D-238: the operator reads each collector's counts of the lines it dropped.
    - from:
        - podSelector:
            matchLabels:
              {{- include "ehos.selectorLabels" (dict "context" $ctx "component" "operator") | nindent 14 }}
      ports:
        - port: 8888
          protocol: TCP
  egress:
    {{- include "ehos.dnsEgress" $ctx | nindent 4 }}
    {{- include "ehos.apiServerEgress" $ctx | nindent 4 }}
    {{- if $telemetry.store.enabled }}
    # D-232: the store's proxy, which lets the collector's credential insert and nothing else.
    - to:
        - podSelector:
            matchLabels:
              {{- include "ehos.selectorLabels" (dict "context" $ctx "component" "telemetry-store-proxy") | nindent 14 }}
      ports:
        - port: 8427
          protocol: TCP
    {{- end }}
    {{- with $telemetry.destination.endpoint }}
    {{- $hostPort := regexReplaceAll "/.*$" (regexReplaceAll "^https?://" . "") "" }}
    {{- $host := regexReplaceAll ":[0-9]+$" $hostPort "" }}
    {{- if regexMatch `^https?://[a-z0-9]([-a-z0-9]*[a-z0-9])?\.[a-z0-9]([-a-z0-9]*[a-z0-9])?\.svc(\.cluster\.local)?(:[1-9][0-9]{0,4})?(/[^\s"'$@?#]*)?$` . }}
    # A Service in the cluster: kube-router sees its pods' own port, which the URL does not name, so
    # any pod in the namespace the URL names, and no other.
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: {{ index (splitList "." $host) 1 }}
    {{- else }}
    {{- $port := regexFind ":[0-9]+$" $hostPort | trimPrefix ":" | default "443" }}
    # An external destination: any address, on its port only.
    - to:
        - ipBlock:
            cidr: 0.0.0.0/0
      ports:
        - port: {{ atoi $port }}
          protocol: TCP
    {{- end }}
    {{- end }}
{{- end -}}

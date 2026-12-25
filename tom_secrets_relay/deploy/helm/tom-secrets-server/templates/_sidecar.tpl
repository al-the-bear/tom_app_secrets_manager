{{/*
K-C, the sidecar per pod (protocol.md 6.29). Each template takes the
sidecar values (`.Values.sidecar`, or a parent chart's copy of them).
The sidecar runs as root with every capability dropped; the application
runs as another user and checks the socket with TSM_NODE_SERVICE=1 (a
folder and socket of root's, root answering).
*/}}

{{- define "tsm.sidecar.image" -}}
{{- if .image.digest -}}
{{ .image.repository }}@{{ .image.digest }}
{{- else -}}
{{ .image.repository }}:{{ required "sidecar.image.tag (the node image's version) or .digest" .image.tag }}
{{- end -}}
{{- end -}}

{{/* The native sidecar: an init container that keeps running. */}}
{{- define "tsm.sidecar.initContainer" -}}
{{- if not .cluster -}}
{{- fail "sidecar.cluster names the cluster in its grants (k8s <cluster>/<namespace>/<serviceAccount>)" -}}
{{- end -}}
- name: tsm
  image: {{ include "tsm.sidecar.image" . }}
  imagePullPolicy: {{ .image.pullPolicy }}
  # Started before the application and kept running beside it.
  restartPolicy: Always
  env:
    - {name: TSM_KUBERNETES_CLUSTER, value: {{ .cluster | quote }}}
    - {name: TSM_KUBERNETES_SIDECAR, value: "1"}
    - name: TSM_POD_NAME
      valueFrom: {fieldRef: {fieldPath: metadata.name}}
    - name: TSM_POD_NAMESPACE
      valueFrom: {fieldRef: {fieldPath: metadata.namespace}}
    - name: TSM_POD_UID
      valueFrom: {fieldRef: {fieldPath: metadata.uid}}
    - name: TSM_POD_SERVICE_ACCOUNT
      valueFrom: {fieldRef: {fieldPath: spec.serviceAccountName}}
    - {name: TSM_NODE_SOCKET, value: {{ printf "%s/client.sock" .socketDir | quote }}}
    - {name: TSM_STATE_DIR, value: /var/lib/tsm}
    # Images before 0.96.0 read TSM_DATA_DIR alone.
    - {name: TSM_DATA_DIR, value: /var/lib/tsm}
    # Its state lives as long as the pod: a member as cattle, enrolled
    # again by the group's policy (protocol.md 6.31).
    - {name: TSM_STATE_EPHEMERAL, value: "1"}
    - {name: TSM_RUNTIME_DIR, value: /run/tsm-service}
    - {name: TSM_ENROLL_PROOF, value: kubernetes}
    - {name: TSM_ENROLL_TOKEN_PATH, value: /var/run/secrets/tokens/tsm}
    - {name: TSM_ENROLL_BUNDLE_FILE, value: /bundle/bundle.json}
  securityContext:
    # Root, so the application (another user) cannot reach its key,
    # state or admin endpoint; no capability at all.
    runAsUser: 0
    runAsNonRoot: false
    readOnlyRootFilesystem: true
    allowPrivilegeEscalation: false
    capabilities:
      drop: [ALL]
  startupProbe:
    # The application starts once the service serves: enrolled, unlocked,
    # its key file current.
    exec:
      command: [tsm, status, --ready]
    periodSeconds: 1
    failureThreshold: 600
  readinessProbe:
    exec:
      command: [tsm, status, --ready]
    periodSeconds: 10
  resources:
    {{- toYaml .resources | nindent 4 }}
  volumeMounts:
    - {name: tsm-socket, mountPath: {{ .socketDir | quote }}}
    - {name: tsm-state, mountPath: /var/lib/tsm}
    - {name: tsm-run, mountPath: /run/tsm-service}
    - {name: tsm-tmp, mountPath: /tmp}
    - {name: tsm-bundle, mountPath: /bundle, readOnly: true}
    - {name: tsm-token, mountPath: /var/run/secrets/tokens, readOnly: true}
    {{- with .extraVolumeMounts }}
    {{- toYaml . | nindent 4 }}
    {{- end }}
{{- end -}}

{{/* The pod's volumes the sidecar needs; its state lives as long as the pod. */}}
{{- define "tsm.sidecar.volumes" -}}
{{- if not .bundle.existingSecret -}}
{{- fail "sidecar.bundle.existingSecret: the server group's enrollment bundle (tsm groups bundle), key bundle.json" -}}
{{- end -}}
- name: tsm-socket
  emptyDir: {medium: Memory}
- name: tsm-state
  emptyDir: {medium: Memory}
- name: tsm-run
  emptyDir: {medium: Memory}
- name: tsm-tmp
  emptyDir: {medium: Memory}
- name: tsm-bundle
  secret: {secretName: {{ .bundle.existingSecret | quote }}}
- name: tsm-token
  projected:
    sources:
      - serviceAccountToken:
          path: tsm
          audience: {{ .enrollAudience | quote }}
          expirationSeconds: 600
{{- end -}}

{{/* The application container's environment for its client library or tsm. */}}
{{- define "tsm.sidecar.clientEnv" -}}
- {name: TSM_RUNTIME_DIR, value: {{ .socketDir | quote }}}
- {name: TSM_NODE_SERVICE, value: "1"}
{{- end -}}

{{/* The application container's mount of the socket. */}}
{{- define "tsm.sidecar.clientMount" -}}
- {name: tsm-socket, mountPath: {{ .socketDir | quote }}, readOnly: true}
{{- end -}}

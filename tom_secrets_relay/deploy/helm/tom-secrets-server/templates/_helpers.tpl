{{- define "tsm.name" -}}
{{- .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "tsm.fullname" -}}
{{- if contains .Chart.Name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{- define "tsm.selectorLabels" -}}
app.kubernetes.io/name: {{ include "tsm.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{- define "tsm.labels" -}}
{{ include "tsm.selectorLabels" . }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{- define "tsm.serviceAccountName" -}}
{{- if .Values.serviceAccount.create -}}
{{- default (include "tsm.fullname" .) .Values.serviceAccount.name -}}
{{- else -}}
{{- default "default" .Values.serviceAccount.name -}}
{{- end -}}
{{- end -}}

{{- define "tsm.image" -}}
{{- if .Values.image.digest -}}
{{ .Values.image.repository }}@{{ .Values.image.digest }}
{{- else -}}
{{ .Values.image.repository }}:{{ default .Chart.AppVersion .Values.image.tag }}
{{- end -}}
{{- end -}}

{{- define "tsm.configSecret" -}}
{{- default (printf "%s-config" (include "tsm.fullname" .)) .Values.existingConfigSecret -}}
{{- end -}}

{{/* The configuration file: the values' config with what the chart sets. */}}
{{- define "tsm.config" -}}
{{- $fixed := dict "port" 47910 "relay" (dict "storage" "/data") "store" (dict "enabled" true "backupDirectory" "/backups/exports") -}}
{{- if .Values.keys.existingSecret -}}
{{- $_ := set $fixed "storage" (dict "keysDirectory" "/keys") -}}
{{- end -}}
{{- toYaml (mustMergeOverwrite (deepCopy .Values.config) $fixed) -}}
{{- end -}}

{{- define "tsm.mounts" -}}
- {name: config, mountPath: /config, readOnly: true}
- {name: data, mountPath: /data}
- {name: backups, mountPath: /backups}
- {name: tmp, mountPath: /tmp}
{{- if .Values.keys.existingSecret }}
- {name: keys, mountPath: /keys, readOnly: true}
{{- end }}
{{- end -}}

{{/* tsm sync's --namespace arguments (K-D). */}}
{{- define "tsm.sync.namespaceArgs" -}}
{{- range .namespaces }} --namespace {{ . }}{{ end -}}
{{- end -}}

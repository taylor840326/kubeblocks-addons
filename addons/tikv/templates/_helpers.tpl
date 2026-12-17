{{- define "tikv.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "tikv.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{- define "tikv.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "tikv.labels" -}}
helm.sh/chart: {{ include "tikv.chart" . }}
{{ include "tikv.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "tikv.selectorLabels" -}}
app.kubernetes.io/name: {{ include "tikv.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "tikv.annotations" -}}
helm.sh/resource-policy: keep
{{- end }}

{{- define "tikv.scriptsConfigMapName" -}}
tikv-scripts
{{- end }}

{{- define "tikv.pdConfigTplName" -}}
tikv-pd-config-template
{{- end }}

{{- define "tikv.tikvConfigTplName" -}}
tikv-server-config-template
{{- end }}

{{- define "tikv.pdConfigConstraintName" -}}
tikv-pd-config-constraint
{{- end }}

{{- define "tikv.tikvConfigConstraintName" -}}
tikv-server-config-constraint
{{- end }}

{{- define "tikv.pdCompDefName" -}}
tikv-pd
{{- end }}

{{- define "tikv.tikvCompDefName" -}}
tikv-store
{{- end }}

{{- define "tikv.pdCompDefRegexp" -}}
^tikv-pd$
{{- end }}

{{- define "tikv.tikvCompDefRegexp" -}}
^tikv-store$
{{- end }}

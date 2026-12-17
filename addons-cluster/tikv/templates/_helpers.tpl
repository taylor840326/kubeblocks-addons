{{- define "tikv-cluster.fullname" -}}
{{- default .Release.Name .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{- define "tikv-cluster.componentResources" -}}
resources:
  limits:
    cpu: {{ .cpu | quote }}
    memory: {{ printf "%vGi" .memory | quote }}
  requests:
    cpu: {{ .cpu | quote }}
    memory: {{ printf "%vGi" .memory | quote }}
{{- end -}}

{{- define "tikv-cluster.volumeClaimTemplates" -}}
volumeClaimTemplates:
  - name: data
    spec:
      accessModes:
        - ReadWriteOnce
      {{- if .storageClassName }}
      storageClassName: {{ .storageClassName | quote }}
      {{- end }}
      resources:
        requests:
          storage: {{ printf "%vGi" .storage | quote }}
{{- end -}}

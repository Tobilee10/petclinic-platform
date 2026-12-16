{{/* Shared helpers for the petclinic-service chart (PETPLAT-107). */}}

{{- define "petclinic.labels" -}}
app.kubernetes.io/name: {{ .Values.name }}
app.kubernetes.io/part-of: petclinic
app.kubernetes.io/managed-by: Helm
app.kubernetes.io/component: {{ .Values.component }}
{{- end -}}

{{- define "petclinic.selectorLabels" -}}
app.kubernetes.io/name: {{ .Values.name }}
app.kubernetes.io/part-of: petclinic
{{- end -}}

{{- define "petclinic.namespace" -}}
petclinic-{{ required "environment is required (dev or prod)" .Values.environment }}
{{- end -}}

{{- define "petclinic.image" -}}
{{ required "image.registry is required" .Values.image.registry }}/{{ required "image.repositoryPrefix is required" .Values.image.repositoryPrefix }}/{{ .Values.name }}:{{ required "image.tag is required" .Values.image.tag }}
{{- end -}}

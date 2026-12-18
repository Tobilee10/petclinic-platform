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
{{- $registry := required "image.registry is required (set by CI from the ECR_REGISTRY variable)" .Values.image.registry -}}
{{- $tag := required "image.tag is required (set by CI)" .Values.image.tag -}}
{{- if hasPrefix "REPLACE_ME" $registry -}}
{{- fail (printf "image.registry for %s is still a placeholder (%s); CI must set it" .Values.name $registry) -}}
{{- end -}}
{{- if hasPrefix "REPLACE_ME" $tag -}}
{{- fail (printf "image.tag for %s is still a placeholder (%s); CI must set it" .Values.name $tag) -}}
{{- end -}}
{{ $registry }}/{{ required "image.repositoryPrefix is required" .Values.image.repositoryPrefix }}/{{ .Values.name }}:{{ $tag }}
{{- end -}}

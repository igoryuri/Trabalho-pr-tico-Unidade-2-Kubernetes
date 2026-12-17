{{/* Nome base dos recursos: o nome do release (ex.: guess-game). */}}
{{- define "guess-game.fullname" -}}
{{- .Release.Name | trunc 50 | trimSuffix "-" -}}
{{- end -}}

{{/* Labels comuns a todos os objetos. */}}
{{- define "guess-game.labels" -}}
app.kubernetes.io/name: {{ .Chart.Name }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end -}}

{{/* Seletor de um componente. Uso: include "guess-game.selector" (dict "ctx" . "component" "backend") */}}
{{- define "guess-game.selector" -}}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
app.kubernetes.io/component: {{ .component }}
{{- end -}}

{{- define "guess-game.postgres.name" -}}{{ include "guess-game.fullname" . }}-postgres{{- end -}}
{{- define "guess-game.backend.name" -}}{{ include "guess-game.fullname" . }}-backend{{- end -}}
{{- define "guess-game.frontend.name" -}}{{ include "guess-game.fullname" . }}-frontend{{- end -}}

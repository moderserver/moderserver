{{/*
Name of the component: the name of its chart
*/}}
{{- define "common.names.name" -}}
{{- .Chart.Name -}}
{{- end -}}

{{/*
Domain of the server; every address is <name>.<domain>
*/}}
{{- define "common.names.domain" -}}
{{- $global := default dict .Values.global -}}
{{- default "moderserver.home.arpa" $global.domain -}}
{{- end -}}

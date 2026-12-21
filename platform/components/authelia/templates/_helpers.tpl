{{/*
Domain of the server
*/}}
{{- define "authelia.domain" -}}
{{- $global := default dict .Values.global -}}
{{- default "moderserver.home.arpa" $global.domain -}}
{{- end -}}

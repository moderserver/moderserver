{{/*
Platform domain served by the gateway
*/}}
{{- define "traefik.domain" -}}
{{- $global := default dict .Values.global -}}
{{- default "moderserver.home.arpa" $global.domain -}}
{{- end -}}

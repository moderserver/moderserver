{{/*
Platform domain served by the gateway
*/}}
{{- define "nginx-gateway-fabric.domain" -}}
{{- $global := default dict .Values.global -}}
{{- default "moderserver.home.arpa" $global.domain -}}
{{- end -}}

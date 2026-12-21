{{/*
Domain of the server, which this DNS server answers for
*/}}
{{- define "dns.domain" -}}
{{- $global := default dict .Values.global -}}
{{- default "moderserver.home.arpa" $global.domain -}}
{{- end -}}

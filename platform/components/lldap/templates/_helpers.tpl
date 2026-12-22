{{/*
Domain of the server
*/}}
{{- define "lldap.domain" -}}
{{- $global := default dict .Values.global -}}
{{- default "moderserver.home.arpa" $global.domain -}}
{{- end -}}

{{/*
A generated secret value, kept across upgrades: the one already in the cluster,
or a new random one at the first installation.
Usage: {{ include "lldap.generated" (dict "existing" $existing "key" "jwt-secret") }}
*/}}
{{- define "lldap.generated" -}}
{{- if and .existing (hasKey .existing.data .key) -}}
{{- index .existing.data .key -}}
{{- else -}}
{{- randAlphaNum 48 | b64enc -}}
{{- end -}}
{{- end -}}

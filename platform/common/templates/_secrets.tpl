{{/*
A generated secret value, kept across upgrades: the one already in the cluster,
or a new random one at the first installation.
Usage: {{ include "common.secrets.generated" (dict "existing" $existing "key" "jwt-secret") }}
*/}}
{{- define "common.secrets.generated" -}}
{{- if and .existing (hasKey .existing.data .key) -}}
{{- index .existing.data .key -}}
{{- else -}}
{{- randAlphaNum 48 | b64enc -}}
{{- end -}}
{{- end -}}

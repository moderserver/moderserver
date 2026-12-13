{{/*
Default-deny policy for a namespace, in both directions, with DNS as the only
flow allowed to every pod. Every other flow must then be granted by an explicit
NetworkPolicy: on the receiving side for ingress, on the sending side for egress.
Usage: {{ include "common.networkpolicy.defaultDeny" (dict "ctx" . "namespace" "cert-manager") }}
*/}}
{{- define "common.networkpolicy.defaultDeny" -}}
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: default-deny
  namespace: {{ .namespace }}
  labels:
    {{- include "common.labels.standard" .ctx | nindent 4 }}
spec:
  podSelector: {}
  policyTypes:
    - Ingress
    - Egress
---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-dns
  namespace: {{ .namespace }}
  labels:
    {{- include "common.labels.standard" .ctx | nindent 4 }}
spec:
  podSelector: {}
  policyTypes:
    - Egress
  egress:
    - to:
        - namespaceSelector:
            matchLabels:
              kubernetes.io/metadata.name: kube-system
          podSelector:
            matchLabels:
              k8s-app: kube-dns
      ports:
        - protocol: UDP
          port: 53
        - protocol: TCP
          port: 53
{{- end -}}

{{/*
Allow the selected pods of a namespace to call the Kubernetes API server.
The service address is translated to the node before policies apply, and the
node address is not known to a chart: the API server port is allowed on any
address.
Usage: {{ include "common.networkpolicy.allowAPIServer" (dict "ctx" . "namespace" "cert-manager" "podSelector" (dict "matchLabels" (dict "app.kubernetes.io/component" "server"))) }}
An empty podSelector (dict) selects every pod of the namespace.
*/}}
{{- define "common.networkpolicy.allowAPIServer" -}}
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-api-server
  namespace: {{ .namespace }}
  labels:
    {{- include "common.labels.standard" .ctx | nindent 4 }}
spec:
  podSelector:
    {{- toYaml .podSelector | nindent 4 }}
  policyTypes:
    - Egress
  egress:
    - ports:
        - protocol: TCP
          port: 6443
{{- end -}}

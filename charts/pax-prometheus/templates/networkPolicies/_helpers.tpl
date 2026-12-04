{{/*
Network policies of pax-prometheus (Calico projectcalico.org/v3 NetworkPolicy).
The rules are fixed: they select only the pods of this chart, always in the release namespace, with fixed ports.
The values only carry what differs between EKS installations (CIDRs, namespace names, egress destinations of
Alertmanager and Grafana), and they are validated here: the chart cannot be used to open traffic for other
applications or namespaces.
*/}}

{{/* Validated list of CIDRs, as YAML list items. */}}
{{- define "pax-prometheus.networkPolicy.nets" -}}
{{- $field := index . 0 }}
{{- range $net := index . 1 }}
{{- if not (regexMatch "^([0-9]{1,3}\\.){3}[0-9]{1,3}/([0-9]|[12][0-9]|3[0-2])$" (toString $net)) }}
{{- fail (printf "networkPolicy.%s: %q is not an IPv4 CIDR" $field $net) }}
{{- end }}
- {{ $net | quote }}
{{- end }}
{{- end }}

{{/* Validated list of TCP ports, as YAML list items. */}}
{{- define "pax-prometheus.networkPolicy.ports" -}}
{{- $field := index . 0 }}
{{- range $port := index . 1 }}
{{- if not (regexMatch "^[0-9]{1,5}$" (toString $port)) }}
{{- fail (printf "networkPolicy.%s: %v is not a port number" $field $port) }}
{{- end }}
{{- if or (lt (int $port) 1) (gt (int $port) 65535) }}
{{- fail (printf "networkPolicy.%s: %v is out of 1-65535" $field $port) }}
{{- end }}
- {{ int $port }}
{{- end }}
{{- end }}

{{/* Validated Calico namespace selector from a list of namespace names. */}}
{{- define "pax-prometheus.networkPolicy.namespaces" -}}
{{- $names := list }}
{{- range $ns := . }}
{{- if not (regexMatch "^[a-z0-9]([-a-z0-9]{0,61}[a-z0-9])?$" (toString $ns)) }}
{{- fail (printf "networkPolicy.grafanaIngressFrom: %q is not a namespace name" $ns) }}
{{- end }}
{{- $names = append $names (printf "%q" $ns) }}
{{- end }}
{{- printf "kubernetes.io/metadata.name in {%s}" (join ", " $names) }}
{{- end }}

{{/*
Namespace label that opens the Prometheus (9090) to a namespace: calico.policy/<service>.<namespace>: allow-ingress.
<service> is the Service of the Prometheus (same helper as kube-prometheus-stack: <fullname truncated to 26>-prometheus),
<namespace> is the release namespace. The part after "/" is limited to 63 characters by Kubernetes.
*/}}
{{- define "pax-prometheus.networkPolicy.prometheusAccessLabel" -}}
{{- $ctx := dict "Values" .Values.kubePrometheusStack "Chart" (dict "Name" "kube-prometheus-stack") "Release" .Release }}
{{- $name := printf "%s-prometheus.%s" (include "kube-prometheus-stack.fullname" $ctx) .Release.Namespace }}
{{- if gt (len $name) 63 }}
{{- fail (printf "networkPolicy: namespace label calico.policy/%s is longer than 63 characters after the \"/\"; use a shorter release or namespace name" $name) }}
{{- end }}
{{- printf "calico.policy/%s" $name }}
{{- end }}

{{/* Common metadata of every policy. */}}
{{- define "pax-prometheus.networkPolicy.metadata" -}}
{{- $root := index . 0 }}
name: {{ include "pax-prometheus.fullname" $root }}-{{ index . 1 }}
namespace: {{ $root.Release.Namespace }}
labels:
  {{- include "pax-prometheus.labels" $root | nindent 2 }}
{{- end }}

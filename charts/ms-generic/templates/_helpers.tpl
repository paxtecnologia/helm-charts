{{/*
Expand the name of the chart.
*/}}
{{- define "ms-generic.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "ms-generic.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "ms-generic.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
labels AppVersion
*/}}
{{- define "ms-generic.labels.AppVersion" -}}
{{- if .Values.app.version -}}
app.kubernetes.io/version: {{ .Values.app.version | quote }}
{{- end -}}
{{- end -}}

{{/*
labels kiali
*/}}
{{- define "ms-generic.labels.kiali" -}}
app: {{ include "common.names.name" . }}
{{- if .Values.app.version }}
version: {{ .Values.app.version | quote }} 
{{- end -}}
{{- end -}}

{{/*
labels opentelemetry
*/}}
{{- define "ms-generic.labels.opentelemetry" -}}
app.opentelemetry.io/service-name: {{ include "common.names.fullname" . }}.{{ .Release.Namespace }}
{{- end -}}


{{/*
Selector labels
*/}}
{{- define "ms-generic.selectorLabels" -}}
app.kubernetes.io/name: {{ include "ms-generic.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "ms-generic.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "ms-generic.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}



{{/*
Create ConfigMap injectFile name
*/}}
{{- define "ms-generic.names.injectFile.name" -}}
{{- $configMapName :=  regexReplaceAll "\\W+" .name "-" }}
{{- printf "%s-%s" (include "common.names.fullname" .context) $configMapName -}}
{{- end }}


{{/*
Create secretProviderClass name
*/}}
{{- define "ms-generic.names.secretProviderClass.name" -}}
{{- printf "%s-%s" (include "common.names.fullname" .context) .provider -}}
{{- end }}


{{/*
Create secretProviderClass secretName name
*/}}
{{- define "ms-generic.names.secretProviderClass.secretName.name" -}}
{{- printf "%s-secpro-%s" (include "common.names.fullname" .context) .provider -}}
{{- end }}


{{/*
Create Service name
*/}}
{{- define "ms-generic.names.service.name" -}}
{{- if .Values.serviceFullnameOverride }}
{{- .Values.serviceFullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- template "common.names.fullname" $ -}}
{{- end }}
{{- end }}

{{/*
Create Service port
*/}}
{{- define "ms-generic.names.service.port" -}}
{{- .Values.service.port }}
{{- end }}




{{- define "ms-generic.common.fullname" -}}
{{- template "common.names.fullname" $ -}}
{{- end }}

{{- define "ms-generic.common.namespace" -}}
{{- template "common.names.namespace" $ -}}
{{- end }}
{{/*
API of the Calico NetworkPolicy (calicoPolicy.*).
- calicoPolicy.apiVersion set: that one.
- crd.projectcalico.org/v1 served by the cluster (older Calico, the existing EKS clusters): crd.projectcalico.org/v1,
  exactly as before, so an upgrade never changes the group of a policy that already exists.
- otherwise projectcalico.org/v3 (Calico with native v3 CRDs, e.g. 3.33 on fiorde-general).
Without a cluster (helm template without --kube-context/--api-versions) it falls back to crd.projectcalico.org/v1.
*/}}
{{- define "ms-generic.calico.apiVersion" -}}
{{- if .Values.calicoPolicy.apiVersion -}}
{{- .Values.calicoPolicy.apiVersion -}}
{{- else if .Capabilities.APIVersions.Has "crd.projectcalico.org/v1/NetworkPolicy" -}}
crd.projectcalico.org/v1
{{- else if .Capabilities.APIVersions.Has "projectcalico.org/v3/NetworkPolicy" -}}
projectcalico.org/v3
{{- else -}}
crd.projectcalico.org/v1
{{- end -}}
{{- end -}}

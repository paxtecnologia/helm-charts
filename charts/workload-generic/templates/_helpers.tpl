{{/*
Expand the name of the chart.
*/}}
{{- define "workload-generic.name" -}}
{{- default .Release.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Names come from the release, not from the chart: nameOverride defaults to the release name, so every helper of
the common chart (common.names.name, common.names.fullname, common.labels.*) gives <release> instead of
<release>-workload-generic, and app.kubernetes.io/name / app (Kiali) are the release. Included at the top of every
template (the order the templates are rendered in is not guaranteed); it only fills nameOverride when empty.
*/}}
{{- define "workload-generic.useReleaseName" -}}
{{- $_ := set .Values "nameOverride" (include "workload-generic.name" .) -}}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "workload-generic.fullname" -}}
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
{{- define "workload-generic.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
labels AppVersion
*/}}
{{- define "workload-generic.labels.AppVersion" -}}
{{- if .Values.app.version -}}
app.kubernetes.io/version: {{ .Values.app.version | quote }}
{{- end -}}
{{- end -}}

{{/*
labels kiali
*/}}
{{- define "workload-generic.labels.kiali" -}}
app: {{ include "common.names.name" . }}
{{- if .Values.app.version }}
version: {{ .Values.app.version | quote }} 
{{- end -}}
{{- end -}}

{{/*
labels opentelemetry
*/}}
{{- define "workload-generic.labels.opentelemetry" -}}
app.opentelemetry.io/service-name: {{ include "common.names.fullname" . }}.{{ .Release.Namespace }}
{{- end -}}


{{/*
Selector labels
*/}}
{{- define "workload-generic.selectorLabels" -}}
app.kubernetes.io/name: {{ include "workload-generic.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Create the name of the service account to use
*/}}
{{- define "workload-generic.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "workload-generic.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}



{{/*
Create ConfigMap injectFile name
*/}}
{{- define "workload-generic.names.injectFile.name" -}}
{{- $configMapName :=  regexReplaceAll "\\W+" .name "-" }}
{{- printf "%s-%s" (include "common.names.fullname" .context) $configMapName -}}
{{- end }}


{{/*
Create secretProviderClass name
*/}}
{{- define "workload-generic.names.secretProviderClass.name" -}}
{{- include "common.names.fullname" . -}}
{{- end }}


{{/*
File name of a secretProviderClass object in the CSI volume: objectAlias, otherwise objectName
(the provider replaces "/" with "_" in the file name; set objectAlias when objectName has "/" or is an ARN)
*/}}
{{- define "workload-generic.secretProviderClass.fileName" -}}
{{- default (.objectName | replace "/" "_") .objectAlias -}}
{{- end }}


{{/*
Kubernetes Secret synced by the CSI driver from the secretProviderClass (only for the env entries)
*/}}
{{- define "workload-generic.names.secretProviderClass.secretName" -}}
{{- printf "%s-spc" (include "common.names.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end }}


{{/*
secretProviderClass entries with "env" (objects and their jmesPath entries), as a YAML list of
{env: <variable name>, file: <file name in the CSI volume>}
*/}}
{{- define "workload-generic.secretProviderClass.envList" -}}
{{- $list := list }}
{{- range .Values.secretProviderClass.objects }}
{{- if .env }}
{{- $list = append $list (dict "env" .env "file" (include "workload-generic.secretProviderClass.fileName" .)) }}
{{- end }}
{{- range .jmesPath }}
{{- if .env }}
{{- $list = append $list (dict "env" .env "file" .objectAlias) }}
{{- end }}
{{- end }}
{{- end }}
{{- toYaml $list }}
{{- end }}


{{/*
Create Service name
*/}}
{{- define "workload-generic.names.service.name" -}}
{{- if .Values.serviceFullnameOverride }}
{{- .Values.serviceFullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- template "common.names.fullname" $ -}}
{{- end }}
{{- end }}

{{/*
Create Service port
*/}}
{{- define "workload-generic.names.service.port" -}}
{{- .Values.service.port }}
{{- end }}




{{- define "workload-generic.common.fullname" -}}
{{- template "common.names.fullname" $ -}}
{{- end }}

{{- define "workload-generic.common.namespace" -}}
{{- template "common.names.namespace" $ -}}
{{- end }}
{{/*
API of the Calico NetworkPolicy (calicoPolicy.*).
- calicoPolicy.apiVersion set: that one.
- crd.projectcalico.org/v1 served by the cluster (older Calico, the existing EKS clusters): crd.projectcalico.org/v1,
  exactly as before, so an upgrade never changes the group of a policy that already exists.
- otherwise projectcalico.org/v3 (Calico with native v3 CRDs, e.g. Calico 3.33).
Without a cluster (helm template without --kube-context/--api-versions) it falls back to crd.projectcalico.org/v1.
*/}}
{{- define "workload-generic.calico.apiVersion" -}}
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

{{/*
Name of the headless Service of kind StatefulSet (serviceName): <fullname>-headless.
Pod DNS: <fullname>-<ordinal>.<fullname>-headless.<namespace>.svc.<cluster domain>
*/}}
{{- define "workload-generic.names.headless" -}}
{{- printf "%s-headless" (include "common.names.fullname" .) | trunc 63 | trimSuffix "-" }}
{{- end }}

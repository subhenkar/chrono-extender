{{/*
Expand the name of the chart.
*/}}
{{- define "placement-webhook.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
*/}}
{{- define "placement-webhook.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "placement-webhook.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Common labels
*/}}
{{- define "placement-webhook.labels" -}}
helm.sh/chart: {{ include "placement-webhook.chart" . }}
{{ include "placement-webhook.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
Selector labels
*/}}
{{- define "placement-webhook.selectorLabels" -}}
app.kubernetes.io/name: {{ include "placement-webhook.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/*
Resolve and validate container image reference.
Rejects mutable 'latest', 'dev', or empty tags unless an explicit digest is supplied.
*/}}
{{- define "placement-webhook.image" -}}
{{- $repo := required "image.repository is required" .Values.image.repository -}}
{{- $tag := .Values.image.tag | default "" -}}
{{- $digest := .Values.image.digest | default "" -}}
{{- if or (eq $tag "latest") (eq $tag "dev") -}}
{{- fail (printf "Mutable image.tag %q is not allowed; specify an explicit release version or digest." $tag) -}}
{{- end -}}
{{- if $digest -}}
{{- if not (regexMatch "^sha256:[a-f0-9]{64}$" $digest) -}}
{{- fail (printf "Invalid image.digest %q; expected format sha256:<64-hex-chars>." $digest) -}}
{{- end -}}
{{- if $tag -}}
{{- printf "%s:%s@%s" $repo $tag $digest -}}
{{- else -}}
{{- printf "%s@%s" $repo $digest -}}
{{- end -}}
{{- else -}}
{{- if not $tag -}}
{{- fail "Either image.tag or image.digest must be specified." -}}
{{- end -}}
{{- printf "%s:%s" $repo $tag -}}
{{- end -}}
{{- end -}}

{{/*
Scheduler configuration ConfigMap name
*/}}
{{- define "placement-webhook.schedulerConfigMapName" -}}
{{- if .Values.scheduler.configMap.name -}}
{{- .Values.scheduler.configMap.name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-scheduler-config" (include "placement-webhook.fullname" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/*
In-cluster service URL for kube-scheduler extender
*/}}
{{- define "placement-webhook.serviceUrl" -}}
{{- printf "http://%s.%s.svc:%d" (include "placement-webhook.fullname" .) .Release.Namespace (int .Values.service.port) -}}
{{- end -}}

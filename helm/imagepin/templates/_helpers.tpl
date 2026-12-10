{{- define "imagepin.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "imagepin.fullname" -}}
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

{{- define "imagepin.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{- define "imagepin.labels" -}}
helm.sh/chart: {{ include "imagepin.chart" . }}
{{ include "imagepin.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{- define "imagepin.selectorLabels" -}}
app.kubernetes.io/name: {{ include "imagepin.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{- define "imagepin.serviceAccountName" -}}
{{- if .Values.serviceAccount.create }}
{{- default (include "imagepin.fullname" .) .Values.serviceAccount.name }}
{{- else }}
{{- default "default" .Values.serviceAccount.name }}
{{- end }}
{{- end }}

{{/* The pull secret that is mounted for the login of Harbor: harbor.pullSecret, else the first of imagePullSecrets. "" when a login is given or there is no name. */}}
{{- define "imagepin.pullSecretName" -}}
{{- if not (or .Values.harbor.existingSecret .Values.harbor.username) }}
{{- $first := "" }}
{{- with .Values.imagePullSecrets }}{{ $first = (first .).name }}{{- end }}
{{- default $first .Values.harbor.pullSecret }}
{{- end }}
{{- end }}

{{/* "true" when the chart makes the Secret with the login (harbor.username given) or points to one (existingSecret). */}}
{{- define "imagepin.loginInSecret" -}}
{{- if or .Values.harbor.existingSecret .Values.harbor.username }}true{{- end }}
{{- end }}

{{- define "imagepin.secretName" -}}
{{- default (include "imagepin.fullname" .) .Values.harbor.existingSecret }}
{{- end }}

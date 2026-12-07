{{/*
Pod template (metadata + spec) shared by the Deployment and the CronJob, rendered at the indentation of
Deployment.spec.template (4 spaces); the CronJob adds 4 more with indent.
Ports, probes and the secretProviderClass checksum only for kind Deployment; restartPolicy only for kind CronJob.
*/}}
{{- define "workload-generic.podTemplate" }}
    metadata:
      {{- $checksum := and .Values.secretProviderClass.enabled (eq .Values.kind "Deployment") }}
      {{- if or .Values.podAnnotations $checksum }}
      annotations:
        {{- with .Values.podAnnotations }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
        {{- if $checksum }}
        {{- /* the CSI volume is mounted only at pod start: restart the pods when the class changes */}}
        checksum/secret-provider-class: {{ include (print $.Template.BasePath "/secretProviderClass.yaml") . | sha256sum }}
        {{- end }}
      {{- end }}
      labels: {{- include "common.labels.standard" . | nindent 8 }}
        {{- include "workload-generic.labels.AppVersion" $ | nindent 8 }}
        {{- include "workload-generic.labels.kiali" $ | nindent 8 }}
        {{- include "workload-generic.labels.opentelemetry" $ | nindent 8 }}
        {{- if .Values.podLabels }}
        {{- include "common.tplvalues.render" (dict "value" .Values.podLabels "context" $) | nindent 8 }}
        {{- end }}
    spec:
      {{- with .Values.imagePullSecrets }}
      imagePullSecrets:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      serviceAccountName: {{ include "workload-generic.serviceAccountName" . }}
      securityContext:
        {{- toYaml .Values.podSecurityContext | nindent 8 }}

      containers:
        - name: {{ default "app" .Values.container.name }}
          securityContext:
            {{- toYaml .Values.securityContext | nindent 12 }}
          image: "{{ .Values.image.repository }}/{{ .Values.image.name }}:{{ .Values.image.tag | default .Chart.AppVersion }}"
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          {{- with .Values.container.command }}
          command:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          {{- with .Values.container.args }}
          args:
            {{- toYaml . | nindent 12 }}
          {{- end }}
          env:
            - name: MY_POD_IP
              valueFrom:
                fieldRef:
                  fieldPath: status.podIP
            - name: MY_POD_NAME
              valueFrom:
                fieldRef:
                  fieldPath: metadata.name
            - name: MY_NAMESPACE_NAME
              valueFrom:
                fieldRef:
                  fieldPath: metadata.namespace
            - name: MY_DEPLOYMENT_NAME
              valueFrom:
                fieldRef:
                  fieldPath: metadata.labels['app.kubernetes.io/name']
            - name: OTEL_SERVICE_NAME
              valueFrom:
                fieldRef:
                  fieldPath: metadata.labels['app.opentelemetry.io/service-name']
          {{- if .Values.env.enabled }}
            {{- toYaml .Values.env.data | nindent 12 }}
          {{- end }}
          {{- if .Values.secretProviderClass.enabled }}
          {{- range (include "workload-generic.secretProviderClass.envList" . | fromYamlArray) }}
            - name: {{ .env }}
              valueFrom:
                secretKeyRef:
                  name: {{ include "workload-generic.names.secretProviderClass.secretName" $ }}
                  key: {{ .env }}
          {{- end }}
          {{- end }}

          {{- if or .Values.secret.enabled .Values.configMap.enabled .Values.envFrom.existingConfigMaps.enabled .Values.envFrom.existingSecrets.enabled }}
          envFrom:
            {{- if .Values.secret.enabled }}
            - secretRef:
                name: {{ template "common.names.fullname" $ }}-helm
            {{- end }}
            {{- if .Values.configMap.enabled }}
            - configMapRef:
                name: {{ template "common.names.fullname" $ }}-helm
            {{- end }}
            {{- if .Values.envFrom.existingSecrets.enabled }}
            {{- range .Values.envFrom.existingSecrets.list }}
            - secretRef:
                name:  {{ . }}
            {{- end }}
            {{- end }}
            {{- if .Values.envFrom.existingConfigMaps.enabled }}
            {{- range .Values.envFrom.existingConfigMaps.list }}
            - configMapRef:
                name: {{ . }}
            {{- end }}
            {{- end }}
          {{- end }}
          {{- if eq .Values.kind "Deployment" }}
          ports:
            - name: http-app
              containerPort: {{ .Values.container.port }}
              protocol: TCP
            {{- range .Values.container.extra.ports }}
            - name: {{ .name }}
              containerPort: {{ .port }}
              protocol: {{ default "TCP" .protocol }}
            {{- end }}
          {{- if .Values.probe.startupProbe.enabled }}
          startupProbe:
            httpGet:
              path: {{ .Values.probe.startupProbe.path }}
              port: {{ .Values.probe.startupProbe.port | default .Values.probe.port | default "http-app" }}
            timeoutSeconds: {{ .Values.probe.startupProbe.timeoutSeconds }}
            periodSeconds: {{ .Values.probe.startupProbe.periodSeconds }}
            successThreshold: {{ .Values.probe.startupProbe.successThreshold }}
            failureThreshold: {{ .Values.probe.startupProbe.failureThreshold }}
            initialDelaySeconds: {{ .Values.probe.startupProbe.initialDelaySeconds }}
          {{- end }}
          livenessProbe:
            httpGet:
              path: {{ or .Values.probe.liveness .Values.probe.path }}
              port: {{ .Values.probe.port | default "http-app" }}
            timeoutSeconds: {{ .Values.probe.timeoutSeconds }}
            periodSeconds: {{ .Values.probe.periodSeconds }}
            successThreshold: {{ .Values.probe.successThreshold }}
            failureThreshold: {{ .Values.probe.failureThreshold }}
            initialDelaySeconds: {{ .Values.probe.initialDelaySeconds }}
          readinessProbe:
            httpGet:
              path: {{ or .Values.probe.readiness .Values.probe.path }}
              port: {{ .Values.probe.port | default "http-app" }}
            timeoutSeconds: {{ .Values.probe.timeoutSeconds }}
            periodSeconds: {{ .Values.probe.periodSeconds }}
            successThreshold: {{ .Values.probe.successThreshold }}
            failureThreshold: {{ .Values.probe.failureThreshold }}
            initialDelaySeconds: {{ .Values.probe.initialDelaySeconds }}
          {{- end }}
          resources:
            {{- toYaml .Values.resources | nindent 12 }}
          {{- if or .Values.containers.volumeMounts.extra.enabled .Values.secretProviderClass.enabled .Values.configMap.injectFile.enabled .Values.volumes.persistentVolumeClaim.enabled }}
          volumeMounts:
            {{- range .Values.volumes.persistentVolumeClaim.itens }}
            {{- if not (or .mountPath .mounts) }}
            {{- fail (printf "volumes.persistentVolumeClaim.itens[%s]: mountPath or mounts is required" .name) }}
            {{- end }}
            {{- if .mountPath }}
            - name: {{ .name }}
              mountPath: {{ .mountPath }}
            {{- end }}
            {{- /* the same volume mounted several times, each with a subPath (e.g. two directories of one EFS PV) */}}
            {{- $volume := .name }}
            {{- range .mounts }}
            - name: {{ $volume }}
              mountPath: {{ required (printf "volumes.persistentVolumeClaim.itens[%s].mounts[].mountPath is required" $volume) .mountPath }}
              {{- with .subPath }}
              subPath: {{ . }}
              {{- end }}
              {{- if .readOnly }}
              readOnly: true
              {{- end }}
            {{- end }}
            {{- end }}
            {{- range $key, $value := .Values.configMap.injectFile.itens }}
            - name: {{ $key }} 
              mountPath: {{ $value.destPath }}
              subPath: {{ $value.name }}
              readOnly: true
            {{- end }}
            {{- if .Values.secretProviderClass.enabled }}
            {{- if .Values.secretProviderClass.mountPath }}
            - name: secrets-store
              mountPath: {{ .Values.secretProviderClass.mountPath }}
              readOnly: true
            {{- end }}
            {{- range .Values.secretProviderClass.objects }}
            {{- if .destPath }}
            - name: secrets-store
              mountPath: {{ .destPath }}
              subPath: {{ include "workload-generic.secretProviderClass.fileName" . }}
              readOnly: true
            {{- end }}
            {{- range .jmesPath }}
            {{- if .destPath }}
            - name: secrets-store
              mountPath: {{ .destPath }}
              subPath: {{ .objectAlias }}
              readOnly: true
            {{- end }}
            {{- end }}
            {{- end }}
            {{- end }}
            {{- if .Values.containers.volumeMounts.extra.enabled }}
              {{- toYaml .Values.containers.volumeMounts.extra.data | nindent 12 }}
            {{- end }}
          {{- end }}
        {{- range .Values.containers.planList }}
        - {{- toYaml . | nindent 10 }}
        {{- end }}
      {{- if .Values.initContainers.enabled }}
      initContainers:
        {{- if .Values.initContainers.waitForCmd.command }}
        - name: wait-for-cmd
          image: {{ .Values.initContainers.waitForCmd.image }}
          imagePullPolicy: IfNotPresent
          command:
            {{- toYaml .Values.initContainers.waitForCmd.command | nindent 12 }}
        {{- end }} 
        {{- if .Values.initContainers.extras }} 
          {{- toYaml .Values.initContainers.extras | nindent 8 }}
        {{- end }}   
      {{- end }}
      {{- with .Values.topologySpreadConstraints }}
      topologySpreadConstraints:
        {{- toYaml . | nindent 8 }}
      {{- end }}    
      {{- with .Values.nodeSelector }}
      nodeSelector:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.affinity }}
      affinity:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.tolerations }}
      tolerations:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- with .Values.hostAliases }}
      hostAliases:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      {{- if or .Values.volumes.extra.enabled .Values.secretProviderClass.enabled .Values.configMap.injectFile.enabled .Values.volumes.persistentVolumeClaim.enabled }}
      volumes:
        {{- range .Values.volumes.persistentVolumeClaim.itens }}
        - name: {{ .name }}
          persistentVolumeClaim:
            claimName: {{ .claimName }}
        {{- end }}
        {{- range $key, $value := .Values.configMap.injectFile.itens }}
        - name: {{ $key }} 
          configMap:
            name: {{ include "workload-generic.names.injectFile.name" ( dict "name" $key "context" $)  }}
            {{- if $value.mode }}
            defaultMode: {{ $value.mode }}
            {{- end }}
        {{- end }}
        {{- if .Values.secretProviderClass.enabled }}
        - name: secrets-store
          csi:
            driver: secrets-store.csi.k8s.io
            readOnly: true
            volumeAttributes:
              secretProviderClass: {{ include "workload-generic.names.secretProviderClass.name" . }}
        {{- end }}
        {{- with .Values.volumes.extra.data }}
           {{- toYaml . | nindent 8 }}
        {{- end }}
      {{- end }}
      {{- if eq .Values.kind "CronJob" }}
      restartPolicy: {{ .Values.cronJob.restartPolicy }}
      {{- end }}
{{- end }}

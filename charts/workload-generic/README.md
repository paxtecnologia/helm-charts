# workload-generic

Chart genérico para uma aplicação: um **Deployment** (serviço), um **StatefulSet** (serviço cujos pods precisam de nome fixo), um **CronJob** (tarefa agendada) ou um **Job** (uma execução por deploy), escolhido por `kind`. O pod é escrito uma vez só (`templates/_pod.tpl`) e vale para os quatro: imagem, `command`/`args`, env, `envFrom`, `secret`, `configMap`, `injectFile`, `secretProviderClass`, PVC, volumes extras, `initContainers`, sidecars (`containers.planList`), `nodeSelector`, `tolerations`, `affinity`, `hostAliases`, `resources`, `securityContext`, ServiceAccount e `calicoPolicy`.

Substitui o `ms-generic` (o mesmo chart com `kind: Deployment`, values compatíveis) e o `cron-job`.

## `kind`

| | `Deployment` (padrão) | `StatefulSet` | `CronJob` | `Job` |
|---|---|---|---|---|
| Só neste kind | `deployment.*` | o bloco `statefulSet` e o Service headless `<release>-headless` | o bloco `cronJob` (`schedule`, `timeZone`, `concurrencyPolicy`, histórico, `ttlSecondsAfterFinished`, `backoffLimit`, `activeDeadlineSeconds`, `restartPolicy`…) | o bloco `job` (`replaceRunning`, `backoffLimit`, `activeDeadlineSeconds`, `ttlSecondsAfterFinished`, `restartPolicy`) |
| Deployment e StatefulSet | Service, ServiceMonitor, Ingress, HTTPRoute, HPA, probes, `container.port`, `replicaCount` | (igual) | — | — |
| `secretProviderClass` | os pods reiniciam quando a classe muda (annotation `checksum/secret-provider-class`) | (igual) | sem checksum: cada execução cria um pod novo, que já lê a versão atual | (igual ao CronJob) |

O chart falha, em vez de ignorar, quando `kind` não é `Deployment`, `StatefulSet`, `CronJob` nem `Job`, quando falta `cronJob.schedule` num CronJob, e quando um CronJob ou um Job liga `ingress`, `httpRoute` ou `autoscaling`. O Service e o ServiceMonitor (ligados por padrão) só não são gerados num CronJob nem num Job.

```yaml
kind: CronJob
cronJob:
  schedule: "*/10 * * * *"
  timeZone: America/Sao_Paulo
container:
  command: ["/bin/sh", "-c"]
  args: ["echo run"]
```

## Job

Para uma tarefa que roda uma vez por deploy, como a migração de um banco de dados:

```yaml
kind: Job
job:
  activeDeadlineSeconds: null   # padrão: sem limite
container:
  command: ["/bin/sh", "-c"]
  args: ["echo run"]
```

- **Quando roda:** o Job é um hook do Helm (`post-install`, `post-upgrade`), criado depois dos outros recursos do release. Cada `helm upgrade` apaga o Job anterior e roda de novo, mesmo sem mudança nos values: a tarefa precisa poder repetir sem efeito colateral.
- **Resultado e logs:** o Helm sempre espera o Job (sem `--wait-for-jobs`), falha se ele falhar e, no Helm 4, mostra os logs quando ele termina. Use um `--timeout` maior que a execução: ele encerra a espera do Helm, não o Job.
- **Um Job por vez:** se o Job anterior do release ainda não terminou, o deploy falha sem mudar nada ([abaixo](#job-anterior-ainda-rodando-jobreplacerunning)).
- **`helm rollback`** não roda o Job nem desfaz o que ele fez. **`helm uninstall`** não apaga o Job: use `kubectl delete job`.
- **`--no-hooks`** pula o Job.
- **Sem nova tentativa por padrão** (`backoffLimit: 0`, `restartPolicy: Never`). O Job terminado fica no cluster até o próximo deploy; `ttlSecondsAfterFinished` apaga antes.

Exemplo: `.dev/job/basic.yaml`.

### Job anterior ainda rodando (`job.replaceRunning`)

No upgrade, o Helm apaga o Job anterior, mesmo rodando. Por isso o chart procura antes, no namespace, um Job do release que ainda não terminou (sem a condição `Complete` nem `Failed`):

| Job anterior | `replaceRunning: false` (padrão) | `replaceRunning: true` |
|---|---|---|
| Não existe, `Complete` ou `Failed` | faz o deploy | faz o deploy |
| Rodando ou travado | **o deploy falha e nada muda** | faz o deploy e apaga o Job anterior |

A conferência usa `lookup`: quem faz o deploy precisa poder listar Jobs no namespace, e o `helm template` sem cluster não confere nada. Enquanto o Helm ainda espera o primeiro deploy, ele mesmo recusa um segundo no mesmo release, com qualquer valor.

**Migração de banco (`false`).** O Job `my-migration` passa do `--timeout`: o Helm desiste, mas o Job continua. Um novo deploy para com o nome do Job e os comandos para conferir e apagar, em vez de matar a migração no meio.

**Tarefa que pode ser interrompida (`true`).** Ex.: refazer um cache do zero. O Helm apaga o Job anterior e cria o novo; os pods podem rodar juntos por um momento (o antigo tem até 30 s para encerrar). Só use se a tarefa aceitar isso.

```yaml
kind: Job
job:
  replaceRunning: true
```

**Job travado.** Com uma tag de imagem que não existe, o pod fica em `ImagePullBackOff`: o container nunca começou, então nunca falhou, e o `backoffLimit` não vale. O Job segue sem terminar e barra o próximo deploy até ser apagado (`kubectl -n <namespace> delete job <job>`). Antes de apagar, veja o pod:

| Pod | O que significa | Apagar? |
|---|---|---|
| `ImagePullBackOff`, `Pending`, `ContainerCreating` | o container da tarefa não começou | sim |
| `Running` | pode estar trabalhando ou esperando (ex.: um lock no banco) | só depois de ver os logs e o banco |

Para não depender disso, `job.activeDeadlineSeconds` marca o Job como `Failed` depois do prazo e libera o próximo deploy. Ele também mata um Job que está trabalhando: evite em migração de banco.

## StatefulSet

Para servidores que se replicam entre si: cada pod tem um nome DNS fixo para entrar na lista de peers dos outros. Além do Service normal `<release>` (para os clientes), o chart cria o Service headless **`<release>-headless`** (`clusterIP: None`, `publishNotReadyAddresses: true`, para os pods se acharem ainda durante o start), que é o `serviceName` do StatefulSet. O headless sai com o label `prometheus.io/scrape: "false"`, fora do ServiceMonitor: as métricas são coletadas uma vez só, pelo Service normal. O nome de cada pod:

```
<release>-<ordinal>.<release>-headless.<namespace>.svc     # ex.: my-app-0.my-app-headless.my-ns.svc
```

(com `nameOverride`/`fullnameOverride`, troque `<release>` pelo nome dos recursos). O chart injeta `MY_POD_NAME` (`metadata.name`) antes de `env.data`, então dá para montar o próprio nome com `$(MY_POD_NAME)`; `env.data` vai como está, então `valueFrom.fieldRef` também funciona:

```yaml
kind: StatefulSet
replicaCount: 3
env:
  enabled: true
  data:
    - name: POD_IP
      valueFrom:
        fieldRef:
          fieldPath: status.podIP
    - name: SERVER_HOSTNAME
      value: "$(MY_POD_NAME).my-app-headless.my-ns.svc"
    - name: SERVER_PEERS
      value: "http://my-app-0.my-app-headless.my-ns.svc:8080,http://my-app-1.my-app-headless.my-ns.svc:8080,http://my-app-2.my-app-headless.my-ns.svc:8080"
statefulSet:
  podManagementPolicy: Parallel   # padrão; OrderedReady sobe um por vez
  updateStrategy:
    type: RollingUpdate
  volumeClaimTemplates: []        # opcional: um PVC por pod, montado com containers.volumeMounts.extra
```

Exemplo completo (com `volumeClaimTemplates`): `.dev/statefulSet/peers.yaml`.

## Nomes

Os nomes vêm do **release**, não do chart: com o release `edi-x`, o Deployment/CronJob/Job, o Service, a ServiceAccount, o `SecretProviderClass` etc. se chamam `edi-x`, e os labels `app.kubernetes.io/name` e `app` (Kiali) também são `edi-x`. `nameOverride` troca o nome base (recursos `<release>-<nameOverride>`, a não ser que o release já contenha o nome) e `fullnameOverride` troca o nome dos recursos inteiro.

## Recursos (`resources`)

O padrão é só um request de CPU de `10m`; cada release define o que precisa. O Helm mescla os values do release com os do chart, então `requests.cpu` continua `10m` enquanto o release não definir outro valor. Para não ter request de CPU, use `requests.cpu: null`.

```yaml
resources:
  requests:
    cpu: 250m
    memory: 512Mi
  limits:
    memory: 512Mi
```

Com `autoscaling` por CPU (`utilizationPercentage`), o percentual é sobre o request: defina o request real da aplicação, senão o HPA escala cedo demais.

## Probes (`probe`)

Liveness e readiness usam `probe.port` (padrão `http-app`, a porta de `container.port`). O startupProbe usa `probe.startupProbe.port` e, se vazio, `probe.port`. Para checar uma porta separada (por exemplo, um actuator em porta própria), declare a porta em `container.extra.ports` e aponte as probes para o nome dela:

```yaml
container:
  port: 8080
  extra:
    ports:
      - name: http-mgmt
        port: 8081
probe:
  port: http-mgmt
  liveness: /actuator/health/liveness
  readiness: /actuator/health/readiness
  startupProbe:
    path: /actuator/health/liveness
```

Cada probe pode ser desligada ou trocada por um comando:

| Campo | Efeito |
|---|---|
| `probe.livenessProbe.enabled` / `probe.readinessProbe.enabled` / `probe.startupProbe.enabled` | `false` = sem a probe (padrão `true`) |
| `probe.livenessProbe.path` / `probe.readinessProbe.path` | caminho HTTP; vazio = `probe.liveness` / `probe.readiness` (formato antigo, continua valendo) e depois `probe.path` |
| `probe.<livenessProbe, readinessProbe, startupProbe>.exec.command` | checa por comando em vez de `httpGet` |

## Encerramento do pod (`container.lifecycle`)

Quando o pod é trocado, o Kubernetes tira o pod do Service e manda a aplicação encerrar ao mesmo tempo. Se ela fecha na hora, as requisições em andamento e as que ainda chegam ao pod falham. Um `preStop` com espera adia a ordem de encerrar: o pod sai do Service e termina o que tem antes.

`container.lifecycle` (vazio por padrão) vai como está para o container. O `sleep` nativo exige Kubernetes 1.30 ou mais novo e não precisa de shell na imagem:

```yaml
container:
  lifecycle:
    preStop:
      sleep:
        seconds: 10
```

A espera conta nos 30s do `terminationGracePeriodSeconds`: `preStop` mais o tempo que a aplicação leva para encerrar precisa caber neles, senão o container é morto.

## Deployment sem porta

Para um processo que não abre porta (por exemplo, um agente que só faz conexões de saída): `container.port: null` tira a porta `http-app` e `service.enabled: false` não cria o Service nem o Pod de `helm test`. `serviceMonitor`, `ingress` e `httpRoute` dependem do Service e precisam estar desligados (o render falha se algum estiver ligado). Exemplo completo em `.dev/deployment/noPort.yaml`:

```yaml
container:
  port: null
service:
  enabled: false
serviceMonitor:
  enabled: false
probe:
  startupProbe:
    enabled: false
  livenessProbe:
    exec:
      command: ["sh", "-c", "pgrep -x my-agent"]
  readinessProbe:
    enabled: false
deployment:
  strategy:
    type: Recreate   # uma instância por vez
```

## Migrar do `ms-generic`

Os values são os mesmos (`kind` padrão é `Deployment`). No `ms-generic` os recursos se chamavam `<release>-ms-generic`, com o label `app.kubernetes.io/name: ms-generic` no seletor do Deployment (imutável). Para migrar um app que já existe sem mudar nada, use **`nameOverride: ms-generic`**: nomes, seletor e labels continuam iguais e o Deployment é atualizado no lugar. Sem ele, os recursos passam a se chamar `<release>`: o Helm cria os novos e apaga os antigos no mesmo deploy, e o que referencia o Service pelo nome (rotas, outros apps) precisa mudar junto.

## Migrar do `cron-job`

`kind: CronJob` e o agendamento vai para o bloco `cronJob`. Para manter o nome `<release>-cronjob-generic` do CronJob, use `nameOverride: cronjob-generic`.

| `cron-job` | `workload-generic` |
|---|---|
| `schedule`, `concurrencyPolicy`, `suspend` | `cronJob.schedule`, `cronJob.concurrencyPolicy`, `cronJob.suspend` |
| `clearJobHistory.*` | `cronJob.ttlSecondsAfterFinished` (`null` = manter os Jobs) e `cronJob.successfulJobsHistoryLimit` / `failedJobsHistoryLimit` |
| `jobTemplate.*` | `cronJob.backoffLimit`, `parallelism`, `completions`, `activeDeadlineSeconds`, `restartPolicy` |
| `image.command`, `image.args` | `container.command`, `container.args` |
| `env` (lista) | `env.enabled: true` + `env.data` |
| `containersSecondary` | `containers.planList` |
| `MY_JOB_NAME` (env) | `MY_POD_NAME` |

## Volumes persistentes (`volumes.persistentVolumeClaim`)

Cada item de `itens` é um volume montado no pod (`name` dentro do pod, `mountPath`) e um PVC (`claimName`). Vários itens geram vários volumes. `existingClaim: true` usa um PVC que já existe, sem criar nada.

- **PVC dinâmico** (padrão): o PVC pede o disco à StorageClass do item (`storageClassName`). A política de retenção vem da StorageClass.
- **PV estático** (`persistentVolume.enabled: true`): para um caminho fixo de um file system (ex.: EFS montado direto, sem access point). O chart cria também o PV, e o par fica preso um ao outro:
  - **PV** `<namespace>-<claimName>` (nome único no cluster, porque o PV não tem namespace), com `storageClassName: ""`, `persistentVolumeReclaimPolicy: Retain`, `capacity` e `accessModes` do item, `claimRef` para o PVC do próprio release e `csi` (`driver`, `volumeHandle`, `volumeAttributes` opcional) e `mountOptions` opcional;
  - **PVC** `<claimName>` com `storageClassName: ""` e `volumeName` = o PV.

  Cada release cria os próprios PV e PVC; dois releases podem ter PVs diferentes para o mesmo caminho. Com `Retain`, um `helm uninstall` apaga o PV e o PVC, mas não os dados do file system. O driver CSI (ex.: `efs.csi.aws.com`) precisa estar instalado no cluster.

```yaml
volumes:
  persistentVolumeClaim:
    enabled: true
    itens:
      - name: input
        mountPath: /data/input
        claimName: my-app-input
        accessModes: ReadWriteMany
        size: 1Gi
        persistentVolume:
          enabled: true
          csi:
            driver: efs.csi.aws.com
            volumeHandle: fs-0123456789abcdef0:/my-app/input
```

**Vários diretórios do mesmo volume, sem duplicar PV e PVC:** use `mounts` no lugar de (ou junto com) `mountPath`. O mesmo volume é montado várias vezes, cada uma com o seu `subPath` (e `readOnly` opcional). Ex.: um PV na pasta-pai `fs-...:/my-app/shared` e duas montagens:

```yaml
      - name: shared
        claimName: my-app-shared
        accessModes: ReadWriteMany
        size: 1Gi
        persistentVolume:
          enabled: true
          csi:
            driver: efs.csi.aws.com
            volumeHandle: fs-0123456789abcdef0:/my-app/shared
        mounts:
          - mountPath: /data/reports
            subPath: reports          # fs-...:/my-app/shared/reports
          - mountPath: /data/archive
            subPath: archive
            readOnly: true
```

O PV dá acesso à pasta-pai, mas o container só vê os subdiretórios montados; o kubelet cria o subdiretório se ele não existir. Cada item precisa de `mountPath` ou `mounts`.

Mais exemplos (vários PVs, um PVC dinâmico e `mounts` juntos): [`.dev/persistentVolumeClaim/staticPv.yaml`](.dev/persistentVolumeClaim/staticPv.yaml).

## Como testar para desenvolver

Cada arquivo de `.dev` é um caso; renderize um por vez (os de `.dev/cronJob` usam `kind: CronJob` e os de `.dev/job`, `kind: Job`):

```shell
for f in $(find .dev -type f -name '*.yaml'); do
  helm template -n batata --values ./values.yaml --values "$f" default . > /dev/null || echo "FALHA: $f"
done
```

Validação contra o schema do Kubernetes e das CRDs, sem cluster:

```shell
for f in $(find .dev -type f -name '*.yaml'); do helm template -n batata --values ./values.yaml --values "$f" default .; echo ---; done \
  | kubeconform -strict -summary \
      -schema-location default \
      -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'
```

## Gateway API (`httpRoute`)

Dois formatos, que podem ser usados juntos:

- **Rota única (formato original):** `httpRoute.enabled: true` com `parentRefs`, `hostnames` e `rules` no primeiro nível. Renderiza igual às versões anteriores (agora com `namespace` no metadata).
- **Várias rotas:** `httpRoute.items`, um `HTTPRoute` por item (ex.: um por classe de gateway), como o `ingress.items`. Nome: `<fullname>[-<namespace>]-<nameSuffix>`; `nameSuffix` usa `parentRefs[0].name` por padrão, e `nameOverride` substitui o nome inteiro.

Em cada regra: `matches` aceita, além de `path` (padrão `PathPrefix` `/`), qualquer campo de match do Gateway API (`headers`, `queryParams`, `method`); `filters` e `timeouts` vão do jeito que estão. O `backendRefs` é sempre o Service deste chart. `httpRoute.commonAnnotations` vale para todas as rotas; as `annotations` de cada rota têm precedência.

## Network policies do Calico (`calicoPolicy`)

A API é escolhida pelo cluster (`calicoPolicy.apiVersion` vazio):

- cluster que serve `crd.projectcalico.org/v1` (os EKS existentes): `crd.projectcalico.org/v1`, **exatamente como antes**, para um upgrade não trocar o grupo de uma policy que já existe;
- senão, `projectcalico.org/v3` (Calico com CRDs nativas v3).

Sem cluster (`helm template` sem `--kube-context`/`--api-versions`), usa `crd.projectcalico.org/v1`. Para forçar, defina `calicoPolicy.apiVersion`.

- `calicoPolicy.ingress`: entrada vinda dos namespaces com o label `calico.policy/<name>.<namespace>: allow-ingress`.
- `calicoPolicy.egress`: no `projectcalico.org/v3`, saída para os namespaces com o label `calico.policy/<name>.<namespace>: allow-egress`. No `crd.projectcalico.org/v1` a regra continua como era (`source` numa regra de egress, que é o próprio pod), para não mudar o comportamento dos clusters existentes.


### Regras do próprio release (`calicoPolicy.rules`)

Para o que o `ingress`/`egress` por label de namespace não cobre, como saída para a internet ou para um IP e porta fora do cluster: as regras de `calicoPolicy.rules.egress` e `calicoPolicy.rules.ingress` vão **como estão** para o `spec` de uma `NetworkPolicy` do Calico, `allow-rules-<fullname>`, no namespace do release. O `types` sai das listas preenchidas, e o selector padrão pega só os pods do release (`app.kubernetes.io/instance` e `app.kubernetes.io/name`), trocável por `calicoPolicy.rules.selector`. Vale para `Deployment` e `CronJob`, e a API (v1 ou v3) segue o `calicoPolicy.apiVersion`.

```yaml
calicoPolicy:
  rules:
    egress:
      - action: Allow          # HTTPS para qualquer destino
        protocol: TCP
        destination:
          nets: [0.0.0.0/0]
          ports: [443]
```

Com sidecar do Istio, o tráfego sai com o IP do pod, então a mesma regra vale. Mais exemplos: [`.dev/calicoPolicy/rules.yaml`](.dev/calicoPolicy/rules.yaml).

## Saída restrita por nome de DNS (`istio.egress`)

O Calico OSS só filtra por IP (`nets`). Para liberar a saída só para alguns hosts, o filtro por nome fica no Istio, **só para os pods do release** (precisa do sidecar do Istio nos pods):

- `Sidecar` `<fullname>` com `workloadSelector` nos pods do release, `outboundTrafficPolicy.mode: REGISTRY_ONLY` e `egress.hosts` só com o que o release precisa: os próprios hosts (`./<host>`), `istio-system/*` e, com `clusterServices: true` (padrão), os serviços do cluster (`*/*.svc.<clusterDomain>`). Com dois releases no mesmo namespace, cada um alcança só os próprios hosts externos. Os outros releases do namespace não são afetados.
- `clusterServices: false`: o release sai só para os próprios hosts (e `istio-system`). `clusterDomain` (padrão `cluster.local`) para clusters com outro domínio. `extraHosts`: outros hosts no formato `<namespace>/<host>` (por exemplo, um `ServiceEntry` de outro namespace).
- **Lista do namespace (`namespaceSidecar`, 0.9.3):** o Istio aplica um `Sidecar` só por pod e não junta listas, então o `Sidecar` do release substitui o `Sidecar` do namespace (sem `workloadSelector`). Com `namespaceSidecar: <nome>`, no deploy o release lê esse `Sidecar` (Helm `lookup`) e copia os hosts dele, somando `hosts` e `extraHosts`. `istio-system` e `clusterServices` não entram: quem decide é a lista do namespace. A lista fica num lugar só (o `Sidecar` do namespace) e cada release só acrescenta o que é dele. O deploy falha se o `Sidecar` do namespace não existir (nunca abre), `helm template` sem cluster não consegue renderizar, e uma mudança na lista do namespace só chega ao release no próximo deploy dele.
- um `ServiceEntry` por host, `<fullname>-egress-<host>`, com `location: MESH_EXTERNAL`, `resolution: DNS` (`NONE` para host com `*`) e `exportTo` (padrão `["."]`, o namespace do release).
- `protocol` padrão `TLS`: filtra pelo SNI, sem abrir o TLS.
- **Destino sem nome (só IP):** `addresses` no host (IP ou CIDR). O `host` vira só o nome do registro, o Envoy decide pelo endereço e pela porta, e a `resolution` padrão passa a ser `NONE`. Use `protocol: TCP` para SSH, TLS sem SNI ou HTTP direto no IP. `resolution` pode ser forçada por host (`NONE`, `DNS`, `STATIC`).

A rede em si continua precisando da regra do Calico para a porta. Exemplo completo (HTTPS para um host só):

```yaml
podLabels:
  sidecar.istio.io/inject: "true"
calicoPolicy:
  rules:
    egress:
      - action: Allow                     # TCP 443 para fora das faixas privadas
        protocol: TCP
        destination:
          nets: [0.0.0.0/0]
          notNets: [10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16]
          ports: [443]
istio:
  egress:
    enabled: true                         # e o Istio deixa passar só estes hosts
    hosts:
      - host: api.example.com
        ports:
          - number: 443
```

Mais exemplos: [`.dev/istio/egress.yaml`](.dev/istio/egress.yaml).

## Regras de acesso do Istio (`istio.authorizationPolicies`, 0.9.4; exemplos com `ports` na 0.9.5)

Uma `AuthorizationPolicy` (`security.istio.io/v1`) por item, **só para os pods do release** (precisa do sidecar do Istio nos pods):

- nome `<fullname>-<name>`, `selector` nos pods do release;
- `action` padrão `DENY` (também `ALLOW`, `AUDIT`, `CUSTOM`);
- `rules` do jeito que está ([referência do Istio](https://istio.io/latest/docs/reference/config/security/authorization-policy/)).

Quem confere é o sidecar do pod, depois do gateway: o `path` já chega reescrito (sem o prefixo que o `httpRoute` tirou) e o `Host` é o que o cliente mandou. Exemplo: negar um caminho de administração só para o nome público.

```yaml
istio:
  authorizationPolicies:
    - name: deny-public-admin
      rules:
        - to:
            - operation:
                ports: ["80"]
                hosts: ["app.example.com"]
                paths: ["/admin", "/admin/*"]
```

**Declare sempre `ports`** (a porta da aplicação no pod): sem porta, um `DENY` só com atributos HTTP (`hosts`, `paths`, `methods`) também nega todo o tráfego TCP puro do pod, e o `helm upgrade` mostra o warning do Istio (`configured AuthorizationPolicy will deny all traffic to TCP ports...`).

Mais exemplos: [`.dev/istio/authorizationPolicies.yaml`](.dev/istio/authorizationPolicies.yaml).

## Secrets de cofre externo como arquivo (`secretProviderClass`)

Monta segredos de um cofre externo (ex.: AWS Secrets Manager) como **arquivos** no pod, pelo Secrets Store CSI Driver. Exige o driver e o provider no cluster (no EKS, o add-on `aws-secrets-store-csi-driver-provider`). Sem `env`, **nenhum Secret do Kubernetes é criado**. Exemplos de todos os modos: [`.dev/secretProviderClass/aws.yaml`](.dev/secretProviderClass/aws.yaml).

- Um `SecretProviderClass` por release, com o nome `<fullname>`.
- `parameters` vai para o provider do jeito que está. Na AWS com Pod Identity: `region` e `usePodIdentity: "true"`. A permissão vem da associação de Pod Identity da ServiceAccount do chart (`serviceAccount.name`), sem anotação.
- `objects` vai para o provider do jeito que está (`objectName`, `objectType`, `objectAlias`, `jmesPath`…), mais o nosso `destPath`.
- `mountPath` (padrão `/mnt/secrets-store`): diretório com todos os objetos. Com `""`, o diretório não é montado.
- `destPath`: monta só aquele objeto, com `subPath`, no caminho exato, sem esconder o resto do diretório da imagem. O nome do arquivo é o `objectAlias`, ou o `objectName` com `/` trocado por `_`, então use `objectAlias`.
- **Secret com N arquivos: um objeto só, com `jmesPath`.** O provider lê cada objeto uma vez. Repetir o mesmo `objectName` N vezes faz N leituras no cofre. O certo é guardar a secret como JSON, com uma chave por arquivo, e quebrar com `jmesPath` (1 leitura, N arquivos). Cada entrada do `jmesPath` também aceita `destPath`. O valor de cada chave precisa ser texto (XML e YAML funcionam, escapados no JSON); binário não serve por esse caminho.
- **Variável de ambiente, para app que não lê arquivo:** `env: <NOME>` num objeto ou numa entrada do `jmesPath`. O CSI driver copia aquele arquivo para o Secret do Kubernetes `<fullname>-spc` (o `secretObjects` é gerado pelo chart), e o container lê com `secretKeyRef`. Exige `syncSecret.enabled: true` no driver (no add-on, o bloco `secrets-store-csi-driver`). O Secret só é criado quando o pod monta o volume. `env` e `destPath` podem ser usados juntos.
- Os arquivos são lidos quando o pod sobe. Um valor novo no cofre só entra quando o pod reinicia. Uma mudança no `secretProviderClass` reinicia os pods sozinha (annotation `checksum/secret-provider-class`).

```yaml
secretProviderClass:
  enabled: true
  parameters:
    region: us-east-1
    usePodIdentity: "true"
  objects:
    - objectName: my-app/config-xml
      objectType: secretsmanager
      objectAlias: config.xml
      destPath: /opt/app/conf/config.xml
```

Secret com N arquivos (1 leitura no cofre), com o valor `{"config_xml": "<...>", "application_yaml": "..."}`:

```yaml
secretProviderClass:
  enabled: true
  parameters:
    region: us-east-1
    usePodIdentity: "true"
  objects:
    - objectName: my-app/configs
      objectType: secretsmanager
      objectAlias: configs.json          # o JSON inteiro também vira arquivo
      jmesPath:
        - path: config_xml
          objectAlias: config.xml
          destPath: /opt/app/conf/config.xml
        - path: application_yaml
          objectAlias: application.yaml
          destPath: /opt/app/application.yaml
```

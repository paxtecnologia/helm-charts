> **Depreciado.** Use o [`workload-generic`](../workload-generic/README.md) com `kind: Deployment` (padrão): os values são os mesmos, e com `nameOverride: ms-generic` os nomes e o seletor dos recursos continuam iguais. Este chart continua publicado para os releases que já existem, sem features novas.

## Como testar para desenvolver

```shell
helm template -n batata --values ./values.yaml $(find .dev -type f | sed 's/^/--values /' | tr '\n' ' ') default .
```
## Gateway API (`httpRoute`) — 1.3.0

Dois formatos, que podem ser usados juntos:

- **Rota única (formato original):** `httpRoute.enabled: true` com `parentRefs`, `hostnames` e `rules` no primeiro nível. Renderiza igual às versões anteriores (agora com `namespace` no metadata).
- **Várias rotas:** `httpRoute.items`, um `HTTPRoute` por item (ex.: um por classe de gateway), como o `ingress.items`. Nome: `<fullname>[-<namespace>]-<nameSuffix>`; `nameSuffix` usa `parentRefs[0].name` por padrão, e `nameOverride` substitui o nome inteiro.

Em cada regra: `matches` aceita, além de `path` (padrão `PathPrefix` `/`), qualquer campo de match do Gateway API (`headers`, `queryParams`, `method`); `filters` e `timeouts` vão do jeito que estão. O `backendRefs` é sempre o Service deste chart. `httpRoute.commonAnnotations` vale para todas as rotas; as `annotations` de cada rota têm precedência.

## Network policies do Calico (`calicoPolicy`) — 1.3.0

A API é escolhida pelo cluster (`calicoPolicy.apiVersion` vazio):

- cluster que serve `crd.projectcalico.org/v1` (os EKS existentes): `crd.projectcalico.org/v1`, **exatamente como antes**, para um upgrade não trocar o grupo de uma policy que já existe;
- senão, `projectcalico.org/v3` (Calico com CRDs nativas v3).

Sem cluster (`helm template` sem `--kube-context`/`--api-versions`), usa `crd.projectcalico.org/v1`. Para forçar, defina `calicoPolicy.apiVersion`.

- `calicoPolicy.ingress`: entrada vinda dos namespaces com o label `calico.policy/<name>.<namespace>: allow-ingress`.
- `calicoPolicy.egress`: no `projectcalico.org/v3`, saída para os namespaces com o label `calico.policy/<name>.<namespace>: allow-egress`. No `crd.projectcalico.org/v1` a regra continua como era (`source` numa regra de egress, que é o próprio pod), para não mudar o comportamento dos clusters existentes.

## Secrets de cofre externo como arquivo (`secretProviderClass`) — 1.4.0

Monta segredos de um cofre externo (ex.: AWS Secrets Manager) como **arquivos** no pod, pelo Secrets Store CSI Driver. Exige o driver e o provider no cluster (no EKS, o add-on `aws-secrets-store-csi-driver-provider`). Sem `env`, **nenhum Secret do Kubernetes é criado**. Reescrito na 1.4.0: o formato anterior (`itens`, `secretObjects` gerado sempre e `envFrom`) não era usado e saiu. Exemplos de todos os modos: [`.dev/secretProviderClass/aws.yaml`](.dev/secretProviderClass/aws.yaml).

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

## Correções — 1.5.0

- **`configMap.enabled`**: o chart agora cria o ConfigMap `<fullname>-helm` a partir de `configMap.data` (antes o Deployment fazia `envFrom` de um ConfigMap que não existia, e o pod não subia).
- **`service.annotations`** vale mesmo sem `commonAnnotations` (antes era ignorado), nos dois Services.
- **`initContainers.extras`**: o default do values passou de `extra` para `extras`, o nome que o template lê.
- **PVC**: sai o `persistentVolumeReclaimPolicy`, que é campo do PV e era descartado. A política (`Retain`/`Delete`) vem da StorageClass.
- **`revisionHistoryLimit`** vale também com o HPA ligado.
- **`NOTES.txt`** mostra as URLs a partir de `ingress.items`.
- **Ingress**: só `networking.k8s.io/v1` (Kubernetes 1.19 ou mais novo); o `pathType` padrão é `Prefix`, porque nessa API ele é obrigatório.
- **HPA** com `namespace` no metadata; o Service extra não gera mais um documento vazio; o container usa `container.name` (padrão `app`, igual a antes).

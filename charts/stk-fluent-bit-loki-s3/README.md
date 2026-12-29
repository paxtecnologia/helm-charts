
## Base values
https://github.com/grafana/loki/blob/main/production/helm/loki/values.yaml


### Saída do fluent-bit para o Loki

O bloco `fluent-bit.config.outputs` já vem pronto: envia para o `loki-write` do namespace do release, com as etiquetas `namespace`, `container` e os labels do pod. Não copie o bloco para o values do cluster: quem copia deixa de receber o que mudar aqui. Acrescente o que é do cluster em `fluent-bit.lokiOutput`:

```yaml
fluent-bit:
  lokiOutput:
    extraLabels:          # somadas às etiquetas do chart
      cluster: my-cluster
    extraOptions: {}      # opções a mais da saída loki (ex.: tenant_id)
    extraOutputs: ""      # outros blocos [OUTPUT], em texto
    host: ""              # vazio: loki-write.<namespace do release>.svc.cluster.local
    port: 3100
    queueSize: 2G         # fila em disco de cada nó
```

Cada etiqueta nova multiplica os streams do Loki: use só valores que variam pouco. `container` separa o log da aplicação do log do sidecar no mesmo pod: `{namespace="my-namespace", container="istio-proxy"}`.

Atualizando da 0.2 para a 0.3: o values que já tem `config.outputs` continua valendo no lugar do bloco do chart. Para passar a usar o do chart, apague esse bloco e informe o `lokiOutput`.

### Campo do log: etiqueta, texto ou fora

Por padrão, todo label do pod vira etiqueta do Loki e continua também no texto do log (`autoKubernetesLabels: true`). Com muitos labels, isso repete dado em toda linha e multiplica os streams. Para escolher campo a campo:

```yaml
fluent-bit:
  lokiOutput:
    autoKubernetesLabels: false
    recordLabels:         # etiqueta: campo do log. O campo sai do texto
      app: $kubernetes['labels']['app']
      app_kubernetes_io_name: $kubernetes['labels']['app.kubernetes.io/name']
      method: $label_method
    removeKeys:           # campos que saem do texto
      - $kubernetes['docker_id']
      - $kubernetes['annotations']['checksum/config']
    extraFilters: |       # outros blocos [FILTER], depois dos filtros do chart
      [FILTER]
          Name modify
          Match kube.*
          Copy method label_method
```

- `namespace` e `container` são sempre etiquetas. O campo que não está em nenhuma das listas fica só no texto.
- **Etiqueta e texto ao mesmo tempo:** copie o campo com um filtro `modify` e use a cópia na etiqueta, como o `method` acima. O original fica no texto.
- **`service_name`:** o Loki o cria a partir de etiquetas como `app` e `app_kubernetes_io_name`. Sem nenhuma delas, ele usa o nome do container.
- **Campo que não existe no log:** a etiqueta não é criada, e a linha segue normal.
- Só vale para os logs novos. Os `recordLabels` e o `removeKeys` não se aplicam ao log do kubelet.

### Fila em disco do fluent-bit

Enquanto o Loki não aceita os logs (fora do ar ou acima do limite de entrada), o fluent-bit guarda os lotes em `/var/log/flb-storage/`, no disco do nó, e tenta de novo a cada 60 segundos no máximo, sem limite de tentativas. A fila sobrevive ao reinício do pod. O teto é `lokiOutput.queueSize`, por nó: quando enche, o lote mais antigo é descartado e conta em `fluentbit_output_dropped_records_total`. Dimensione pelo volume de log do nó e pelo tempo que o Loki pode ficar fora.

### Istio

Desligado por padrão (`istio.enabled: false`): sem o Istio no cluster, o CRD `Sidecar` não existe e o deploy falharia. Com o Istio e os pods do Loki com sidecar, ligue:

```yaml
istio:
  enabled: true
  writeSidecar:
    inboundIdleTimeout: 110s    # padrão do chart
    egress:                     # obrigatório: o mesmo do Sidecar default do namespace
      - hosts: ["./*"]
    outboundTrafficPolicy:      # também o mesmo do Sidecar default do namespace
      mode: REGISTRY_ONLY
```

- **O que cria:** um `Sidecar` (`<release>-loki-write`) só para os pods do `loki-write`, com `inboundConnectionPool.http.idleTimeout`.
- **Por quê:** o Envoy mantém aberta por 1 hora a conexão parada até o Loki, e o Loki a fecha em 2 minutos (`server.http_server_idle_timeout`). O envio que pega uma conexão já fechada volta 503 com a flag `UC`. Com 110s, o Envoy fecha antes. Se mudar o `http_server_idle_timeout` do Loki, o `inboundIdleTimeout` fica abaixo dele.
- **Por que no Sidecar:** o fluent-bit, sem sidecar, chega direto na entrada do sidecar do `loki-write`. A DestinationRule só muda a saída de quem chama com sidecar, e não alcança essa entrada.
- **`egress`:** este Sidecar substitui o Sidecar default do namespace nos pods do `loki-write`. Repita nele o `egress` e o `outboundTrafficPolicy` do default. Sem `egress`, o render falha.

### Atualizando da 0.5 para a 0.6

Nada muda sem `istio.enabled: true`.

### Atualizando da 0.4 para a 0.5

Nada muda sem as opções novas do `lokiOutput` (`autoKubernetesLabels`, `recordLabels`, `removeKeys` e `extraFilters`). Quem tem `config.filters` ou `config.outputs` copiado no values não recebe essas opções: apague a cópia.

### Atualizando da 0.3 para a 0.4

- **IRSA:** a anotação de exemplo saiu da ServiceAccount. Quem usa IRSA informa a sua em `loki.serviceAccount.annotations`; com EKS Pod Identity, não há o que informar.
- **`config.outputs` copiado no values:** o bloco copiado continua com o `Retry_Limit` antigo e sem teto de disco. Troque pelo `lokiOutput`.
- **`config.filters` copiado no values:** tire o filtro que chama `all_kube_custom.lua`. O script não existe mais, e o fluent-bit não sobe sem ele.
- **`config.service` copiado no values:** acrescente `storage.path`, sem ele a fila em disco não funciona.
- **Memória:** `write` e `read` passam a ter request de 768Mi e limite de 2Gi.

### S3 Buckets
O Loki precisa de 2 buckets: chunks e ruler

```shell
aws s3api create-bucket --bucket  <YOUR CHUNK BUCKET NAME e.g. `loki-aws-dev-chunks`> --region <S3 region your account is on, e.g. `eu-west-2`> --create-bucket-configuration LocationConstraint=<S3 region your account is on, e.g. `eu-west-2`> \
aws s3api create-bucket --bucket  <YOUR RULER BUCKET NAME e.g. `loki-aws-dev-ruler`> --region <S3 REGION your account is on, e.g. `eu-west-2`> --create-bucket-configuration LocationConstraint=<S3 REGION your account is on, e.g. `eu-west-2`>
```

```yaml
loki:
  loki:
    storage_config:
      aws:
        region: <S3 BUCKET REGION> # for example, eu-west-2
        bucketnames: <CHUNK BUCKET NAME> # Your actual S3 bucket name, for example, loki-aws-dev-chunks
  ruler:
    enable_api: true
    storage:
      type: s3
      s3:
        region: <S3 BUCKET REGION> # for example, eu-west-2
        bucketnames: <RULER BUCKET NAME> # Your actual S3 bucket name, for example, loki-aws-dev-ruler
  storage:
    bucketNames:
      chunks: "<CHUNK BUCKET NAME>" # Your actual S3 bucket name (loki-aws-dev-chunks)
      ruler: "<RULER BUCKET NAME>" # Your actual S3 bucket name (loki-aws-dev-ruler)
    s3:
      region: <S3 BUCKET REGION> # for example, eu-west-2
```

### IAM Policy e Role

Criar uma policy: LokiS3AccessPolicy

Incluir essas permissões: 
```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Sid": "LokiStorage",
            "Effect": "Allow",
            "Action": [
                "s3:ListBucket",
                "s3:PutObject",
                "s3:GetObject",
                "s3:DeleteObject"
            ],
            "Resource": [
                "arn:aws:s3:::< CHUNK BUCKET NAME >",
                "arn:aws:s3:::< CHUNK BUCKET NAME >/*",
                "arn:aws:s3:::< RULER BUCKET NAME >",
                "arn:aws:s3:::< RULER BUCKET NAME >/*"
            ]
        }
    ]
}
```

Loki precisa de uma IAM role: LokiServiceAccountRole

Incluir essa configuração:

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Principal": {
                "Federated": "arn:aws:iam::< ACCOUNT ID >:oidc-provider/oidc.eks.<INSERT REGION>.amazonaws.com/id/< OIDC ID >"
            },
            "Action": "sts:AssumeRoleWithWebIdentity",
            "Condition": {
                "StringEquals": {
                    "oidc.eks.<INSERT REGION>.amazonaws.com/id/< OIDC ID >:sub": "system:serviceaccount:<namespace>:loki",
                    "oidc.eks.<INSERT REGION>.amazonaws.com/id/< OIDC ID >:aud": "sts.amazonaws.com"
                }
            }
        }
    ]
}
```

Vinclular no EKS serviceAccount
```yaml
 serviceAccount:
    create: true
    annotations:
      "eks.amazonaws.com/role-arn": "arn:aws:iam::<Account ID>:role/LokiServiceAccountRole"
```



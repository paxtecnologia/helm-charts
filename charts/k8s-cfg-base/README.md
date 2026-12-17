# k8s-cfg-base

Configuração base de um cluster Kubernetes: cria, a partir do values, os recursos que outros charts e aplicações usam.

## O que o chart cria

| Chave do values | Recurso | Precisa de |
|---|---|---|
| [`namespaces`](#namespaces) | Namespace | |
| [`denyWorkloads`](#namespaces-sem-workloads-denyworkloads) | ValidatingAdmissionPolicy | Kubernetes 1.30 |
| `configMaps.planData` | ConfigMap, o mesmo em cada namespace da lista | |
| `secrets.opaque`, `secrets.dockerconfigjson` | Secret, o mesmo em cada namespace da lista. O dado fica em texto no values: não versione segredo de verdade | |
| [`storageClasses`](#storageclasses) | StorageClass | driver CSI |
| `pvs`, `pvcs` | PersistentVolume e PersistentVolumeClaim | |
| [`securityGroupPolicies`](#security-groups-for-pods-securitygrouppolicies) | SecurityGroupPolicy | VPC CNI da AWS |
| [`istio.egress`](#saída-dos-namespaces-istioegress) | ServiceEntry, Sidecar e Telemetry | Istio |
| [`istio.authorizationPolicies`](#regras-de-acesso-istioauthorizationpolicies) | AuthorizationPolicy | Istio |
| [`calicoPolicy`](#policies-do-calico-calicopolicy) | policies de rede | Calico |
| `opentelemetry.instrumentation` | Instrumentation | OpenTelemetry Operator |

Todos os campos estão comentados no `values.yaml`, e há exemplos prontos em `.dev/`.

## Atualizar de versão

- **2.1.1:** README: o release novo também assume os recursos com `keep: true`.
- **2.1.0:** `keep` (padrão `false`).
- **2.0.0 (incompatível):** `istio.serviceEntries`, `istio.sidecars` e `istio.telemetries` viraram `istio.egress`. As chaves antigas são **ignoradas sem erro**: troque o values junto com a versão, senão o `helm upgrade` apaga esses recursos do cluster.
- **1.6.0:** a policy que proíbe workloads em `default` e `kube-public` passou a vir ligada.
- **1.0.0 (incompatível)** com as anteriores.

## Namespaces

`namespaces` cria os namespaces com as labels e annotations de cada um. Todos saem com `helm.sh/resource-policy: keep`: `helm uninstall`, ou tirar o namespace do values, **não** apaga o namespace nem o que está dentro dele.

Para assumir um namespace que já existe, use `--take-ownership` uma vez no `helm upgrade --install` (Helm 3.17 ou mais novo).

## Passar recursos para outro release (`keep`)

O Helm apaga o recurso que sai do values de um release, mesmo que outro release já tenha assumido o recurso com `--take-ownership`. Ele não confere de quem é o recurso. Com `keep: true` (padrão `false`), todos os recursos do release saem com `helm.sh/resource-policy: keep`, e o Helm pula o recurso em vez de apagar.

O Helm lê o `keep` no objeto do cluster, não no manifesto guardado do release antigo. Por isso o release novo também assume os recursos com `keep: true`: sem ele, o deploy do release novo tira a annotation do objeto, e o release antigo apaga o recurso.

1. Deploy do release antigo com `keep: true`.
2. Deploy do release novo com os recursos, `keep: true` e `--take-ownership`.
3. Deploy do release antigo sem os recursos: o Helm não os apaga.
4. Deploy dos dois releases com `keep: false`.

## Namespaces sem workloads (`denyWorkloads`)

Nos namespaces listados, a API recusa criar ou alterar Pod, Deployment, StatefulSet, DaemonSet, ReplicaSet, Job e CronJob. Apagar continua permitido.

Já vem ligado para `default` e `kube-public` (CIS Kubernetes Benchmark 5.7.4). Para desligar:

```yaml
denyWorkloads:
  deny-workloads-in-default-namespaces: null
```

## StorageClasses

Uma StorageClass por chave. `provisioner` é obrigatório, e os `parameters` dependem dele. `parameters`, `provisioner` e `reclaimPolicy` são imutáveis: mudar um deles numa StorageClass que já existe faz o `helm upgrade` falhar.

## Security Groups for Pods (`securityGroupPolicies`)

Formato: `securityGroupPolicies.<nome>.<namespace>`, com `podSelector` (ou `serviceAccountSelector`) e `groupIds`. O mesmo nome pode dar security groups diferentes em cada namespace.

- Precisa da VPC CNI com `ENABLE_POD_ENI=true`.
- O security group do pod **substitui** o do node: inclua também o do cluster em `groupIds`, senão o pod perde DNS, probes e o mesh.
- Só vale para pods criados depois da policy: reinicie os Deployments.
- Há um limite de pods com security group próprio por node, que depende do tipo de instância.

## Istio

### Saída dos namespaces (`istio.egress`)

Um bloco por dono (ferramenta, aplicação ou destino compartilhado), com tudo o que ele usa para sair do cluster:

```yaml
istio:
  egress:
    my-tool:                               # bloco
      namespaces: [my-tool]
      accessLog: true
      sidecar:
        - ./*
      serviceEntries:
        my-database:                       # nome do ServiceEntry
          hosts: [db.example.internal]
          ports: [{number: 5432, protocol: TCP}]
    company-domains:                       # destino de vários namespaces
      namespaces: [my-tool, my-app]
      serviceEntries:
        default:                           # o ServiceEntry leva o nome do bloco
          hosts: [example.com, "*.example.com"]
          ports: [{number: 443, protocol: TLS}]
```

Além de `namespaces`, o bloco tem uma ou mais destas partes:

| Parte | Cria em cada namespace |
|---|---|
| `serviceEntries` | um `ServiceEntry` por chave: registra o destino |
| `sidecar` | o `Sidecar` `default`, sempre `REGISTRY_ONLY`: os pods só saem para os itens da lista (`<namespace>/<host>`) |
| `accessLog: true` | o `Telemetry` `egress-access-log`: log das conexões de saída, com o que foi bloqueado (`BlackHoleCluster`) |

Campos de um `serviceEntries`:

| Campo | Padrão | Observação |
|---|---|---|
| `hosts` | obrigatório | `*.example.com` não cobre `example.com`: ponha os dois |
| `ports` | obrigatório | `protocol` padrão `TLS`; `endNumber` cria uma faixa de portas |
| `addresses` | | IP ou CIDR, para destino sem nome |
| `resolution` | `NONE` com curinga ou `addresses`; senão, `DNS` | |
| `location` | `MESH_EXTERNAL` | |
| `exportTo` | `["."]` | só o próprio namespace |

Como funciona:

- **Registrar não bloqueia:** sem `sidecar`, o que não está registrado continua saindo (mesh em `ALLOW_ANY`). Antes de ligar, registre tudo o que o namespace usa fora do cluster, inclusive bancos.
- **A rede também precisa permitir:** o Istio decide pelo nome; Calico e security group, pelo IP e pela porta.
- **Sidecar com `workloadSelector`** (ex.: o do `workload-generic`) vale no lugar do `default` para os pods que seleciona.
- **Um bloco, um arquivo de values:** se a mesma chave aparecer em dois arquivos, as listas do último substituem as do primeiro.

O render falha, dizendo onde está o erro, se houver campo desconhecido, lista vazia, porta repetida, recurso repetido, o mesmo host duas vezes no namespace ou `sidecar` em dois blocos para o mesmo namespace.

### Regras de acesso (`istio.authorizationPolicies`)

Formato: `istio.authorizationPolicies.<nome>.<namespace>`, com o `spec` da `AuthorizationPolicy` do jeito que está no values.

- **Onde vale:** no namespace inteiro; com `selector`, em alguns pods; com `targetRefs`, num Gateway (a policy fica no namespace dele).
- **Num Gateway,** o caminho comparado é o original, antes de qualquer reescrita da rota.
- **Declare sempre `ports` na `operation`:** sem porta, um `DENY` que só tem atributos HTTP também nega todo o tráfego TCP puro.

## Policies do Calico (`calicoPolicy`)

- **`calicoPolicy.v3.policyList`** (use este): uma policy `projectcalico.org/v3` por item, com o `spec` do jeito que está no values. Precisa do API server do Calico.
  - `global: true` gera `GlobalNetworkPolicy`; sem ele, `NetworkPolicy` no `namespace` do item (padrão: o do release).
  - `staged: true` só registra o que seria bloqueado.
- **`calicoPolicy.policies`** (modelo antigo, mantido): uma regra simples por policy, em `crd.projectcalico.org/v1`.

## Desenvolver

Renderizar com todos os exemplos:

```shell
helm template -n batata --values ./values.yaml $(find .dev -type f | sed 's/^/--values /' | tr '\n' ' ') default .
```

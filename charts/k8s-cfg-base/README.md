# k8s-cfg-base

Versão 1.0.0 é incompativel com as anteriores

Versão 2.0.0 é incompativel com as anteriores: `istio.serviceEntries`, `istio.sidecars` e `istio.telemetries` deixaram de
existir e são **ignorados sem erro**; o conteúdo deles vai para `istio.egress`. Troque o values junto com a versão, senão
o `helm upgrade` apaga esses recursos do cluster.

## Como testar para desenvolver

```shell
helm template -n batata --values ./values.yaml $(find .dev -type f | sed 's/^/--values /' | tr '\n' ' ') default .
```
## Namespaces

`namespaces` cria as namespaces e as labels delas (ex.: labels usadas pelas policies de rede).
Toda namespace sai com `helm.sh/resource-policy: keep`: `helm uninstall`, ou tirar a namespace
do values, **não** apaga a namespace nem o que está dentro dela; ela só deixa de ser gerenciada.

Namespace que já existe no cluster: o Helm só assume com `--take-ownership` (Helm >= 3.17)
no `helm upgrade --install`, uma vez.

## Namespaces sem workloads (`denyWorkloads`, 1.5.0)

`denyWorkloads` cria uma `ValidatingAdmissionPolicy` e o binding dela por chave (nativo, Kubernetes >= 1.30). Nas
`namespaces` listadas, a API recusa CREATE e UPDATE de Pod, Deployment, StatefulSet, DaemonSet, ReplicaSet, Job e
CronJob, com a mensagem de `message`. Apagar continua permitido. Uso típico: `default` e `kube-public`, que não devem
rodar nada (CIS Kubernetes Benchmark 5.7.4). O padrão do `values.yaml` é o exemplo.

**Padrão a partir da 1.6.0:** a policy `deny-workloads-in-default-namespaces` (`default` e `kube-public`) vem ligada no
`values.yaml` do chart. Para desligar num cluster: `denyWorkloads.deny-workloads-in-default-namespaces: null`.

## StorageClasses

`storageClasses` cria StorageClasses (recurso de cluster), uma por chave. `provisioner` é obrigatório;
os `parameters` dependem do provisioner e são renderizados como string. Os campos de uma StorageClass
(exceto labels/annotations) são imutáveis: mudar `parameters`, `provisioner` ou `reclaimPolicy` de
uma que já existe faz o `helm upgrade` falhar.

## Security Groups for Pods (`securityGroupPolicies`)

`securityGroupPolicies` cria um `SecurityGroupPolicy` (`vpcresources.k8s.aws/v1beta1`) por namespace de cada chave:
`securityGroupPolicies.<nome>.<namespace>` com `podSelector` (ou `serviceAccountSelector`) e `groupIds`. O mesmo nome
em namespaces diferentes pode entregar security groups diferentes para o mesmo label de pod.

- Precisa da VPC CNI com `ENABLE_POD_ENI=true` (CRD `securitygrouppolicies.vpcresources.k8s.aws`).
- O security group do pod substitui o do node: inclua também o security group do cluster em `groupIds`,
  senão o pod perde DNS, probes e o mesh.
- Só pods criados depois da policy recebem os security groups: reinicie os Deployments.
- Há limite de pods com ENI de branch por node (depende do tipo de instância).

Exemplo em `.dev/securityGroupPolicies/securityGroupPolicies.yaml`.

## Istio (`istio.egress` e `istio.authorizationPolicies`)

### Saída dos namespaces (`istio.egress`, 2.0.0)

Um bloco por dono (a ferramenta, a aplicação ou o destino compartilhado), com tudo o que ele usa para sair:
`istio.egress.<bloco>`, com a lista `namespaces` e uma ou mais destas partes:

- **`serviceEntries`** cria um `ServiceEntry` (`networking.istio.io/v1`) por chave em cada namespace. O nome do recurso é
  a chave; com a chave `default`, é o nome do bloco. `hosts` aceita curinga (`*.example.com` não cobre `example.com`,
  ponha os dois). `ports` tem protocolo padrão `TLS` (para HTTP, `HTTP`) e aceita faixa com `endNumber`. `exportTo` padrão
  `["."]`. `resolution` padrão `NONE` quando há curinga ou `addresses` e `DNS` nos outros casos. Com curinga, o Envoy
  reconhece o destino pelo SNI (TLS) ou pelo `Host` (HTTP).
- **`sidecar`** cria o `Sidecar` `default` do namespace, sempre `REGISTRY_ONLY`: os pods só saem para os itens da lista
  (`<namespace>/<host>`). Um `Sidecar` com `workloadSelector` (ex.: o do `workload-generic`) vale no lugar dele para os
  pods que seleciona.
- **`accessLog: true`** cria o `Telemetry` `egress-access-log` (`telemetry.istio.io/v1`): access log do Envoy só da saída,
  para ver os destinos e o que o `REGISTRY_ONLY` bloqueia (`BlackHoleCluster`).

O que é de um namespace só fica no bloco do dono; o que é de vários fica em um bloco próprio, com todos na lista
`namespaces`. Um bloco fica em um arquivo de values só: em dois, as listas do último substituem as do primeiro.

O render falha com campo desconhecido, lista vazia, porta repetida, recurso repetido, o mesmo host duas vezes no namespace
(o istiod rejeita a cópia) ou `sidecar` em dois blocos para o mesmo namespace.

O `ServiceEntry` sozinho não bloqueia nada: com o mesh em `ALLOW_ANY`, o que não está registrado continua saindo. Quem
restringe é o `Sidecar` com `REGISTRY_ONLY`; antes de ligar, registre tudo o que o namespace usa fora do cluster
(inclusive bancos por TCP). A saída de rede (Calico, security group) continua precisando estar liberada: o Istio
decide pelo nome, a rede pelo IP e porta. Precisa do Istio (CRDs `networking.istio.io`) e do sidecar nos pods.

### Regras de acesso (`istio.authorizationPolicies`)

Por namespace, no mesmo formato do `securityGroupPolicies`: `istio.authorizationPolicies.<nome>.<namespace>`.

- **`istio.authorizationPolicies`** (1.8.0) cria uma `AuthorizationPolicy` (`security.istio.io/v1`) com o `spec` do
  jeito que está no values. Sem `selector` nem `targetRefs` vale para o namespace inteiro; com `targetRefs` para um
  `Gateway` (Gateway API), tem que ficar no namespace do Gateway e vale para o tráfego que entra por ele, com o path
  ainda sem reescrita. Uso típico: negar (`DENY`) caminhos administrativos quando o `Host` é o nome público.
  **Declare sempre `ports`** na `operation` (a porta do listener do Gateway, ou a da aplicação no pod): sem porta, um
  `DENY` só com atributos HTTP também nega todo o tráfego TCP puro no escopo, e o `helm upgrade` mostra o warning do
  Istio.

Exemplo em `.dev/istio/istio.yaml`.

## Policies do Calico (`calicoPolicy`)

Dois modelos, que convivem:

- **`calicoPolicy.policies`** (modelo antigo, sem mudança): uma regra simples por policy, `crd.projectcalico.org/v1`.
- **`calicoPolicy.v3.policyList`** (1.2.0): uma policy do Calico `projectcalico.org/v3` por item, com o `spec` do jeito que está no values (portas, `nets`, `services`, entrada e saída, qualquer regra).
  - `global: true` gera `GlobalNetworkPolicy` (sem namespace); sem ele, `NetworkPolicy` no `namespace` do item (padrão: namespace do release).
  - `staged: true` gera a versão `Staged…`: só aparece nos flow logs, não bloqueia.
  - `labels` e `annotations` opcionais.

Precisa da API `projectcalico.org/v3` (API server do Calico). Exemplos em `.dev/calicoPolicy/policyList.yaml`.


# k8s-cfg-base

Versão 1.0.0 é incompativel com as anteriores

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

## Istio (`istio.serviceEntries`, `istio.sidecars`, `istio.telemetries` e `istio.authorizationPolicies`)

Todos por namespace, no mesmo formato do `securityGroupPolicies`: `istio.<tipo>.<nome>.<namespace>`.

- **`istio.serviceEntries`** cria um `ServiceEntry` (`networking.istio.io/v1`): `hosts` (aceita curinga; `*.example.com`
  não cobre `example.com`, ponha os dois), `ports` (protocolo padrão `TLS`; para HTTP, `HTTP`), `exportTo` padrão `["."]`.
  `resolution` padrão `NONE` quando algum host tem curinga (o Istio não aceita `DNS` com curinga) e `DNS` nos outros casos.
  Com curinga, o Envoy reconhece o destino pelo SNI (TLS) ou pelo `Host` (HTTP).
- **`istio.sidecars`** cria um `Sidecar`: `outboundTrafficPolicy` padrão `REGISTRY_ONLY` e `egressHosts` padrão `*/*`
  (Services do cluster e `ServiceEntry` exportados para o namespace). Sem `workloadSelector` vale para o namespace
  inteiro (o Istio aceita só um desses por namespace); um `Sidecar` com `workloadSelector` vale no lugar dele para os
  pods que seleciona.
- **`istio.telemetries`** (1.7.0) cria um `Telemetry` (`telemetry.istio.io/v1`) com o `spec` do jeito que está no
  values. Uso típico: access log do Envoy só da saída (`match.mode: CLIENT`) de um namespace, para levantar os
  destinos antes de ligar o `REGISTRY_ONLY` e para ver o que ele bloqueia (`BlackHoleCluster`) depois.
- **`istio.authorizationPolicies`** (1.8.0) cria uma `AuthorizationPolicy` (`security.istio.io/v1`) com o `spec` do
  jeito que está no values. Sem `selector` nem `targetRefs` vale para o namespace inteiro; com `targetRefs` para um
  `Gateway` (Gateway API), tem que ficar no namespace do Gateway e vale para o tráfego que entra por ele, com o path
  ainda sem reescrita. Uso típico: negar (`DENY`) caminhos administrativos quando o `Host` é o nome público.
  **Declare sempre `ports`** na `operation` (a porta do listener do Gateway, ou a da aplicação no pod): sem porta, um
  `DENY` só com atributos HTTP também nega todo o tráfego TCP puro no escopo, e o `helm upgrade` mostra o warning do
  Istio. Exemplo em `.dev/istio/istio.yaml`.

O `ServiceEntry` sozinho não bloqueia nada: com o mesh em `ALLOW_ANY`, o que não está registrado continua saindo. Quem
restringe é o `Sidecar` com `REGISTRY_ONLY`; antes de ligar, registre tudo o que o namespace usa fora do cluster
(inclusive bancos por TCP). A saída de rede (Calico, security group) continua precisando estar liberada: o Istio
decide pelo nome, a rede pelo IP e porta. Precisa do Istio (CRDs `networking.istio.io`) e do sidecar nos pods.

Exemplo em `.dev/istio/istio.yaml`.

## Policies do Calico (`calicoPolicy`)

Dois modelos, que convivem:

- **`calicoPolicy.policies`** (modelo antigo, sem mudança): uma regra simples por policy, `crd.projectcalico.org/v1`.
- **`calicoPolicy.v3.policyList`** (1.2.0): uma policy do Calico `projectcalico.org/v3` por item, com o `spec` do jeito que está no values (portas, `nets`, `services`, entrada e saída, qualquer regra).
  - `global: true` gera `GlobalNetworkPolicy` (sem namespace); sem ele, `NetworkPolicy` no `namespace` do item (padrão: namespace do release).
  - `staged: true` gera a versão `Staged…`: só aparece nos flow logs, não bloqueia.
  - `labels` e `annotations` opcionais.

Precisa da API `projectcalico.org/v3` (API server do Calico). Exemplos em `.dev/calicoPolicy/policyList.yaml`.


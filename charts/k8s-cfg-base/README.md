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

## Policies do Calico (`calicoPolicy`)

Dois modelos, que convivem:

- **`calicoPolicy.policies`** (modelo antigo, sem mudança): uma regra simples por policy, `crd.projectcalico.org/v1`.
- **`calicoPolicy.v3.policyList`** (1.2.0): uma policy do Calico `projectcalico.org/v3` por item, com o `spec` do jeito que está no values (portas, `nets`, `services`, entrada e saída, qualquer regra).
  - `global: true` gera `GlobalNetworkPolicy` (sem namespace); sem ele, `NetworkPolicy` no `namespace` do item (padrão: namespace do release).
  - `staged: true` gera a versão `Staged…`: só aparece nos flow logs, não bloqueia.
  - `labels` e `annotations` opcionais.

Precisa da API `projectcalico.org/v3` (API server do Calico). Exemplos em `.dev/calicoPolicy/policyList.yaml`.


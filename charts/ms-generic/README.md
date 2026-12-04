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
- senão, `projectcalico.org/v3` (Calico com CRDs nativas v3, ex.: `fiorde-general`).

Sem cluster (`helm template` sem `--kube-context`/`--api-versions`), usa `crd.projectcalico.org/v1`. Para forçar, defina `calicoPolicy.apiVersion`.

- `calicoPolicy.ingress`: entrada vinda dos namespaces com o label `calico.policy/<name>.<namespace>: allow-ingress`.
- `calicoPolicy.egress`: no `projectcalico.org/v3`, saída para os namespaces com o label `calico.policy/<name>.<namespace>: allow-egress`. No `crd.projectcalico.org/v1` a regra continua como era (`source` numa regra de egress, que é o próprio pod), para não mudar o comportamento dos clusters existentes.

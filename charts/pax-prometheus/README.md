## Como testar para desenvolver

```shell
helm template -n batata --values ./values.yaml $(find .dev -type f | sed 's/^/--values /' | tr '\n' ' ') default .
```
## Network policies (0.8.0+)

Para clusters com bloqueio geral do Calico. Desligado por padrão (`networkPolicy.enabled: false`).

As regras são **fixas** (`templates/networkPolicies`): cada uma seleciona só pods deste chart, sempre no namespace do release, com portas fixas. O values só traz o que muda entre instalações de EKS, e é validado (CIDR IPv4, nome de namespace, porta). Não há `spec` livre: o chart não serve para liberar tráfego de outras aplicações nem de outros namespaces.

| Policy | Pods | Fluxo |
|---|---|---|
| `<fullname>-kube-api` | todos do namespace | saída → API do Kubernetes (Service `default/kubernetes`) |
| `<fullname>-hooks-kube-api` | todos do namespace | igual à `kube-api`, mas como hook do Helm (0.8.1): existe só enquanto os hooks rodam (o Job `admission-create` roda antes dos recursos do release) e é apagada quando eles terminam |
| `<fullname>-internal` | todos do namespace | entrada e saída entre os pods do namespace |
| `<fullname>-prometheus-scrape` | Prometheus | saída → qualquer pod do cluster; nós (`clusterNets`) nas portas 10250 (kubelet) e 10249 (kube-proxy) |
| `<fullname>-operator-webhook` | operator | entrada ← control plane (`controlPlaneNets`, sem ele `clusterNets`), 10250 |
| `<fullname>-prometheus-adapter` | prometheus-adapter | entrada ← control plane (`controlPlaneNets`, sem ele `clusterNets`), 6443 |
| `<fullname>-metrics-server` | metrics-server | entrada ← control plane (`controlPlaneNets`, sem ele `clusterNets`) e saída → kubelet (`clusterNets`), 10250 |
| `<fullname>-prometheus-api-proxy` | Prometheus | entrada ← control plane (`controlPlaneNets`), 9090: proxy da API (`kubectl get --raw .../proxy`, métricas do Lens); só existe com `controlPlaneNets` (0.11.0) |
| `<fullname>-grafana-ingress` | Grafana | entrada ← namespaces de `grafanaIngressFrom`, 3000 |
| `<fullname>-prometheus-ingress` | Prometheus | entrada ← namespaces com o label `calico.policy/<service>.<namespace>: allow-ingress`, 9090 (0.9.0) |
| `<fullname>-alertmanager-egress` | Alertmanager | saída → `alertmanagerEgress.nets` / `.ports` |
| `<fullname>-grafana-egress` | Grafana | saída → `grafanaEgress.nets` / `.ports` |

Parâmetros: `clusterNets` (obrigatório: subnets dos nós), `controlPlaneNets` (0.11.0), `grafanaIngressFrom`, `alertmanagerEgress`, `grafanaEgress`. Exemplo em `.dev/networkPolicy/networkPolicy.yaml`.

**Acesso ao Prometheus por label (0.9.0):** quem consome as métricas (ex.: Kiali) ganha acesso pondo no **próprio namespace** o label `calico.policy/<service>.<namespace>: allow-ingress`, em que `<service>` é o Service do Prometheus (`<fullname>-prometheus`, do kube-prometheus-stack) e `<namespace>` é o namespace do release. Ex.: release `infra` no `l4-mntg-prometheus` → `calico.policy/infra-stk-prometheus.l4-mntg-prometheus: allow-ingress`. O nome é calculado pelo chart, sem parâmetro; a regra existe sempre que `networkPolicy.enabled: true` e só abre os pods do Prometheus na 9090. Se a parte depois da `/` passar de 63 caracteres (limite do Kubernetes), o template falha.

**Control plane (`controlPlaneNets`, 0.11.0):** no EKS com a VPC CNI, os pods pegam IP nas mesmas subnets dos nós; uma regra com origem em `clusterNets` aceita qualquer pod. Com as ENIs do control plane em subnets só delas (subnets do cluster no EKS), `controlPlaneNets` recebe essas subnets: as regras do control plane passam a aceitar só ele, e o proxy da API até o Prometheus (9090) é liberado. Sem `controlPlaneNets`, o comportamento é o das versões anteriores e o proxy fica fechado.

Fora deste chart: o DNS e a **entrada** nos namespaces dos alvos de coleta do Prometheus são regras do cluster inteiro.

## Lens

**Tipo no Lens: `Prometheus Operator`.** O Lens acha o Prometheus sozinho pelo Service `prometheus-operated` (label `operated-prometheus=true`). O tipo `Helm` não funciona com este chart: o Lens procura um Service com os labels `app=prometheus,component=server,heritage=Helm`, que não existe aqui, mesmo com o endereço preenchido.

Se o Prometheus for recriado junto com outros pods (troca de node, por exemplo), o Lens pode ficar sem CPU e memória usadas (`found duplicate series`) até esse momento sair do período do gráfico; depois volta sozinho.

**Nome do node nas métricas do node-exporter (0.11.3):** labels `node` e `kubernetes_node`.

**Reinício só do Prometheus (0.11.2):** O Lens descobre o node de cada métrica do node-exporter cruzando com o `kube_pod_info` por `namespace` e `pod`. Quando o pod do próprio Prometheus reinicia, o registro antigo dele no `kube_pod_info` não é encerrado (o Prometheus estava fora do ar) e convive alguns minutos com o novo; os dois só diferem em `uid` e `pod_ip`, e as consultas do Lens falham com `found duplicate series` enquanto esse momento estiver no período do gráfico ([lens#4962](https://github.com/lensapp/lens/issues/4962)). O ServiceMonitor do kube-state-metrics limpa `uid` e `pod_ip` do `kube_pod_info` **só** dos pods do StatefulSet `prometheus-<fullname>-prometheus`: o novo registro fica igual ao antigo e não há duplicata. Os demais pods mantêm os dois campos.

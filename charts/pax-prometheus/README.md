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
| `<fullname>-operator-webhook` | operator | entrada ← control plane (`clusterNets`), 10250 |
| `<fullname>-prometheus-adapter` | prometheus-adapter | entrada ← control plane (`clusterNets`), 6443 |
| `<fullname>-metrics-server` | metrics-server | entrada ← control plane e saída → kubelet (`clusterNets`), 10250 |
| `<fullname>-grafana-ingress` | Grafana | entrada ← namespaces de `grafanaIngressFrom`, 3000 |
| `<fullname>-prometheus-ingress` | Prometheus | entrada ← namespaces com o label `calico.policy/<service>.<namespace>: allow-ingress`, 9090 (0.9.0) |
| `<fullname>-alertmanager-egress` | Alertmanager | saída → `alertmanagerEgress.nets` / `.ports` |
| `<fullname>-grafana-egress` | Grafana | saída → `grafanaEgress.nets` / `.ports` |

Parâmetros: `clusterNets` (obrigatório: subnets dos nós e das ENIs do control plane do EKS), `grafanaIngressFrom`, `alertmanagerEgress`, `grafanaEgress`. Exemplo em `.dev/networkPolicy/networkPolicy.yaml`.

**Acesso ao Prometheus por label (0.9.0):** quem consome as métricas (ex.: Kiali) ganha acesso pondo no **próprio namespace** o label `calico.policy/<service>.<namespace>: allow-ingress`, em que `<service>` é o Service do Prometheus (`<fullname>-prometheus`, do kube-prometheus-stack) e `<namespace>` é o namespace do release. Ex.: release `infra` no `l4-mntg-prometheus` → `calico.policy/infra-stk-prometheus.l4-mntg-prometheus: allow-ingress`. O nome é calculado pelo chart, sem parâmetro; a regra existe sempre que `networkPolicy.enabled: true` e só abre os pods do Prometheus na 9090. Se a parte depois da `/` passar de 63 caracteres (limite do Kubernetes), o template falha.

Fora deste chart: o DNS e a **entrada** nos namespaces dos alvos de coleta do Prometheus são regras do cluster inteiro.

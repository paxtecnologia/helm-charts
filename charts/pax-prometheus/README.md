## Como testar para desenvolver

```shell
helm template -n batata --values ./values.yaml $(find .dev -type f | sed 's/^/--values /' | tr '\n' ' ') default .
```
## Network policies (0.8.0)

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
| `<fullname>-alertmanager-egress` | Alertmanager | saída → `alertmanagerEgress.nets` / `.ports` |
| `<fullname>-grafana-egress` | Grafana | saída → `grafanaEgress.nets` / `.ports` |

Parâmetros: `clusterNets` (obrigatório: subnets dos nós e das ENIs do control plane do EKS), `grafanaIngressFrom`, `alertmanagerEgress`, `grafanaEgress`. Exemplo em `.dev/networkPolicy/networkPolicy.yaml`.

Fora deste chart: o DNS e a **entrada** nos namespaces dos alvos de coleta do Prometheus são regras do cluster inteiro.

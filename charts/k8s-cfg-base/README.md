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

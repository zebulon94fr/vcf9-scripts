# vcf9-scripts

Scripts d'automatisation pour VMware Cloud Foundation 9.x.

| Script | Description |
|---|---|
| [`deploy-cloud-proxy.sh`](deploy-cloud-proxy.sh) | Déploie un cloud proxy (collecteur VCF Operations) via les API Fleet Lifecycle (VCF 9.1.x) : token, validation, `PATCH` du composant OPS et suivi de la tâche. |

## deploy-cloud-proxy.sh

Prérequis : `curl`, `jq`, enregistrements DNS A et PTR pour le cloud proxy, DNS et NTP corrects, accès 443 vers le Fleet lifecycle et VCF Operations.

Adapter les variables en tête de script, puis lancer `./deploy-cloud-proxy.sh`. Le script demande trois mots de passe : `admin@vsp.local`, le mot de passe root/admin du nouveau cloud proxy, et le mot de passe admin de VCF Operations.

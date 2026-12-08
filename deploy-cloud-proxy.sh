#!/usr/bin/env bash
# Déploiement d'un Cloud Proxy (VCF Operations collector) via les API Fleet Lifecycle (VCF 9.1.x)
# Prérequis : curl, jq, enregistrements DNS A + PTR pour le cloud proxy, accès 443 vers le Fleet lifecycle.
set -euo pipefail

### --- Variables à adapter ---------------------------------------------------
FLEET_FQDN="flt-fc01.rainpole.io"        # Build > Lifecycle > VCF Management > Components > "Fleet lifecycle"
FLEET_USER="admin@vsp.local"
read -rsp "Mot de passe ${FLEET_USER}: " FLEET_PASS; echo

CP_FQDN="sfo-cp02.sfo.rainpole.io"
CP_IP="10.11.10.32"
CP_GW="10.11.10.1"
CP_MASK="255.255.255.0"
CP_NETWORK=""                            # nom du portgroup si différent de celui de VCF Operations, sinon vide
CP_DNS="10.11.5.1,10.11.5.2"
CP_NTP="ntp.sfo.rainpole.io"
CP_DEPLOY_OPTION="standard"              # small | standard
read -rsp "Mot de passe root/admin du cloud proxy: " CP_PASS; echo
read -rsp "Mot de passe admin de VCF Operations: " OPS_ADMIN_PASS; echo

CURL="curl -sk"   # -k : à remplacer par --cacert si la CA est disponible
### ---------------------------------------------------------------------------

# 1. Token Fleet LCM
TOKEN=$($CURL -X POST "https://${FLEET_FQDN}/api/v1/identity/token" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  --data-urlencode "grant_type=password" \
  --data-urlencode "username=${FLEET_USER}" \
  --data-urlencode "password=${FLEET_PASS}" | jq -r '.access_token')
[[ -z "$TOKEN" || "$TOKEN" == "null" ]] && { echo "Échec d'authentification"; exit 1; }
H=(-H "Authorization: Bearer ${TOKEN}" -H "Accept: application/json" -H "Content-Type: application/json")

# 2. IDs : SDDC LCM primaire + composant VCF Operations
SDDC_LCM_ID=$($CURL "${H[@]}" "https://${FLEET_FQDN}/fleet-lcm/v1/sddc-lcms" \
  | jq -r '.sddcLcms[] | select(.isPrimary==true) | .id')
OPS_ID=$($CURL "${H[@]}" "https://${FLEET_FQDN}/fleet-lcm/v1/components" \
  | jq -r '.components[] | select(.componentType=="OPS") | .id')
echo "SDDC LCM: ${SDDC_LCM_ID} | VCF Operations: ${OPS_ID}"

# 3. Payload
#   - pas de champ "version" : le binaire par défaut du repo est utilisé
#     (une version au format build, ex. 9.0.2.0.25430781, casse le chemin du binaire - KB 445673)
#   - gateway/netmask OBLIGATOIRES si le proxy n'est pas sur le réseau de VCF Ops (KB 444690)
#   - vérifier la valeur d'enum addressType dans le data model OvaComponentUpdateSpec
jq -n \
  --arg sddc "$SDDC_LCM_ID" --arg fqdn "$CP_FQDN" --arg pw "$CP_PASS" \
  --arg ip "$CP_IP" --arg gw "$CP_GW" --arg mask "$CP_MASK" \
  --arg net "$CP_NETWORK" --arg dns "$CP_DNS" --arg ntp "$CP_NTP" --arg opt "$CP_DEPLOY_OPTION" \
  --arg opspw "$OPS_ADMIN_PASS" '
{
  deploymentType: "OvaComponentUpdateSpec",
  componentType:  "OPS",
  nodeSpecs: [{
    nodeType:  "ONE_WAY_REMOTE_COLLECTOR",
    sddcLcmId: $sddc,
    deploymentSpec: ({
      fqdn: $fqdn,
      password: $pw,
      deploymentOption: $opt,
      ipv4Settings: { addressType: "Static", address: $ip, gateway: $gw, netmask: $mask },
      dnsServers: $dns,
      ntpServers: $ntp
    } + (if $net != "" then { networkName: $net } else {} end))
  }],
  configSpec: { adminPassword: $opspw }   # mot de passe admin de VCF Operations (pas celui du proxy)
}' > cloud-proxy-deploy.json

# 4. Validation
VAL_ID=$($CURL "${H[@]}" -X POST "https://${FLEET_FQDN}/fleet-lcm/v1/components/${OPS_ID}/validations" \
  -d @cloud-proxy-deploy.json | jq -r '.id')
while :; do
  VAL=$($CURL "${H[@]}" "https://${FLEET_FQDN}/fleet-lcm/v1/tasks/${VAL_ID}")
  S=$(jq -r '.status' <<<"$VAL"); [[ "$S" != "RUNNING" ]] && break; sleep 3
done
echo "Validation : $S"
[[ "$S" != "SUCCEEDED" ]] && { jq . <<<"$VAL"; exit 1; }

# 5. Déploiement
TASK_ID=$($CURL "${H[@]}" -X PATCH "https://${FLEET_FQDN}/fleet-lcm/v1/components/${OPS_ID}" \
  -d @cloud-proxy-deploy.json | jq -r '.id')
echo "Tâche de déploiement : ${TASK_ID} (aussi visible dans Build > Lifecycle > Tasks)"

# 6. Suivi
while :; do
  T=$($CURL "${H[@]}" "https://${FLEET_FQDN}/fleet-lcm/v1/tasks/${TASK_ID}")
  S=$(jq -r '.status' <<<"$T"); echo "$(date +%T) ${S}"
  [[ "$S" != "RUNNING" ]] && break; sleep 60
done
[[ "$S" == "SUCCEEDED" ]] || { jq . <<<"$T"; exit 1; }
rm -f cloud-proxy-deploy.json   # contient des mots de passe

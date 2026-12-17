#!/bin/sh
# Configura o GeoServer local do Pauliceia pela API REST (workspaces, stores e camadas).
# Pode ser executado mais de uma vez: o que já existe é mantido.
#
# Uso (a partir da pasta pdc, com o container do GeoServer no ar). O script roda
# dentro do próprio container do GeoServer, que já tem curl:
#   docker exec -i pauliceia-geoserver sh -s < scripts/geoserver_setup.sh

GS_URL="${GS_URL:-http://pauliceia-geoserver:8080/geoserver}"
GS_USER="${GS_USER:-admin}"
GS_PASS="${GS_PASS:-geoserver}"
PG_HOST="${PG_HOST:-pauliceia_postgis}"
PG_USER="${PG_USER:-postgres}"
PG_PASS="${PG_PASS:-postgres}"
REST="$GS_URL/rest"

# envia um JSON e mostra o código HTTP (201 = criado; 401/403 = senha errada;
# 409 ou 500 com "already exists" = já existia)
send() { # método caminho json
  code=$(curl -s -o /tmp/resp -w '%{http_code}' -u "$GS_USER:$GS_PASS" \
    -X "$1" -H 'Content-Type: application/json' -d "$3" "$REST$2")
  printf '  %s %s -> %s %s\n' "$1" "$2" "$code" "$(head -c 120 /tmp/resp)"
}

echo "Aguardando o GeoServer em $GS_URL ..."
i=0
until curl -sf -u "$GS_USER:$GS_PASS" "$REST/about/version.json" >/dev/null; do
  i=$((i+1)); [ "$i" -gt 60 ] && { echo "GeoServer não respondeu (ou senha errada)."; exit 1; }
  sleep 5
done

echo "Workspaces"
# criar o namespace cria também o workspace com o mesmo nome
send POST /namespaces '{"namespace":{"prefix":"pauliceia","uri":"pauliceia"}}'
send POST /namespaces '{"namespace":{"prefix":"other","uri":"other"}}'
send PUT  /workspaces/default '{"workspace":{"name":"pauliceia"}}'

echo "Stores PostGIS"
for db in pauliceia_test pauliceia; do
  send POST /workspaces/pauliceia/datastores "{\"dataStore\":{\"name\":\"$db\",\"enabled\":true,
    \"connectionParameters\":{\"entry\":[
      {\"@key\":\"dbtype\",\"\$\":\"postgis\"},
      {\"@key\":\"host\",\"\$\":\"$PG_HOST\"},
      {\"@key\":\"port\",\"\$\":\"5432\"},
      {\"@key\":\"database\",\"\$\":\"$db\"},
      {\"@key\":\"schema\",\"\$\":\"public\"},
      {\"@key\":\"user\",\"\$\":\"$PG_USER\"},
      {\"@key\":\"passwd\",\"\$\":\"$PG_PASS\"}]}}}"
done

echo "Camadas da área piloto (store pauliceia)"
# sem bounding box no JSON, o GeoServer calcula a partir dos dados
for t in streets_pilot_area places_pilot_area places_pilot_area2; do
  send POST /workspaces/pauliceia/datastores/pauliceia/featuretypes \
    "{\"featureType\":{\"name\":\"$t\",\"enabled\":true,\"advertised\":true}}"
done

echo "Concluído. Confira em $GS_URL/web (Data > Layers)."

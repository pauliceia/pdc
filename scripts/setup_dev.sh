#!/usr/bin/env bash
# Monta o ambiente de desenvolvimento local do Pauliceia (passos 2 a 11 do tutorial).
#
# Uso, a partir de qualquer pasta (os 5 repositórios precisam estar lado a lado):
#   bash ~/pauliceia-dev/pdc/scripts/setup_dev.sh            # backend + front
#   bash ~/pauliceia-dev/pdc/scripts/setup_dev.sh --no-front # só o backend
#
# Pode ser executado de novo sem perder nada: o que já foi feito é pulado.
# Para recarregar os dados da base pauliceia (GeocodingAPI/files/db): RELOAD_DATA=1 bash setup_dev.sh

set -uo pipefail

PDC="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$PDC/.." && pwd)"
DC=(docker compose -f "$PDC/docker-compose.dev.yml")
PGPASS=postgres
WITH_FRONT=1
[ "${1:-}" = "--no-front" ] && WITH_FRONT=0

step() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32mok\033[0m %s\n' "$*"; }
warn() { printf '    \033[33m!!\033[0m %s\n' "$*"; }
die()  { printf '\n\033[1;31mERRO:\033[0m %s\n' "$*"; exit 1; }
psql_pg() { docker exec -e PGPASSWORD=$PGPASS pauliceia_postgis psql -h localhost -U postgres "$@"; }

cd "$PDC" || exit 1

# ---------------------------------------------------------------------------
step "Conferindo pré-requisitos"
case "$PDC" in /mnt/[a-z]/*) warn "O projeto está no disco do Windows ($PDC). Use ~/pauliceia-dev (veja o Apêndice C).";; esac
for r in pdc vgiws pauliceia GeocodingAPI geoserver-rest; do
  [ -d "$ROOT/$r" ] || die "repositório $ROOT/$r não encontrado (passo 1)."
done
docker info >/dev/null 2>&1 || die "o Docker não responde. No Windows, abra o Docker Desktop."
[ -f scripts/geoserver_setup.sh ] || die "scripts/geoserver_setup.sh não existe no pdc."
DATA_DIR="$ROOT/GeocodingAPI/files/db"
for t in streets_pilot_area places_pilot_area places_pilot_area2; do
  [ -f "$DATA_DIR/$t/$t.shp" ] || die "não encontrei $DATA_DIR/$t/$t.shp. Os dados da base pauliceia vêm do repositório GeocodingAPI (pasta files/db)."
done
ok "repositórios e Docker"

# ---------------------------------------------------------------------------
step "Arquivos de ambiente do pdc"
for f in env_files/*.EXAMPLE; do cp -n "$f" "${f%.EXAMPLE}"; done
cp -n .env.EXAMPLE .env
# postgis.env de um setup anterior (imagem PostgreSQL 11): a imagem 9.6 cria uma base só
if grep -q '^POSTGRES_DBNAME=.*,' env_files/postgis.env; then
  sed -i -e 's/^POSTGRES_DBNAME=.*/POSTGRES_DBNAME=pauliceia/' \
         -e '/^POSTGRES_MULTIPLE_EXTENSIONS=/d' env_files/postgis.env
  grep -q '^TOPOLOGY=' env_files/postgis.env || echo 'TOPOLOGY=false' >> env_files/postgis.env
  echo "    env_files/postgis.env atualizado para a imagem PostgreSQL 9.6"
fi
ok "env_files/*.env e .env"

step "Configuração do geoserver-rest"
# o código importa _config/environment.js, que fica fora do Git (nos servidores ele guarda a
# configuração real); localmente, o modelo environment-test.js serve como está
cp -n "$ROOT/geoserver-rest/_config/environment-test.js" "$ROOT/geoserver-rest/_config/environment.js"
ok "_config/environment.js"

step "Configuração da vgiws"
S="$ROOT/vgiws/settings"
cp -n "$S/SAMPLE_db_settings.py" "$S/db_settings.py"
cp -n "$S/SAMPLE_accounts.py"    "$S/accounts.py"
# preenche os segredos só se estiverem vazios (valores apenas para uso local)
sed -i 's/^__JWT_SECRET__ = ""$/__JWT_SECRET__ = "segredo-dev"/;
        s/^__JWT_ALGORITHM__ = '"''"'$/__JWT_ALGORITHM__ = "HS256"/;
        s/^__COOKIE_SECRET__ = ""$/__COOKIE_SECRET__ = "cookie-dev"/' "$S/accounts.py"
# preenche só os blocos de desenvolvimento que ainda estiverem vazios, com os nomes dos
# containers do pdc. O bloco de produção não é tocado.
python3 - "$S/db_settings.py" <<'PY' || die "falha ao preencher db_settings.py"
import re, sys
path = sys.argv[1]
text = open(path).read()
blocks = {
    "__DEBUG_PGSQL_CONNECTION_SETTINGS__": {"HOSTNAME": "pauliceia_postgis", "USERNAME": "postgres",
        "PASSWORD": "postgres", "DATABASE": "pauliceia_test", "PORT": 5432},
    "__DEBUG_GEOSERVER_CONNECTION_SETTINGS__": {"HOSTNAME": "pauliceia-geoserver", "PORT": 8080,
        "WORKSPACE": "pauliceia", "DATASTORE": "pauliceia_test"},
    "__GEOSERVER_REST_CONNECTION_SETTINGS__": {"HOSTNAME": "pauliceia_geoserver_rest", "PORT": 3000},
}
for name, values in blocks.items():
    m = re.search(re.escape(name) + r"\s*=\s*\{(.*?)\}", text, re.S)
    if not m:
        continue
    body = m.group(1)
    for key, value in values.items():
        rep = '"%s"' % value if isinstance(value, str) else str(value)
        body = re.sub(r'("%s"\s*:\s*)(""|0)(?=\s*[,\n])' % key, lambda mm: mm.group(1) + rep, body)
    text = text[:m.start(1)] + body + text[m.end(1):]
open(path, "w").write(text)
PY
grep -q '"DATABASE": "pauliceia_test"' "$S/db_settings.py" \
  || die "db_settings.py não aponta para pauliceia_test. Corrija antes de continuar (o clean_db.py é destrutivo)."
ok "db_settings.py e accounts.py"

# ---------------------------------------------------------------------------
step "Pastas do GeoServer"
mkdir -p volumes/geoserver/geoserverdata volumes/geoserver/files
GS_UID=$(docker run --rm --entrypoint id kartoza/geoserver:2.19.2 -u geoserveruser)
GS_GID=$(docker run --rm --entrypoint id kartoza/geoserver:2.19.2 -g geoserveruser)
if [ "$(stat -c %u volumes/geoserver/geoserverdata)" != "$GS_UID" ]; then
  echo "    ajustando o dono para $GS_UID:$GS_GID (pode pedir a senha do sudo)"
  sudo chown -R "$GS_UID:$GS_GID" volumes/geoserver || die "falha no chown de volumes/geoserver"
fi
ok "volumes/geoserver pertence a $GS_UID:$GS_GID"

# ---------------------------------------------------------------------------
step "Banco (PostGIS)"
"${DC[@]}" up -d pauliceia_postgis
echo "    aguardando o Postgres (o primeiro start pode levar alguns minutos)..."
# A cada start, a imagem kartoza sobe o Postgres, cria a base pauliceia (POSTGRES_DBNAME)
# se ela não existir e reinicia o Postgres. Os outros serviços (e a carga dos dados)
# conectam pela rede, então a espera testa pelo nome do container: primeiro até a base
# pauliceia existir, depois até 3 respostas seguidas, para não pegar o reinício.
pg_net() { docker exec -e PGPASSWORD=$PGPASS pauliceia_postgis \
             psql -h pauliceia_postgis -U postgres -tAc "$1" 2>/dev/null; }
for i in $(seq 1 100); do
  [ "$(pg_net "SELECT 1 FROM pg_database WHERE datname='pauliceia'")" = 1 ] && break
  [ "$i" -eq 100 ] && { docker logs --tail 40 pauliceia_postgis; die "o Postgres não criou a base pauliceia em 5 minutos (log acima)."; }
  sleep 3
done
sleep 5
ok_in_a_row=0
for i in $(seq 1 100); do
  if [ "$(pg_net "SELECT 1")" = 1 ]; then
    ok_in_a_row=$((ok_in_a_row + 1))
    [ "$ok_in_a_row" -ge 3 ] && break
  else
    ok_in_a_row=0
  fi
  [ "$i" -eq 100 ] && { docker logs --tail 40 pauliceia_postgis; die "o Postgres não respondeu em 5 minutos (log acima)."; }
  sleep 3
done
ok "Postgres aceitando conexões pela rede"

# a base pauliceia foi criada pela imagem; pauliceia_test é criada aqui, em UTF-8.
# "already exists" não é erro: o que importa é a base existir no fim
db_exists() { [ "$(psql_pg -tAc "SELECT 1 FROM pg_database WHERE datname='$1'" 2>/dev/null)" = 1 ]; }
for db in pauliceia pauliceia_test; do
  db_exists $db || psql_pg -qc "CREATE DATABASE $db ENCODING 'UTF8' TEMPLATE template0;" >/dev/null 2>&1 || true
  for i in $(seq 1 20); do db_exists $db && break; sleep 3; done
  db_exists $db || die "a base $db não existe e não pôde ser criada"
  for i in $(seq 1 5); do
    psql_pg -d $db -qc "CREATE EXTENSION IF NOT EXISTS postgis;" -c "CREATE EXTENSION IF NOT EXISTS unaccent;" >/dev/null 2>&1 && break
    [ "$i" -eq 5 ] && die "falha ao criar as extensões em $db"
    sleep 3
  done
  # postgis_topology cria uma tabela "layer" que conflita com a tabela "layer" da vgiws
  psql_pg -d $db -qc "DROP EXTENSION IF EXISTS postgis_topology CASCADE;" >/dev/null 2>&1
done
ok "bases pauliceia e pauliceia_test com postgis e unaccent"

# ---------------------------------------------------------------------------
step "Dados da área piloto (base pauliceia, a partir de GeocodingAPI/files/db)"
# Os dados de referência da GeocodingAPI ficam no próprio repositório dela (files/db).
# A pasta vgiws/files/production tem uma versão antiga desses dados e não é usada.
# Lugares são pontos (o front espera "POINT(x y)"); ruas são linhas, que a GeocodingAPI
# espera como MULTILINESTRING. Registros sem geometria são ignorados.
DATA_RELOADED=0
for t in streets_pilot_area places_pilot_area places_pilot_area2; do
  case $t in streets_*) NLT=PROMOTE_TO_MULTI; WANT=MULTILINESTRING;; *) NLT=POINT; WANT=POINT;; esac
  HAVE=$(psql_pg -d pauliceia -tAc "SELECT CASE WHEN to_regclass('public.$t') IS NULL THEN '' ELSE (SELECT GeometryType(geom) FROM $t LIMIT 1) END" 2>/dev/null)
  if [ "${RELOAD_DATA:-0}" != 1 ] && [ "$HAVE" = "$WANT" ]; then
    ok "$t já carregada"; continue
  fi
  [ -n "$HAVE" ] && echo "    $t está como $HAVE (esperado: $WANT); reimportando"
  for try in 1 2 3; do
    docker run --rm --network pdc_pauliceia -v "$DATA_DIR:/data:ro" \
      ghcr.io/osgeo/gdal:ubuntu-small-3.9.2 \
      ogr2ogr -f PostgreSQL -overwrite \
        PG:"host=pauliceia_postgis port=5432 user=postgres password=$PGPASS dbname=pauliceia" \
        "/data/$t/$t.shp" -dialect sqlite -sql "SELECT * FROM $t WHERE geometry IS NOT NULL" \
        -nln "$t" -lco GEOMETRY_NAME=geom -t_srs EPSG:4326 -nlt "$NLT" && break
    [ "$try" -eq 3 ] && die "falha ao importar $t"
    echo "    o banco não respondeu; nova tentativa em 10 segundos..."
    sleep 10
  done
  DATA_RELOADED=1
  ok "$t importada como $WANT"
done

# ---------------------------------------------------------------------------
step "GeoServer"
"${DC[@]}" up -d pauliceia_geoserver
docker exec -i pauliceia-geoserver sh -s < "$PDC/scripts/geoserver_setup.sh" \
  || die "a configuração do GeoServer falhou (veja o Apêndice B para configurar pela interface)."
if [ "$DATA_RELOADED" = 1 ]; then
  # as tabelas foram recriadas: o GeoServer precisa esquecer a estrutura antiga que guardou em cache
  docker exec pauliceia-geoserver curl -s -o /dev/null -u admin:geoserver -X POST \
    http://localhost:8080/geoserver/rest/reset && ok "cache do GeoServer limpo"
fi

# ---------------------------------------------------------------------------
step "Dependências do geoserver-rest"
if [ -d "$ROOT/geoserver-rest/node_modules" ]; then
  ok "node_modules já existe"
else
  "${DC[@]}" run --rm --no-deps -T pauliceia_geoserver_rest npx -p npm@6 npm install --before=2018-09-28 \
    || die "falha no npm install do geoserver-rest"
  ok "instaladas"
fi

# ---------------------------------------------------------------------------
step "Subindo as APIs (vgiws, geoserver-rest, GeocodingAPI)"
"${DC[@]}" up -d
echo "    aguardando a GeocodingAPI (no primeiro start ela roda npm install)..."
for i in $(seq 1 100); do
  [ "$(curl -s -o /dev/null -w '%{http_code}' http://localhost:3002/api/geocoding/placeslist)" = 200 ] && break
  [ "$i" -eq 100 ] && { docker logs --tail 30 pauliceia_geocoding; die "a GeocodingAPI não subiu em 5 minutos (log acima)."; }
  sleep 3
done
ok "GeocodingAPI no ar"

# ---------------------------------------------------------------------------
step "Tabelas da vgiws (base pauliceia_test)"
if [ "$(psql_pg -d pauliceia_test -tAc "SELECT to_regclass('public.pauliceia_user') IS NOT NULL")" = t ]; then
  ok "já existem (o clean_db.py não foi executado de novo, para não apagar dados)"
else
  sleep 5
  docker exec pauliceia_vgimws python tests/util/clean_db.py --debug=True || die "falha no clean_db.py"
  ok "esquema e dados de teste criados"
fi

# ---------------------------------------------------------------------------
if [ "$WITH_FRONT" = 1 ]; then
  step "Front (pauliceia)"
  F="$ROOT/pauliceia"
  export NVM_DIR="${NVM_DIR:-$HOME/.nvm}"
  if [ -s "$NVM_DIR/nvm.sh" ]; then
    # shellcheck disable=SC1091
    . "$NVM_DIR/nvm.sh"
    nvm install 22 >/dev/null && nvm use 22 >/dev/null
    cp -n "$F/config/prod.env.js.EXAMPLE" "$F/config/prod.env.js"
    cat > "$F/config/dev.env.js" <<'EOF'
"use strict";
const { merge } = require("webpack-merge");
const prodEnv = require("./prod.env");

module.exports = merge(prodEnv, {
  NODE_ENV: '"development"',
  urlVGI: '"http://localhost:3001"',
  urlGeoserverPauliceia: '"http://localhost:4000/geoserver/pauliceia"',
  urlGeoserveOther: '"http://localhost:4000/geoserver/other"',
  urlGeocoding: '"http://localhost:3002/api/geocoding"',
  keyCripto: '"keytest"',
});
EOF
    git -C "$F" update-index --skip-worktree config/dev.env.js
    if [ -d "$F/node_modules" ]; then ok "node_modules já existe"
    else (cd "$F" && npm ci --legacy-peer-deps) || die "falha no npm ci do front"; fi
    ok "front configurado para os serviços locais"
  else
    warn "nvm não encontrado: instale-o e rode o passo 10 do tutorial manualmente."
  fi
fi

# ---------------------------------------------------------------------------
step "Validação"
check() { code=$(curl -s -o /dev/null -w '%{http_code}' "$2"); [ "$code" = 200 ] && ok "$1 ($2)" || warn "$1 respondeu $code ($2)"; }
check vgiws          http://localhost:3001/api/reference/
check GeocodingAPI   http://localhost:3002/api/geocoding/placeslist
check geoserver-rest http://localhost:3005/
check GeoServer      http://localhost:4000/geoserver/web/

printf '\n\033[1;32mPronto.\033[0m'
[ "$WITH_FRONT" = 1 ] && printf ' Inicie o front com:\n    cd %s/pauliceia && nvm use 22 && npm run dev\n' "$ROOT" || echo

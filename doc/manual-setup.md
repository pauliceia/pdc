# Manual setup

These are the steps that `scripts/setup_dev.sh` runs, done by hand. Use them to understand what the script does or to redo one step. The setup is done only once, in this order: **configure → database → data → GeoServer → APIs → vgiws tables → front end**. To run the platform afterwards, see "Daily Usage" in the [README](../README.md#Daily-usage).

All the commands run in the folder `~/pauliceia-dev`, where the five repositories were cloned (step 1 of the README). The commands `dc` use the shortcut created in the README:

```sh
alias dc='docker compose -f docker-compose.dev.yml -f docker-compose.local.yml'
```

## 1. Local settings (files that are not in Git)

### 1.1 pdc: environment files

```sh
cd ~/pauliceia-dev/pdc
for f in env_files/*.EXAMPLE; do cp -n "$f" "${f%.EXAMPLE}"; done
cp -n .env.EXAMPLE .env
```

The default values work locally without changes. If you change a password, keep the files consistent:

- PostgreSQL password: `postgis.env`, `geocoding.env` and `vgiws/settings/db_settings.py`;
- GeoServer password: `geoserver.env` and `geoserver_rest.env`.

### 1.2 vgiws: connections and secrets

```sh
cd ~/pauliceia-dev/vgiws
cp -n settings/SAMPLE_db_settings.py settings/db_settings.py
cp -n settings/SAMPLE_accounts.py    settings/accounts.py
```

In `settings/accounts.py`, set the secrets used to sign the login tokens and the session cookies. Locally, any text works:

```python
__JWT_SECRET__ = "dev-secret"
__JWT_ALGORITHM__ = "HS256"
__COOKIE_SECRET__ = "dev-cookie"
```

In `settings/db_settings.py`, fill in only the debug blocks, with the names of the pdc containers. Leave the production block empty:

```python
__DEBUG_PGSQL_CONNECTION_SETTINGS__ = {
    "HOSTNAME": "pauliceia_postgis",
    "USERNAME": "postgres",
    "PASSWORD": "postgres",
    "DATABASE": "pauliceia_test",
    "PORT": 5432
}

__DEBUG_GEOSERVER_CONNECTION_SETTINGS__ = {
    "HOSTNAME": "pauliceia-geoserver",
    "PORT": 8080,
    "WORKSPACE": "pauliceia",
    "DATASTORE": "pauliceia_test",
}

__GEOSERVER_REST_CONNECTION_SETTINGS__ = {
    "HOSTNAME": "pauliceia_geoserver_rest",
    "PORT": 3000,
}
```

vgiws reaches the database, GeoServer and geoserver-rest through the Docker network, by the name of each container and its internal port.

### 1.3 geoserver-rest: configuration file

The code imports `_config/environment.js`, which is kept out of Git because, on the servers, it holds the real configuration. Locally, the model works as it is, because all the values come from `env_files/geoserver_rest.env`:

```sh
cd ~/pauliceia-dev/geoserver-rest
cp -n _config/environment-test.js _config/environment.js
```

### 1.4 GeoServer folders with the right owner

The GeoServer of the kartoza image runs as a regular user. If Docker creates the data folders, they belong to `root` and GeoServer cannot write to them:

```sh
cd ~/pauliceia-dev/pdc
docker run --rm --entrypoint id kartoza/geoserver:2.19.2 geoserveruser   # shows the uid and gid
mkdir -p volumes/geoserver/geoserverdata volumes/geoserver/files
sudo chown -R <uid>:<gid> volumes/geoserver
```

Replace `<uid>` and `<gid>` with the numbers shown by the first command.

## 2. Start the database

```sh
cd ~/pauliceia-dev/pdc
dc up -d pauliceia_postgis
until docker exec pauliceia_postgis pg_isready -h pauliceia_postgis -U postgres; do sleep 3; done
```

The first start takes one or two minutes. On a new database, the image first accepts only connections from inside the container, creates the databases and then restarts accepting connections from the network. The check uses the name of the container (`-h pauliceia_postgis`), so it only passes after that restart: the other services connect through the network. If a later step fails with `Connection refused`, the database was still restarting: wait a few seconds and run it again.

## 3. Check (or create) the databases

On the first start, the image creates `pauliceia` and `pauliceia_test`, with the extensions `postgis` and `unaccent`:

```sh
docker exec -e PGPASSWORD=postgres pauliceia_postgis psql -h localhost -U postgres -l
```

If they are missing (the image only creates them when `volumes/postgresql` is empty), create them. The commands can be run again safely:

```sh
for db in pauliceia pauliceia_test; do
  docker exec -e PGPASSWORD=postgres pauliceia_postgis psql -h localhost -U postgres -tc \
    "SELECT 1 FROM pg_database WHERE datname='$db'" | grep -q 1 || \
  docker exec -e PGPASSWORD=postgres pauliceia_postgis psql -h localhost -U postgres -c "CREATE DATABASE $db;"
  docker exec -e PGPASSWORD=postgres pauliceia_postgis psql -h localhost -U postgres -d $db \
    -c "CREATE EXTENSION IF NOT EXISTS postgis;" -c "CREATE EXTENSION IF NOT EXISTS unaccent;"
done
```

## 4. Load the `pauliceia` database (GeocodingAPI data)

The `pauliceia` database holds the reference data of GeocodingAPI: the streets (`streets_pilot_area`) and the numbered points (`places_pilot_area`, `places_pilot_area2`) of the pilot area. The official version of this data is in the repository of GeocodingAPI, in `files/db`, one folder per table. `ogr2ogr` runs in a container inside the pdc network:

```sh
cd ~/pauliceia-dev
for t in streets_pilot_area places_pilot_area places_pilot_area2; do
  case $t in streets_*) NLT=PROMOTE_TO_MULTI;; *) NLT=POINT;; esac
  docker run --rm --network pdc_pauliceia \
    -v "$PWD/GeocodingAPI/files/db:/data:ro" \
    ghcr.io/osgeo/gdal:ubuntu-small-3.9.2 \
    ogr2ogr -f PostgreSQL -overwrite \
      PG:"host=pauliceia_postgis port=5432 user=postgres password=postgres dbname=pauliceia" \
      /data/$t/$t.shp -dialect sqlite -sql "SELECT * FROM $t WHERE geometry IS NOT NULL" \
      -nln $t -lco GEOMETRY_NAME=geom -t_srs EPSG:4326 -nlt $NLT
done

docker exec -e PGPASSWORD=postgres pauliceia_postgis psql -h localhost -U postgres -d pauliceia -c "\dt"
```

The three tables must appear, besides `spatial_ref_sys`, created by PostGIS. The streets are loaded as `MULTILINESTRING`, the format GeocodingAPI expects, and the points as `POINT`: the front end reads the result of the search as `POINT(x y)` and cannot draw a `MULTIPOINT`. The folder `vgiws/files/production` has an old version of these shapefiles and is not used.

To reload the data later (for example, after the files of `GeocodingAPI/files/db` change), run the same commands or `RELOAD_DATA=1 bash pdc/scripts/setup_dev.sh --no-front`.

## 5. Start and configure GeoServer

```sh
cd ~/pauliceia-dev/pdc
dc up -d pauliceia_geoserver
docker exec -i pauliceia-geoserver sh -s < scripts/geoserver_setup.sh
```

The script runs inside the GeoServer container, which already has `curl`. It waits for GeoServer and then creates the workspaces `pauliceia` (default) and `other`, the stores `pauliceia_test` and `pauliceia`, and publishes the three tables of step 4 as layers. In its output, `201` means created, and "already exists" means it was there already.

Check it at `http://localhost:4000/geoserver` (user `admin`, password `geoserver`), in *Data > Layers*. If the script fails, do it in the web interface ([GeoServer by hand](#geoserver-by-hand)).

## 6. Install the dependencies of geoserver-rest

```sh
cd ~/pauliceia-dev/pdc
dc run --rm --no-deps pauliceia_geoserver_rest npx -p npm@6 npm install --before=2018-09-28
```

`--before` installs the package versions that existed at the last commit of geoserver-rest (September 2018): the current versions do not run on the Node of its image. `node_modules` stays inside the repository, owned by `root`.

## 7. Start the APIs

```sh
cd ~/pauliceia-dev/pdc
dc up -d
dc ps
docker logs -f pauliceia_geocoding
```

This starts postgis, GeoServer, geoserver-rest, vgiws and GeocodingAPI. On the first start, GeocodingAPI runs `npm install` inside the container: wait for `Listening on port 3000` and leave the logs with Ctrl+C.

## 8. Create the `pauliceia_test` database (vgiws tables and test data)

`clean_db.py` **deletes** the tables of the test database and creates them again. In debug mode it only accepts a database whose name ends with `_test`.

```sh
docker exec -it pauliceia_vgimws python tests/util/clean_db.py --debug=True
docker exec -e PGPASSWORD=postgres pauliceia_postgis psql -h localhost -U postgres -d pauliceia_test -c "\dt"
```

It creates the schema of vgiws and inserts the test data, including the user `admin@admin.com` (password `admin`). It is needed only once: the data stays in the database.

## 9. Front end

```sh
cd ~/pauliceia-dev/pauliceia
nvm install 22 && nvm use 22
cp -n config/prod.env.js.EXAMPLE config/prod.env.js
npm ci --legacy-peer-deps
```

`config/prod.env.js` must exist even in development, because `config/dev.env.js` imports it. The copy of the example works as it is.

In `config/dev.env.js`, point the front end to the local services:

```js
urlVGI: '"http://localhost:3001"',
urlGeoserverPauliceia: '"http://localhost:4000/geoserver/pauliceia"',
urlGeoserveOther: '"http://localhost:4000/geoserver/other"',
urlGeocoding: '"http://localhost:3002/api/geocoding"',
```

`config/dev.env.js` is tracked by Git. To keep this local change out of `git status` (and out of commits):

```sh
git update-index --skip-worktree config/dev.env.js   # to undo: --no-skip-worktree
```

Start it with `npm run dev` and open `http://localhost:8080`.

## 10. Check

```sh
for u in http://localhost:3001/api/reference/ \
         http://localhost:3002/api/geocoding/placeslist \
         http://localhost:3005/ \
         http://localhost:4000/geoserver/web/; do
  printf "%-50s %s\n" "$u" "$(curl -s -o /dev/null -w '%{http_code}' "$u")"
done
```

All four must answer `200`. In the browser, check that:

- the front end opens without the warning "Serviço de GEOCODING indisponível";
- the search, choosing an address from the suggestions that appear while typing ("street, number, year"), marks a point on the map;
- the streets of the pilot area appear in GeoServer: in *Data > Layer Preview*, click **OpenLayers** next to `pauliceia:streets_pilot_area`.

The menu of layers of the front end is almost empty locally, and that is expected: the layers of the vgiws test data have no tables published in GeoServer, and the historical maps (1930, 1924, 1905...) exist only on the production server.

## 11. (Optional) Create a layer in the dashboard

Use this test to see a layer on the map and to check the automatic publication: the front end sends the file to vgiws, which creates the table and asks geoserver-rest to publish it in GeoServer.

The tables of step 4 do not appear in the window "Adicionar e remover camadas": that window lists only the layers registered in vgiws, and a layer is registered when a user creates it in the dashboard.

1. In the front end, log in with `admin@admin.com`, password `admin`.
2. Prepare a file to upload, from the streets of GeocodingAPI:

   ```sh
   mkdir -p ~/pauliceia-dev/test_layer
   cd ~/pauliceia-dev/GeocodingAPI/files/db/streets_pilot_area
   python3 -m zipfile -c ~/pauliceia-dev/test_layer/test_streets.zip streets_pilot_area.*
   ```

   On Windows, the file appears in the Explorer at `\\wsl$\Ubuntu\home\<user>\pauliceia-dev\test_layer\`.
3. In the dashboard, create a new layer, upload `test_streets.zip` and fill in the form (name, reference, keywords, period). **Do not name it `streets_pilot_area`, `places_pilot_area` or `places_pilot_area2`**: the name of the layer becomes the name of its table and of its GeoServer layer, and those three already exist in the workspace `pauliceia`.
4. Open the window "Adicionar e remover camadas", search for the layer and turn it on.

If saving fails, the problem is in the registration; if the layer is created but does not appear on the map, it is in the publication. In both cases, check:

```sh
docker logs --tail 40 pauliceia_vgimws
docker logs --tail 40 pauliceia_geoserver_rest
```

vgiws rejects the whole shapefile if it has a line with a single point ("Fiona was not able to read it") or a record without geometry (`column "nan" does not exist`).

## Start over

To delete the databases and the GeoServer configuration and redo steps 1.4 to 8:

```sh
cd ~/pauliceia-dev/pdc
dc down
sudo rm -rf volumes/postgresql volumes/geoserver
```

## Troubleshooting

**vgiws cannot find `pauliceia_postgis` (name resolution error).** Either `HOSTNAME` in `vgiws/settings/db_settings.py` is not `pauliceia_postgis`, or the containers are in different networks (for example, containers left from an older setup, or compose run from another folder). Check the networks with:

```sh
docker inspect -f '{{.Name}}: {{range $n, $_ := .NetworkSettings.Networks}}{{$n}} {{end}}' pauliceia_postgis pauliceia_vgimws
```

and recreate everything from the `pdc` folder with `dc down && dc up -d`.

**GeoServer does not save its configuration, with permission errors in the log.** Redo step 1.4 with the container stopped.

**geoserver-rest stops right after starting.** Check that `geoserver-rest/_config/environment.js` exists (step 1.3) and that step 6 finished without errors (`docker logs pauliceia_geoserver_rest`).

**`ECONNREFUSED ...:5432` in the log of GeocodingAPI right after `dc up`.** It started before the database was ready and restarts by itself. If it then prints `Listening on port 3000` and answers `200`, everything is fine.

**The front end says that GeocodingAPI is unavailable.** Check `docker logs pauliceia_geocoding` and that `urlGeocoding` uses port **3002** (the published port; inside the container it is 3000).

**`clean_db.py` stops with "it only works with a test database".** The debug block of `vgiws/settings/db_settings.py` is empty or does not point to `pauliceia_test`. Fill it in as in step 1.2.

## GeoServer by hand

Open `http://localhost:4000/geoserver` with user `admin` and password `geoserver`.

1. In *Data > Workspaces*, create `pauliceia` with Namespace URI `pauliceia` and check **Default Workspace**. Do not check "Isolated".
2. Create the workspace `other`, with Namespace URI `other`.
3. In *Data > Stores > PostGIS*, create two stores in the workspace `pauliceia`, called `pauliceia_test` and `pauliceia`. Both use host `pauliceia_postgis`, port `5432`, schema `public`, user and password `postgres`; the database of each store has its name.
4. In *Data > Layers > Add a new layer*, choose the store `pauliceia` and publish `streets_pilot_area`, `places_pilot_area` and `places_pilot_area2`. For each one, keep **Enabled** and **Advertised** checked, click *Compute from data* and *Compute from native bounds* in Bounding Boxes, and save.

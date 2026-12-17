# Pauliceia: pdc

Docker Compose setup of the Pauliceia 2.0 platform. It runs all the services of the platform together on your machine, for development:

| Service | Repository | What it does | Address |
| :---- | :---- | :---- | :---- |
| front end | [pauliceia](https://github.com/pauliceia/pauliceia) | the web application (map, search, dashboard) | `http://localhost:8080` |
| vgiws | [vgiws](https://github.com/pauliceia/vgiws) | main back end: users, layers, features and changesets | `http://localhost:3001` |
| GeocodingAPI | [GeocodingAPI](https://github.com/pauliceia/GeocodingAPI) | historical geocoding (street, number and year to a point) | `http://localhost:3002` |
| geoserver-rest | [geoserver-rest](https://github.com/pauliceia/geoserver-rest) | publishes in GeoServer the layers created in vgiws | `http://localhost:3005` |
| GeoServer | | serves the layers as maps (WMS) and data (WFS) | `http://localhost:4000/geoserver` |
| PostGIS | | database | `localhost:5000` |

The database server has two databases, created from different repositories:

| Database | Created from | Used by |
| :---- | :---- | :---- |
| `pauliceia` | three tables of streets and places (`streets_pilot_area`, `places_pilot_area`, `places_pilot_area2`), from [`GeocodingAPI/files/db`](https://github.com/pauliceia/GeocodingAPI/tree/develop/files/db) | GeocodingAPI and the reference layers of GeoServer |
| `pauliceia_test` | the schema and test data of vgiws, from [`vgiws/files/db/sql`](https://github.com/pauliceia/vgiws/tree/master/files/db/sql) (`schema/` and `04_insert_test_values.sql`) | vgiws |

This repository holds only the configuration: the code of each service comes from its own repository, cloned next to this one and mounted in the containers.

## How to contribute

Thank you for your interest in contributing to Pauliceia 2.0. Before opening an issue or a pull request, read the guidelines in [CONTRIBUTING.md](https://github.com/pauliceia/issues/blob/master/CONTRIBUTING.md).

## Requirements

- Docker with Docker Compose v2 (`docker compose version`)
- git
- [nvm](https://github.com/nvm-sh/nvm), for the front end (Node 22)

On Windows, use WSL 2 (Ubuntu), with the repositories inside the Ubuntu file system (`~/...`, not `/mnt/c/...`). See [Windows (WSL 2)](doc/windows-wsl.md).

## How to run

### 1. Clone the repositories side by side

```sh
mkdir ~/pauliceia-dev && cd ~/pauliceia-dev
git clone -b develop https://github.com/pauliceia/pdc.git
git clone -b develop https://github.com/pauliceia/GeocodingAPI.git
for r in vgiws pauliceia geoserver-rest; do
  git clone https://github.com/pauliceia/$r.git
done
```

The folder must be called `pdc`: the name of the Docker network (`pdc_pauliceia`) comes from it.

### 2. Set up everything

```sh
bash ~/pauliceia-dev/pdc/scripts/setup_dev.sh
```

The script creates the local settings files, starts the services, creates the two databases, loads the data, configures GeoServer, creates the vgiws tables, prepares the front end and checks that every service answers. It can be run again safely: what is already done is skipped. It may ask for the `sudo` password once, to set the owner of the GeoServer folders. The first run takes several minutes.

Use `--no-front` to set up only the services. To do the same steps by hand, or to understand them, see [Manual setup](doc/manual-setup.md).

### 3. Start the front end

```sh
cd ~/pauliceia-dev/pauliceia && nvm use 22 && npm run dev
```

Open `http://localhost:8080` and search for an address, choosing one of the suggestions that appear while typing: a point must be marked on the map. The test user is `admin@admin.com`, password `admin`. To see a layer on the map, create one in the dashboard, as in [Manual setup](doc/manual-setup.md#11-optional-create-a-layer-in-the-dashboard).

### Daily usage

The services are defined in two files: `docker-compose.dev.yml` and `docker-compose.local.yml`, which adds what is needed locally (GeocodingAPI, geoserver-rest and the publication of layers) without changing the first one. Create a shortcut once:

```sh
echo "alias dc='docker compose -f docker-compose.dev.yml -f docker-compose.local.yml'" >> ~/.bashrc
source ~/.bashrc
```

Then, in the `pdc` folder:

```sh
dc up -d                      # start
dc stop                       # stop (keeps the data)
dc logs -f pauliceia_vgimws   # logs of a service
dc --profile extra up -d      # also start nginx, portal, pgAdmin and Portainer
```

The code of vgiws, GeocodingAPI and geoserver-rest is mounted in the containers: after changing it, restart the service (`dc restart <service>`).

## Documentation

- [Manual setup](doc/manual-setup.md): every step of `setup_dev.sh`, done by hand, and more troubleshooting
- [Windows (WSL 2)](doc/windows-wsl.md): preparing Windows to run the platform

## Troubleshooting

**`setup_dev.sh` stops with an error.** It prints the reason and, for the database and the APIs, the last lines of the log. Fix it and run the script again: it continues from where it stopped.

**The front end shows `Network Error` or "Serviço indisponível".** A service is not answering. Check them with `dc ps` and the logs of the one that stopped. The most common cause is vgiws pointing to the wrong database host: `HOSTNAME` in `vgiws/settings/db_settings.py` must be `pauliceia_postgis`.

**`Conflict. The container name "/pauliceia_..." is already in use`.** There are containers of an older setup. Remove them with `docker rm -f <name>` and run `dc up -d` again.

**PostgreSQL does not start, with `invalid permissions` on its data folder.** The folder `volumes/postgresql` came from another place (for example, copied from Windows). Stop with `dc down`, remove it with `sudo rm -rf volumes/postgresql` and run the setup again.

## Pauliceia 2.0

Pauliceia 2.0 is an open source, collaborative web platform to map the history of São Paulo between 1870 and 1940. It is developed by the [Hímaco group](https://himaco.unifesp.br) (History, Maps and Computers, UNIFESP).

## License

This project is licensed under the [MIT License](LICENSE).

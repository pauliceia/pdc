# Windows (WSL 2)

On Windows, the platform runs in Ubuntu, through WSL 2, with Docker Desktop. All the commands of the [README](../README.md) and of the [manual setup](manual-setup.md) run in the Ubuntu terminal.

> Keep the repositories in the Ubuntu file system (`~/pauliceia-dev`), **never** in `/mnt/c/...`. On the Windows disk, the volumes are slow, PostgreSQL refuses to start (`invalid permissions` on its data folder) and the scripts break because of Windows line endings (CRLF).

## 1. Ubuntu on WSL 2

In **PowerShell**:

```powershell
wsl -l -v
```

- `Ubuntu` with `VERSION 2`: ready.
- Not listed: install it with `wsl --install -d Ubuntu` (PowerShell as administrator) and restart the computer. The first time Ubuntu opens, it asks for a Linux user and password.
- `VERSION 1`: convert it with `wsl --set-version Ubuntu 2`.

## 2. Docker Desktop connected to Ubuntu

1. In Docker Desktop, open *Settings > Resources > WSL integration*, turn on **Ubuntu** and click *Apply & restart*.
2. In the Ubuntu terminal, check:

   ```sh
   docker version && docker compose version
   ```

With Docker Desktop, `docker` commands do not use `sudo`. Do not install a second Docker Engine inside Ubuntu. Docker Desktop must be open whenever you use the platform.

Docker Desktop is shared by Windows and Ubuntu: containers created from another folder (for example, an earlier attempt on the Windows disk) have the same names and ports. Remove them before starting: `docker rm -f $(docker ps -aq --filter name=pauliceia)`.

## 3. Tools in Ubuntu

```sh
sudo apt update && sudo apt install -y git unzip curl
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/master/install.sh | bash
source ~/.bashrc
```

`sudo` asks for the Linux password created in step 1.

## 4. VS Code connected to Ubuntu

1. In VS Code, install the **WSL** extension (by Microsoft).
2. In the Ubuntu terminal, create the work folder and open it in VS Code:

   ```sh
   mkdir -p ~/pauliceia-dev && cd ~/pauliceia-dev && code .
   ```

The lower left corner of VS Code must show **"WSL: Ubuntu"**. From then on, the integrated terminal (*Terminal > New Terminal*) is an Ubuntu terminal. The files also appear in the Windows Explorer at `\\wsl$\Ubuntu\home\<user>\pauliceia-dev`.

Files downloaded on Windows and copied to Ubuntu may come with a `:Zone.Identifier` file next to them and with Windows line endings. Remove the first and fix the second with `find . -name '*Zone.Identifier' -delete` and `sed -i 's/\r$//' <file>`.

## 5. (Optional) Memory of WSL

GeoServer is configured to use up to 4 GB (`MAXIMUM_MEMORY` in `env_files/geoserver.env`). With little RAM, reduce that value or limit WSL with the file `C:\Users\<user>\.wslconfig`:

```
[wsl2]
memory=8GB
```

Then run `wsl --shutdown` in PowerShell to apply it.

Now follow the [README](../README.md#how-to-run) from step 1. The addresses `http://localhost:...` open normally in the Windows browser.

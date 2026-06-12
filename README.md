# Home Network Brain

Local home network brain/router that routes requests from a single entrypoint to local microservices.

## Architecture

1. Front routes: `GET /home` and `/home/:service` (any HTTP method, commonly `POST`).
2. Registry: `config/services.json` defines service type, transform rules, and adapter details.
3. Transform stage: request payload is remapped through template-based transforms.
4. Adapter stage:
- `script` executes local commands without shell interpolation.
- `http` forwards transformed payload to local microservice endpoints.
5. Response stage: adapter output is normalized and returned to caller.

## Documentation

- `services/service-readme.md`: how services are discovered, transformed, and executed by the router. 

## Client Kiosk Launcher (Raspberry Pi)

- `client/start-kiosk-client.sh`: dedicated client startup entrypoint for kiosk mode (loads secrets, then launches browser kiosk).
- `client/open-home-kiosk.sh`: launches Chromium in kiosk mode and opens the router home screen. Sources `/etc/default/home-kiosk-secrets` for secrets at boot.
- `client/setup-kiosk-autostart.sh`: installs a systemd service so kiosk mode starts automatically at boot and after restarts. Accepts a `SECRETS_FILE` env var.
- `client/deploy-pi-kiosk.sh`: rsyncs this repo to a Raspberry Pi, copies secrets, and runs the autostart installer in one step.
- Override target URL by setting `ROUTER_URL` in `.secrets` (or `ROUTER_URL` env var).

Server startup is separate from client startup:

- `scripts/start-router.sh`: dedicated server startup entrypoint for the router.

One-command deploy from dev machine:

```bash
./client/deploy-pi-kiosk.sh --secrets .secrets pi@raspberrypi.local
```

Or with env vars:

```bash
PI_HOST=192.168.1.50 PI_USER=pi ./client/deploy-pi-kiosk.sh --secrets .secrets
```

Manual install on the Pi (after syncing files):

```bash
chmod +x client/setup-kiosk-autostart.sh
sudo SECRETS_FILE=.secrets ./client/setup-kiosk-autostart.sh
```

Raspberry Pi 4 boot notes:

- The setup script uses a systemd unit as the primary startup path.
- Service restart policy is `on-failure` to avoid relaunch loops/flashing when Chromium reuses an existing session.
- Desktop autostart fallback is optional: set `ENABLE_DESKTOP_AUTOSTART=1` when running setup.
- Re-run setup after pulling updates: `sudo SECRETS_FILE=.secrets ./client/setup-kiosk-autostart.sh`
- Ensure Desktop autologin is enabled for the kiosk user if no session starts automatically.

Optional:

- Set target user explicitly: `sudo KIOSK_USER=pi ./client/setup-kiosk-autostart.sh`
- Uninstall autostart service: `sudo ./client/setup-kiosk-autostart.sh --uninstall`

## Run

```bash
chmod +x services/test-service/run.sh
export HOST=127.0.0.1
export PORT=8080
npm start
```

Then open:

- `http://${HOST}:${PORT}/home` for JSON app/service listing.
- `http://${HOST}:${PORT}/home` with `Accept: text/html` for a UI view.
- `http://${HOST}:${PORT}/home/services-page` for the services directory HTTP page.

Note:

- Local development runs on port `8080` by default.
- Server deploy script runs on port `5643` by default.

## Quick Test

```bash
curl -sS -X POST "http://${HOST}:${PORT}/home/test-service?mode=demo" \
  -H 'content-type: application/json' \
  -H 'x-request-id: req-123' \
  -d '{"name":"kitchen-sensor"}'
```

Expected shape:

```json
{
  "service": "test-service",
  "adapter": "script",
  "received": {
    "requestId": "req-123",
    "name": "kitchen-sensor",
    "mode": "demo",
    "raw": ""
  }
}
```

## CI/CD To Local Server (Git-Based)

This repo includes server-side scripts for automated deployment on a local server:

- `scripts/install-server-hook.sh`: installs a post-receive hook in a bare repo.
- `scripts/deploy-server.sh`: checks out latest `main`, restarts router with `nohup`, and writes a PID file.

Server deploy default:

- Deploy script starts router on port `5643` (override with `ROUTER_PORT=<port>` if needed).
- Deploy script loads `${APP_DIR}/.secrets` if present (optional).

Prerequisites on local server:

```bash
sudo apt-get update
sudo apt-get install -y git openssh-client nodejs npm
node -v
npm -v
```

High-level flow:

1. Push a commit to local server bare repo (`main` or `develop`).
2. `post-receive` hook fires.
3. Hook runs `scripts/deploy-server.sh` in local server app checkout.
4. Router restarts with latest code for that branch.

Commit behavior:

- Every pushed commit update to tracked deploy branches (`main`, `develop`) triggers a router restart.
- Branch deletion events are ignored and do not trigger deploy/restart.

One-time setup on local server:

```bash
sudo mkdir -p /srv/git /srv/home-network-brain
sudo chown -R "$USER":"$USER" /srv/git /srv/home-network-brain

git init --bare /srv/git/home-network-brain.git
git clone /srv/git/home-network-brain.git /srv/home-network-brain/app

cp /srv/home-network-brain/app/scripts/install-server-hook.sh /tmp/install-server-hook.sh
chmod +x /tmp/install-server-hook.sh
BARE_REPO=/srv/git/home-network-brain.git APP_DIR=/srv/home-network-brain/app BRANCH=main /tmp/install-server-hook.sh
```

Optional server config via `.secrets`:

```bash
cd /srv/home-network-brain/app
cp .secrets.template .secrets
# edit .secrets for your environment (for example ROUTER_HOST=192.168.4.20)
```

First-time branch sync in app checkout:

```bash
cd /srv/home-network-brain/app
git fetch origin
git checkout -B main origin/main
git branch --set-upstream-to=origin/main main
```

From your development machine, add a local server remote and deploy by push:

```bash
git remote add local-server <LOCAL_SERVER_HOST>:/srv/git/home-network-brain.git
git push local-server main
```

## Troubleshooting CI/CD

If push says source refspec main does not match any:

```bash
git branch --show-current
# if needed
git branch -m main
git push -u origin main
```

If server app checkout appears empty:

```bash
cd /srv/home-network-brain/app
git fetch origin
git checkout -B main origin/main
ls -la
```

If deploy hook says node is required:

```bash
ssh <LOCAL_SERVER_HOST>
sudo apt-get update && sudo apt-get install -y nodejs npm
cd /srv/home-network-brain/app
APP_DIR=/srv/home-network-brain/app BRANCH=main ./scripts/deploy-server.sh
ROUTER_HOST="${ROUTER_HOST:-127.0.0.1}" ROUTER_PORT="${ROUTER_PORT:-5643}" \
curl -sS "http://${ROUTER_HOST}:${ROUTER_PORT}/health"
```

If you update hook/deploy scripts in repo, reinstall hook once on server:

```bash
ssh <LOCAL_SERVER_HOST> '
chmod +x /srv/home-network-brain/app/scripts/install-server-hook.sh
BARE_REPO=/srv/git/home-network-brain.git \
APP_DIR=/srv/home-network-brain/app \
DEPLOY_BRANCHES="main" \
/srv/home-network-brain/app/scripts/install-server-hook.sh
'
```

## Debian 13 Setup Scripts

The `setup/debian13/` folder contains host setup helpers:

- `1_basics.sh`: base packages, firewall, Docker, and fail2ban.
- `2_postgres.sh`: PostgreSQL install + network allowlist.
- `3_portainer.sh`: Portainer container deployment.
- `4_minecraft_permissionings.sh`: firewall + fail2ban rules for Minecraft.
- `5_jellyfin.sh`: Jellyfin Docker setup.
- `6_Zigbee.sh`: SONOFF Zigbee 3.0 USB Dongle Plus-E + Zigbee2MQTT setup.

Zigbee setup example:

```bash
cp .secrets.template .secrets
# set MQTT_SERVER / MQTT_USER / MQTT_PASSWORD in .secrets
chmod +x setup/debian13/6_Zigbee.sh
cd setup/debian13
sudo ./6_Zigbee.sh
```

Then open Zigbee2MQTT at `http://<server-ip>:8084`.


# Home Network Brain

Local home network brain/router that routes requests from a single entrypoint to local microservices.

## MVP Status

- MVP implemented: local router on `localhost:8080` with route-based dispatch.
- MVP includes: service registry, input transformation, script adapter, HTTP adapter, `/home` UI/JSON listing, and a direct HTTP services page at `/home/services-page`.

## In-Flight Projects

- File and binary streaming response support for adapters.
- Authentication and per-service authorization policy.
- Per-service health checks and richer service discovery metadata.

## Deployment Status

- Git-driven CI/CD to local server is working.
- `git push origin main` triggers post-receive deploy + router restart.
- Deployed router default port is `5643`.

## Architecture

1. Front door route: `GET /home` and `POST /home/:service`.
2. Registry: `config/services.json` defines service type, transform rules, and adapter details.
3. Transform stage: request payload is remapped through template-based transforms.
4. Adapter stage:
- `script` executes local commands without shell interpolation.
- `http` forwards transformed payload to local microservice endpoints.
5. Response stage: adapter output is normalized and returned to caller.

## Project Layout

- `router/index.js`: HTTP router and adapter runtime.
- `config/services.json`: service registry.
- `services/test-service/run.sh`: sample script-backed service.
- `scripts/`: workspace automation scripts.

## Run

```bash
chmod +x services/test-service/run.sh
npm start
```

Then open:

- `http://127.0.0.1:8080/home` for JSON app/service listing.
- `http://127.0.0.1:8080/home` with `Accept: text/html` for a UI view.
- `http://127.0.0.1:8080/home/services-page` for the services directory HTTP page.

Note:

- Local development runs on port `8080` by default.
- Server deploy script runs on port `5643` by default.

## Quick Test

```bash
curl -sS -X POST 'http://127.0.0.1:8080/home/test-service?mode=demo' \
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

- `scripts/install-tayne-hook.sh`: installs a post-receive hook in a bare repo.
- `scripts/deploy-tayne.sh`: checks out latest `main`, restarts router with `nohup`, and writes a PID file.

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
3. Hook runs `scripts/deploy-tayne.sh` in local server app checkout.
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

cp /srv/home-network-brain/app/scripts/install-tayne-hook.sh /tmp/install-tayne-hook.sh
chmod +x /tmp/install-tayne-hook.sh
BARE_REPO=/srv/git/home-network-brain.git APP_DIR=/srv/home-network-brain/app BRANCH=main /tmp/install-tayne-hook.sh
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
APP_DIR=/srv/home-network-brain/app BRANCH=main ./scripts/deploy-tayne.sh
curl -sS http://127.0.0.1:5643/health
```

If you update hook/deploy scripts in repo, reinstall hook once on server:

```bash
ssh <LOCAL_SERVER_HOST> '
chmod +x /srv/home-network-brain/app/scripts/install-tayne-hook.sh
BARE_REPO=/srv/git/home-network-brain.git \
APP_DIR=/srv/home-network-brain/app \
DEPLOY_BRANCHES="main" \
/srv/home-network-brain/app/scripts/install-tayne-hook.sh
'
```


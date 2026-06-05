# Scripts Overview

- `bootstrap-workspace.sh`: Prepares this machine for the workspace and ensures the workspace watcher is running.
- `deploy-server.sh`: Deploys latest code to the server app checkout and restarts the router process.
- `install-server-hook.sh`: Installs a `post-receive` git hook in the bare repo to trigger deploys on push.
- `start-router.sh`: Loads optional secrets, sets host/port env vars, and starts `router/index.js`.
- `update-workspace.sh`: Updates only the `folders` list in the `.code-workspace` file while preserving other config.
- `watch-workspace.sh`: Watches directory changes and reruns `update-workspace.sh` using inotify, entr, or polling.

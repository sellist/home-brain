# Services and Router Integration

This document explains how services are connected to the home network brain router, how requests are transformed, and how adapter responses are returned.

## Overview

The router is the single entrypoint for service calls.

- Runtime entrypoint: `router/index.js`
- Service registry: `config/services.json`
- Service endpoint pattern: `/home/:service` (any HTTP method, commonly `POST`)

At runtime, the router loads service definitions from `config/services.json`, finds the service by route name, optionally transforms the request payload, executes the configured adapter, and returns the normalized response.

## Request Lifecycle

1. Client sends a request to `/home/:service` (typically `POST`).
2. Router loads registry and resolves `:service` by `route`.
3. Router parses query params and request body.
4. Router normalizes input:
- JSON body becomes `payload`.
- Empty body becomes `{}`.
- Non-JSON body becomes `{ "raw": "..." }`.
5. Optional input transform runs (`transform.input.template`).
6. Router executes adapter based on `type`:
- `script`: executes a local command.
- `http`: forwards to a target HTTP endpoint.
7. Adapter result is normalized and sent back.

## Built-In Router Endpoints

- `GET /health`
Returns `{ "ok": true }`.

- `GET /home`
Returns JSON with registered services and top-level local directories.
If the `Accept` header includes `text/html`, returns an HTML page.

- `GET /home/services-page`
Returns an HTML list of folders in `services/`.

- `/home/:service` (any HTTP method)
Invokes a configured service adapter.

## Registry Format (`config/services.json`)

Each service is defined under `services[]`.

Common fields:

- `route`: path segment used in `/home/:service`
- `type`: `script` or `http`
- `description`: optional human-readable summary
- `transform.input.template`: optional template map for request shaping
- `security.timeoutMs`: used by script adapter timeout (default 15000)

### Example: Script Service

```json
{
  "route": "test-service",
  "type": "script",
  "description": "Sample local script adapter that echoes transformed payload.",
  "transform": {
    "input": {
      "template": {
        "requestId": "{{headers.x-request-id}}",
        "name": "{{body.name}}",
        "mode": "{{query.mode}}",
        "raw": "{{body.raw}}"
      }
    }
  },
  "script": {
    "command": "./services/test-service/run.sh",
    "argsTemplate": ["--service", "test-service"],
    "stdin": "json"
  },
  "security": {
    "timeoutMs": 15000
  }
}
```

### Example: HTTP Service

```json
{
  "route": "example-http",
  "type": "http",
  "description": "Example HTTP adapter definition for a local microservice.",
  "http": {
    "target": "http://127.0.0.1:5643/home/test-service",
    "method": "POST",
    "headers": {
      "x-home-router": "home-network-brain"
    }
  }
}
```

## Transform Templates

Transforms use `{{token.path}}` placeholders.

Available template roots:

- `body`: normalized request body
- `method`: HTTP method
- `headers`: request headers
- `query`: URL query params
- `path`: request path

If a token resolves to an object, it is stringified.
If a token is missing, it resolves to an empty string.

## Script Adapter Details

Required:

- `script.command`: path to executable (resolved from repository root)

Optional:

- `script.argsTemplate`: template-based argv list
- `script.envTemplate`: template-based environment variables
- `script.stdin`:
- `json`: writes transformed input as JSON to stdin
- `raw`: writes raw request body string to stdin

Behavior:

- Runs without shell interpolation (`shell: false`).
- Uses `security.timeoutMs` (or 15000ms default), then kills process.
- Reads stdout/stderr and parses stdout JSON when possible.
- If script exits non-zero, router returns `502` with error details.
- Adds response header: `x-home-adapter: script`.

Accepted script output formats:

1. Plain JSON/object output
Router returns status `200` with parsed JSON body.

2. Envelope format

```json
{
  "status": 201,
  "headers": {
    "content-type": "application/json"
  },
  "body": {
    "ok": true
  }
}
```

If output includes a top-level `body`, router treats it as an envelope and uses provided `status`/`headers`.

## HTTP Adapter Details

Required:

- `http.target`: absolute URL

Optional:

- `http.method`: defaults to incoming request method
- `http.headers`: merged into outgoing headers

Behavior:

- Sends transformed input as JSON body.
- Default outgoing header includes `content-type: application/json`.
- Parses JSON response bodies when `content-type` indicates JSON; otherwise uses text.
- Adds response header: `x-home-adapter: http`.

## Error Cases

- Unknown route: `404 { "error": "service not found: <route>" }`
- Unsupported service type: `500`
- Missing adapter config (for example, no script command or http target): `500`
- Script failure (non-zero exit): `502` with stderr/stdout details
- Unhandled router exception: `500 { "error": "router failure", "detail": "..." }`

## Adding a New Service

1. Add a service object to `config/services.json` with a unique `route`.
2. Choose adapter type:
- `script`: add executable in `services/<name>/` and set `script.command`.
- `http`: point `http.target` to local service endpoint.
3. Add `transform.input.template` only if payload remapping is needed.
4. Start router (`npm start`) and test via `/home/<route>` (commonly `POST`).
5. Verify service appears in `GET /home` output.

## Example End-to-End Call

```bash
export HOST="${HOST:-127.0.0.1}"
export PORT="${PORT:-8080}"
curl -sS -X POST "http://${HOST}:${PORT}/home/test-service?mode=demo" \
  -H 'content-type: application/json' \
  -H 'x-request-id: req-123' \
  -d '{"name":"kitchen-sensor"}'
```

Expected response shape:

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
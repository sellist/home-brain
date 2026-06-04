#!/usr/bin/env node
"use strict";

const http = require("http");
const fsp = require("fs/promises");
const path = require("path");
const { spawn } = require("child_process");

const PORT = Number(process.env.PORT || 8080);
const HOST = process.env.HOST || "127.0.0.1";
const REPO_ROOT = path.resolve(__dirname, "..");
const REGISTRY_PATH = path.join(REPO_ROOT, "config", "services.json");

function sendJson(res, statusCode, payload, extraHeaders = {}) {
  const body = JSON.stringify(payload, null, 2);
  res.writeHead(statusCode, {
    "Content-Type": "application/json; charset=utf-8",
    "Content-Length": Buffer.byteLength(body),
    ...extraHeaders,
  });
  res.end(body);
}

function sendText(res, statusCode, text, extraHeaders = {}) {
  res.writeHead(statusCode, {
    "Content-Type": "text/plain; charset=utf-8",
    "Content-Length": Buffer.byteLength(text),
    ...extraHeaders,
  });
  res.end(text);
}

function sendHtml(res, statusCode, html, extraHeaders = {}) {
  res.writeHead(statusCode, {
    "Content-Type": "text/html; charset=utf-8",
    "Content-Length": Buffer.byteLength(html),
    ...extraHeaders,
  });
  res.end(html);
}

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/\"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function getByPath(obj, dottedPath) {
  if (!dottedPath) return undefined;
  const parts = dottedPath.split(".");
  let cursor = obj;
  for (const part of parts) {
    if (cursor == null || typeof cursor !== "object") return undefined;
    cursor = cursor[part];
  }
  return cursor;
}

function applyTemplate(value, context) {
  if (typeof value !== "string") return value;
  return value.replace(/\{\{\s*([^}]+?)\s*\}\}/g, (_, token) => {
    const tokenValue = getByPath(context, token.trim());
    if (tokenValue == null) return "";
    if (typeof tokenValue === "object") return JSON.stringify(tokenValue);
    return String(tokenValue);
  });
}

function renderMap(input, context) {
  if (Array.isArray(input)) {
    return input.map((item) => renderMap(item, context));
  }
  if (input && typeof input === "object") {
    const out = {};
    for (const [key, value] of Object.entries(input)) {
      out[key] = renderMap(value, context);
    }
    return out;
  }
  return applyTemplate(input, context);
}

async function loadRegistry() {
  const raw = await fsp.readFile(REGISTRY_PATH, "utf8");
  const parsed = JSON.parse(raw);
  const services = parsed.services || [];
  const byRoute = new Map();
  for (const svc of services) {
    byRoute.set(svc.route, svc);
  }
  return { services, byRoute };
}

async function readBody(req) {
  const chunks = [];
  for await (const chunk of req) {
    chunks.push(chunk);
  }
  const raw = Buffer.concat(chunks).toString("utf8");
  let json = null;
  if (raw.length > 0) {
    try {
      json = JSON.parse(raw);
    } catch {
      json = null;
    }
  }
  return { raw, json };
}

function normalizePayload(body) {
  if (body.json && typeof body.json === "object") return body.json;
  if (body.raw.length === 0) return {};
  return { raw: body.raw };
}

function buildTransformContext(reqContext) {
  return {
    body: reqContext.payload,
    method: reqContext.method,
    headers: reqContext.headers,
    query: reqContext.query,
    path: reqContext.path,
  };
}

function runInputTransform(service, reqContext) {
  const transform = service.transform && service.transform.input;
  if (!transform) {
    return reqContext.payload;
  }
  const context = buildTransformContext(reqContext);
  if (transform.template) {
    return renderMap(transform.template, context);
  }
  return reqContext.payload;
}

function parseQuery(urlObj) {
  const query = {};
  for (const [k, v] of urlObj.searchParams.entries()) {
    query[k] = v;
  }
  return query;
}

function isAdapterEnvelope(payload) {
  if (!payload || typeof payload !== "object" || Array.isArray(payload)) {
    return false;
  }
  return Object.prototype.hasOwnProperty.call(payload, "body");
}

function runScriptAdapter(service, input, reqContext) {
  return new Promise((resolve, reject) => {
    const command = service.script && service.script.command;
    if (!command) {
      reject(new Error("script command is required"));
      return;
    }

    const timeoutMs = (service.security && service.security.timeoutMs) || 15000;
    const commandPath = path.resolve(REPO_ROOT, command);
    const templateContext = {
      body: input,
      query: reqContext.query,
      headers: reqContext.headers,
      method: reqContext.method,
      path: reqContext.path,
    };

    const argsTemplate = (service.script && service.script.argsTemplate) || [];
    const args = argsTemplate.map((arg) => applyTemplate(arg, templateContext));

    const env = { PATH: process.env.PATH || "" };
    const envTemplate = (service.script && service.script.envTemplate) || {};
    for (const [key, value] of Object.entries(envTemplate)) {
      env[key] = applyTemplate(value, templateContext);
    }

    const child = spawn(commandPath, args, {
      cwd: REPO_ROOT,
      env,
      shell: false,
      stdio: ["pipe", "pipe", "pipe"],
    });

    let stdout = "";
    let stderr = "";

    const timeout = setTimeout(() => {
      child.kill("SIGKILL");
    }, timeoutMs);

    child.stdout.on("data", (chunk) => {
      stdout += chunk.toString("utf8");
    });
    child.stderr.on("data", (chunk) => {
      stderr += chunk.toString("utf8");
    });

    child.on("error", (err) => {
      clearTimeout(timeout);
      reject(err);
    });

    child.on("close", (code) => {
      clearTimeout(timeout);
      let parsed;
      try {
        parsed = JSON.parse(stdout);
      } catch {
        parsed = null;
      }

      if (code !== 0) {
        resolve({
          status: 502,
          headers: { "x-home-adapter": "script" },
          body: {
            error: "script execution failed",
            exitCode: code,
            stderr: stderr.trim(),
            stdout: stdout.trim(),
          },
        });
        return;
      }

      if (isAdapterEnvelope(parsed)) {
        resolve({
          status: typeof parsed.status === "number" ? parsed.status : 200,
          headers: {
            "x-home-adapter": "script",
            ...(parsed.headers && typeof parsed.headers === "object" ? parsed.headers : {}),
          },
          body: parsed.body,
        });
        return;
      }

      resolve({
        status: 200,
        headers: { "x-home-adapter": "script" },
        body: parsed || { output: stdout.trim() },
      });
    });

    const stdinMode = service.script && service.script.stdin;
    if (stdinMode === "json") {
      child.stdin.write(JSON.stringify(input));
    } else if (stdinMode === "raw") {
      child.stdin.write(reqContext.rawBody || "");
    }
    child.stdin.end();
  });
}

async function runHttpAdapter(service, input, reqContext) {
  const target = service.http && service.http.target;
  if (!target) {
    throw new Error("http target is required");
  }

  const resolvedTarget = /^https?:\/\//i.test(target)
    ? target
    : new URL(target, `http://${reqContext.headers.host || `${HOST}:${PORT}`}`).toString();

  const method = (service.http && service.http.method) || reqContext.method;
  const headers = {
    "content-type": "application/json",
    ...(service.http && service.http.headers ? service.http.headers : {}),
  };

  const response = await fetch(resolvedTarget, {
    method,
    headers,
    body: JSON.stringify(input),
  });

  const contentType = response.headers.get("content-type") || "";
  let body;
  if (contentType.includes("application/json")) {
    body = await response.json();
  } else {
    body = await response.text();
  }

  return {
    status: response.status,
    headers: {
      "x-home-adapter": "http",
      "content-type": contentType || "application/json; charset=utf-8",
    },
    body,
  };
}

function toHtmlHomePage(services, localDirs) {
  const rows = services
    .map((s) => {
      const safeRoute = escapeHtml(s.route);
      const safeType = escapeHtml(s.type);
      const href = `/home/${encodeURIComponent(s.route)}`;
      return `<li><strong><a href="${href}">${safeRoute}</a></strong> <em>(${safeType})</em><br/><code>GET ${href}</code> | <code>POST ${href}</code></li>`;
    })
    .join("\n");

  const dirRows = localDirs
    .map((d) => `<li><code>${d}</code></li>`)
    .join("\n");

  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Home Network Brain</title>
  <style>
    body { font-family: "Iosevka", "JetBrains Mono", monospace; margin: 0; background: linear-gradient(120deg, #f3efe2, #d6e8f2); color: #101418; }
    .wrap { max-width: 900px; margin: 0 auto; padding: 32px 20px 60px; }
    h1 { margin: 0 0 8px; font-size: 2rem; }
    p { margin: 0 0 24px; }
    .panel { background: rgba(255,255,255,0.85); border: 1px solid #9eb8c5; border-radius: 14px; padding: 18px; margin-bottom: 16px; }
    ul { margin: 10px 0 0 18px; }
    code { background: #f4f7f8; border: 1px solid #d6dde0; padding: 1px 6px; border-radius: 6px; }
  </style>
</head>
<body>
  <div class="wrap">
    <h1>Home Network Brain Router</h1>
    <p>Route traffic through <code>/home/:service</code> to local adapters.</p>
    <div class="panel">
      <h2>Registered Services</h2>
      <ul>${rows}</ul>
    </div>
    <div class="panel">
      <h2>Local App Directories</h2>
      <ul>${dirRows}</ul>
    </div>
  </div>
</body>
</html>`;
}

function toHtmlServicesPage(serviceDirs) {
  const rows = serviceDirs
    .map((name) => {
      const safeName = escapeHtml(name);
      const href = `/home/${encodeURIComponent(name)}`;
      return `<li><a href="${href}"><code>${safeName}</code></a></li>`;
    })
    .join("\n");

  const bodyRows = rows || "<li><em>No services found</em></li>";

  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>Services Folder Index</title>
  <style>
    body { font-family: "Iosevka", "JetBrains Mono", monospace; margin: 0; background: linear-gradient(120deg, #f7f6ee, #d9eaf4); color: #121416; }
    .wrap { max-width: 760px; margin: 0 auto; padding: 36px 20px 64px; }
    h1 { margin: 0 0 8px; }
    p { margin: 0 0 20px; }
    .panel { background: rgba(255,255,255,0.85); border: 1px solid #a8c0cb; border-radius: 12px; padding: 16px; }
    ul { margin: 10px 0 0 18px; }
    code { background: #eff4f7; border: 1px solid #d4dee4; border-radius: 6px; padding: 1px 6px; }
  </style>
</head>
<body>
  <div class="wrap">
    <h1>Services Directory</h1>
    <p>HTTP page listing folders in the <code>services/</code> directory.</p>
    <div class="panel">
      <ul>${bodyRows}</ul>
    </div>
  </div>
</body>
</html>`;
}

async function getLocalDirectories() {
  const entries = await fsp.readdir(REPO_ROOT, { withFileTypes: true });
  return entries
    .filter((e) => e.isDirectory())
    .map((e) => e.name)
    .filter((name) => !name.startsWith("."))
    .sort();
}

async function getServiceDirectories() {
  const servicesRoot = path.join(REPO_ROOT, "services");
  const entries = await fsp.readdir(servicesRoot, { withFileTypes: true });
  return entries
    .filter((e) => e.isDirectory())
    .map((e) => e.name)
    .filter((name) => !name.startsWith("."))
    .sort();
}

function notFound(res) {
  sendJson(res, 404, { error: "not found" });
}

const server = http.createServer(async (req, res) => {
  const urlObj = new URL(req.url, `http://${req.headers.host || "localhost"}`);
  const method = (req.method || "GET").toUpperCase();

  try {
    if (method === "GET" && urlObj.pathname === "/health") {
      sendJson(res, 200, { ok: true });
      return;
    }

    if (method === "GET" && urlObj.pathname === "/home") {
      const registry = await loadRegistry();
      const localDirs = await getLocalDirectories();
      const accept = req.headers.accept || "";
      if (accept.includes("text/html")) {
        sendHtml(res, 200, toHtmlHomePage(registry.services, localDirs));
        return;
      }
      sendJson(res, 200, {
        message: "Home network brain router",
        services: registry.services.map((s) => ({ route: s.route, type: s.type, description: s.description })),
        localDirectories: localDirs,
      });
      return;
    }

    if (method === "POST" && urlObj.pathname === "/echo") {
      const body = await readBody(req);
      const payload = body.json && typeof body.json === "object"
        ? body.json
        : (body.raw.length > 0 ? { raw: body.raw } : {});

      sendJson(res, 200, {
        service: "http-echo",
        adapter: "http",
        method,
        path: urlObj.pathname,
        received: payload,
      });
      return;
    }

    if (method === "GET" && urlObj.pathname === "/home/services-page") {
      const serviceDirs = await getServiceDirectories();
      sendHtml(res, 200, toHtmlServicesPage(serviceDirs));
      return;
    }

    if (!urlObj.pathname.startsWith("/home/")) {
      notFound(res);
      return;
    }

    const routeName = urlObj.pathname.slice("/home/".length);
    if (!routeName) {
      notFound(res);
      return;
    }

    const registry = await loadRegistry();
    const service = registry.byRoute.get(routeName);
    if (!service) {
      sendJson(res, 404, { error: `service not found: ${routeName}` });
      return;
    }

    const body = await readBody(req);
    const reqContext = {
      method,
      headers: req.headers,
      query: parseQuery(urlObj),
      path: urlObj.pathname,
      payload: normalizePayload(body),
      rawBody: body.raw,
    };

    const transformedInput = runInputTransform(service, reqContext);
    let adapterResult;

    if (service.type === "script") {
      adapterResult = await runScriptAdapter(service, transformedInput, reqContext);
    } else if (service.type === "http") {
      adapterResult = await runHttpAdapter(service, transformedInput, reqContext);
    } else {
      sendJson(res, 500, { error: `unsupported service type: ${service.type}` });
      return;
    }

    const contentType = (adapterResult.headers && adapterResult.headers["content-type"]) || "application/json; charset=utf-8";
    if (typeof adapterResult.body === "string") {
      sendText(res, adapterResult.status || 200, adapterResult.body, {
        ...adapterResult.headers,
        "content-type": contentType,
      });
      return;
    }

    sendJson(res, adapterResult.status || 200, adapterResult.body, adapterResult.headers || {});
  } catch (error) {
    sendJson(res, 500, {
      error: "router failure",
      detail: error && error.message ? error.message : String(error),
    });
  }
});

server.listen(PORT, HOST, () => {
  process.stdout.write(`home-network-brain listening on http://${HOST}:${PORT}\n`);
});

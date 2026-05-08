# Caddy URL Proxy & Endpoint Mapper

![License](https://img.shields.io/badge/license-GPL--3.0-red?style=flat-square)
![Contributions](https://img.shields.io/badge/contributions-welcome-orange?style=flat-square)

*Other languages: [Русский](langs/ru/README.md) | [Español](langs/es/README.md) | [中文](langs/zh/README.md)*

This project is a lightweight proxy server based on [Caddy](https://caddyserver.com/) running in Docker. The main purpose of the project is flexible mapping (redirection and rewriting) of URL endpoints to your backends.

In particular, the server is configured to bring requests to a uniform standard and securely proxy them to your internal services (for example, via `host.docker.internal`).

## Why is this needed?

During the development, integration, or migration of various APIs, there is often an issue with clients expecting different URL formats than what your backend provides. For example:
* Legacy clients hit `/api/v1/users`, but your new backend has moved to `/api/v2/users`.
* You need to redirect a specific endpoint `/webhook/old` to `/webhooks/new`.
* You want to quickly serve static mock responses (e.g., `200 OK` for `/ping` or `/health`) without adding unnecessary load to your main backend.

This project allows you to configure all these routing rules in one place using a convenient CLI wrapper, without having to dive into the syntax of `Caddyfile`.

## 📖 Typical Use Cases (Example Workflow)

Let's imagine you just downloaded this repository and want to set up endpoint mapping for your application. Your backend is running on port `8080`, and you want the proxy to listen on port `3000`.

Here is what your initial setup directly from your terminal would look like:

```bash
# 1. First, setup the ports (proxy listens on 3000, backend is on 8080)
./caddy-manage.sh set-host-port 3000
./caddy-manage.sh set-app-port 8080

# 2. Start the project (containers will be downloaded and run in the background)
./caddy-manage.sh start

# 3. Add a mock response for a Healthcheck
# Now, any GET /health_check request will return JSON without hitting the backend
./caddy-manage.sh add-response /health_check 200 '{ "status": "all systems green" }'

# 4. Add a redirection for a legacy API
# All requests with /api/v1/ (e.g. /api/v1/users) will be redirected to /api/v2/
./caddy-manage.sh add-subroute /api/v1 /api/v2

# 5. Apply our new rules! 
# This command will generate the Caddyfile and restart the proxy
./caddy-manage.sh build-caddyfile

# (Optional) Check the currently active rules:
./caddy-manage.sh rules-list
```

## 🛠 Configuration (`proxy-rules.conf`)

You no longer need to manually edit the `Caddyfile`. Just add rules to `proxy-rules.conf` or use the built-in commands!
Three types of instructions are supported: `route` (1-to-1), `subroute` (path prefix replacement for all sub-links), and `response` (mocks).
Then run `./caddy-manage.sh build-caddyfile`, and the `Caddyfile` will naturally be generated!

## 🚀 Management (`caddy-manage.sh`)

To make it easier to work with Docker containers and manage configuration, a powerful script `caddy-manage.sh` has been written.

### Basic Commands:

* `./caddy-manage.sh start` — start the proxy.
* `./caddy-manage.sh stop` — temporarily stop the proxy containers.
* `./caddy-manage.sh restart` — restart the proxy (**needed to apply changes from the generated Caddyfile**).
* `./caddy-manage.sh deploy` — rebuild and redeploy the containers (when you change ports or modify `docker-compose.yml`).
* `./caddy-manage.sh undeploy` — completely remove the containers.
* `./caddy-manage.sh logs` — stream server logs in real time.
* `./caddy-manage.sh status` — check the status of the running container.
* `./caddy-manage.sh help` — get help right in the terminal.

### Mapping Configuration Commands (Dynamic Generation):
* `./caddy-manage.sh rules-list` — shows the list of all current rules with their line numbers.
* `./caddy-manage.sh delete-rule 3` — deletes the rule at line #3 (requires running `build-caddyfile`).
* `./caddy-manage.sh delete-all-rules` — completely clears all custom routing rules.
* `./caddy-manage.sh add-route /api/tags /v1/models` — exact redirect of a specific path to another.
* `./caddy-manage.sh add-subroute /chat /v1/chat` — replaces part of the path prefix (e.g. `/chat/completions` becomes `/v1/chat/completions`).
* `./caddy-manage.sh add-response /api/version 200 '{ "version": "1.0" }'` — adds a rule to return a mock (static) response without hitting the backend.
* `./caddy-manage.sh set-host-port 1234` — updates the external port (listening port). Changes take effect through `deploy`.
* `./caddy-manage.sh set-app-port 1235` — updates the internal port (where proxy routes the traffic).
* `./caddy-manage.sh build-caddyfile` — **GENERATES** the `Caddyfile` based on your rules and restarts the proxy!

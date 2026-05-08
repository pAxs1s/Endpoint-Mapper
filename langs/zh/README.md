# Caddy URL Proxy & Endpoint Mapper

![License](https://img.shields.io/badge/license-GPL--3.0-red?style=flat-square)
![Contributions](https://img.shields.io/badge/contributions-welcome-orange?style=flat-square)

*Other languages: [English](../../README.md) | [Русский](../ru/README.md) | [Español](../es/README.md)*

本项目是一个基于 [Caddy](https://caddyserver.com/) 并运行在 Docker 中的轻量级代理服务器。项目的主要任务是将 URL 客户端请求灵活地映射（重定向和重写）到您的后端。

特别是，服务器配置为将请求标准化并安全地将它们代理到您的内部服务（例如，通过 `host.docker.internal`）。

## 为什么需要它？

在开发、集成或迁移各种 API 时，经常会遇到客户端请求路径与您的后端不匹配的问题。例如：
* 旧客户端向 `/api/v1/users` 发送请求，而新后端已迁移到 `/api/v2/users`。
* 需要将特定端点 `/webhook/old` 重定向到 `/webhooks/new`。
* 需要快速提供静态 mock 响应（例如为 `/ping` 或 `/health` 返回 `200 OK`），以免不必要地增加主后端的负载。

该项目允许您在一个地方使用方便的命令行实用程序配置所有这些路由规则，而无需深入研究 `Caddyfile` 语法。

## 📖 典型使用场景 (工作示例)

假设您刚下载此存储库，并希望为您的应用程序配置地址映射。您的后端在端口 `8080` 上运行，而您希望将代理挂在端口 `3000` 上。

以下是您在终端中第一次启动和设置的过程：

```bash
# 1. 首先配置端口（代理监听 3000 端口，后端接收 8080 端口）
./caddy-manage.sh set-host-port 3000
./caddy-manage.sh set-app-port 8080

# 2. 启动项目（将在后台下载并启动容器）
./caddy-manage.sh start

# 3. 为健康检查添加 mock 响应
# 现在对于 GET /health_check，将返回 JSON 而无需访问后端
./caddy-manage.sh add-response /health_check 200 '{ "status": "all systems green" }'

# 4. 添加旧 API 的重定向
# 所有来自 /api/v1/ 的请求（例如 /api/v1/users）将转发到 /api/v2/
./caddy-manage.sh add-subroute /api/v1 /api/v2

# 5. 应用我们的规则！
# 此命令将生成 Caddyfile 并重启代理
./caddy-manage.sh build-caddyfile

# (可选) 查看当前处于活动状态的规则：
./caddy-manage.sh rules-list
```

## 🛠 配置 (`proxy-rules.conf`)

您不再需要手动编辑 `Caddyfile`。只需在 `proxy-rules.conf` 中添加规则或使用内置命令！
支持 3 种类型的命令：`route`（一对一映射），`subroute`（替换所有子路径的前缀），`response`（mock 静态响应）。
然后运行 `./caddy-manage.sh build-caddyfile`，程序就会自动生成 `Caddyfile`！

## 🚀 管理控制 (`caddy-manage.sh`)

编写了功能强大的 `caddy-manage.sh` 脚本，可方便地管理 docker 容器和配置。

### 基本命令：

* `./caddy-manage.sh start` — 启动代理。
* `./caddy-manage.sh stop` — 暂停代理容器。
* `./caddy-manage.sh restart` — 重启服务器（**应用汇编后的 Caddyfile 的更改**）。
* `./caddy-manage.sh deploy` — 重新构建和重新部署容器（如果在 `docker-compose.yml` 更改了端口）。
* `./caddy-manage.sh undeploy` — 完全移除容器和网络。
* `./caddy-manage.sh logs` — 实时查看服务器日志。
* `./caddy-manage.sh status` — 检查正在运行的容器的状态。
* `./caddy-manage.sh help` — 直接在终端获取帮助页面。

### 映射配置命令 (动态生成):
* `./caddy-manage.sh rules-list` — 显示所有当前规则列表及其行号。
* `./caddy-manage.sh delete-rule 3` — 删除第 3 行对应的规则（需要执行 `build-caddyfile`）。
* `./caddy-manage.sh delete-all-rules` — 完全清除所有自定义重定向规则。
* `./caddy-manage.sh add-route /api/tags /v1/models` — 将某个特定路径精确重定向到另一个路径。
* `./caddy-manage.sh add-subroute /chat /v1/chat` — 替换部分路径前缀（例如 `/chat/completions` 将变为 `/v1/chat/completions`）。
* `./caddy-manage.sh add-response /api/version 200 '{ "version": "1.0" }'` — 添加直接返回静态内容规则，不往后端查询。
* `./caddy-manage.sh set-host-port 1234` — 更新外部端口（外部请求发入的源）。应用需通过 `deploy` 命令。
* `./caddy-manage.sh set-app-port 1235` — 更新内部端口（发请求给后端的端口）。
* `./caddy-manage.sh build-caddyfile` — **根据您的规则生成** `Caddyfile` 并重启代理服务器！

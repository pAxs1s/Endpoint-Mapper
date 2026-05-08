# Caddy URL Proxy & Endpoint Mapper

![License](https://img.shields.io/badge/license-GPL--3.0-red?style=flat-square)
![Contributions](https://img.shields.io/badge/contributions-welcome-orange?style=flat-square)

*Other languages: [English](../../README.md) | [Русский](../ru/README.md) | [中文](../zh/README.md)*

Este proyecto es un servidor proxy ligero basado en [Caddy](https://caddyserver.com/) y ejecutado en Docker. Su objetivo principal es el mapeo flexible (redirección y reescritura) de endpoints URL hacia tus backends.

En particular, el servidor está configurado para unificar las peticiones bajo un mismo estándar y redirigirlas de forma segura a tus servicios internos (por ejemplo, a través de `host.docker.internal`).

## ¿Por qué es necesario?

Durante el desarrollo, la integración o la migración de diversas APIs, a menudo ocurre que las URLs esperadas por los clientes no coinciden con las del backend. Por ejemplo:
* Clientes antiguos hacen peticiones a `/api/v1/users`, mientras que el nuevo backend se ha movido a `/api/v2/users`.
* Es necesario redirigir un endpoint específico `/webhook/old` a `/webhooks/new`.
* Se requiere entregar rápidamente respuestas estáticas de prueba (mock) (por ejemplo, un `200 OK` para `/ping` o `/health`), sin sobrecargar el backend principal.

Este proyecto permite configurar todas estas reglas de enrutamiento en un solo lugar utilizando una cómoda utilidad de consola, sin necesidad de aprender la sintaxis del `Caddyfile`.

## 📖 Casos de uso típicos (Ejemplo de funcionamiento)

Imaginemos que acabas de clonar este repositorio y deseas configurar el mapeo de direcciones para tu aplicación. Tu backend se ejecuta en el puerto `8080` y quieres configurar el proxy en el puerto `3000`.

Aquí tienes cómo se vería la primera ejecución y configuración directamente en la terminal:

```bash
# 1. Primero, configuramos los puertos (el proxy escuchará en 3000, el backend en 8080)
./caddy-manage.sh set-host-port 3000
./caddy-manage.sh set-app-port 8080

# 2. Iniciamos el proyecto (los contenedores se descargarán y se ejecutarán en segundo plano)
./caddy-manage.sh start

# 3. Agregamos una respuesta estática (mock) para el Healthcheck
# Ahora, en un GET /health_check se devolverá un JSON sin consultar al backend
./caddy-manage.sh add-response /health_check 200 '{ "status": "all systems green" }'

# 4. Añadimos una redirección para la API obsoleta
# Todas las peticiones con /api/v1/ (por ejemplo /api/v1/users) irán a /api/v2/
./caddy-manage.sh add-subroute /api/v1 /api/v2

# 5. ¡Aplicamos nuestras reglas! 
# Este comando generará el Caddyfile y reiniciará el proxy
./caddy-manage.sh build-caddyfile

# (Opcional) Veamos qué reglas están activas actualmente:
./caddy-manage.sh rules-list
```

## 🛠 Configuración (`proxy-rules.conf`)

Ya no es necesario editar manualmente el `Caddyfile`. ¡Añade tus reglas en `proxy-rules.conf` o utiliza los comandos integrados!
Se soportan 3 tipos de instrucciones: `route` (1-a-1), `subroute` (reemplazo de la ruta inicial para todos los sub-endpoints), `response` (mocks/estáticos).
Luego, ejecuta `./caddy-manage.sh build-caddyfile`, ¡y el `Caddyfile` se generará automáticamente!

## 🚀 Administración (`caddy-manage.sh`)

Para que sea fácil trabajar con los contenedores de Docker y gestionar la configuración, se ha desarrollado el potente script `caddy-manage.sh`.

### Comandos básicos:

* `./caddy-manage.sh start` — inicia el proxy.
* `./caddy-manage.sh stop` — detiene temporalmente los contenedores del proxy.
* `./caddy-manage.sh restart` — reinicia el servidor (**para aplicar los cambios del Caddyfile generado**).
* `./caddy-manage.sh deploy` — reconstruye y vuelve a desplegar los contenedores (al cambiar los puertos o en el mismo `docker-compose.yml`).
* `./caddy-manage.sh undeploy` — elimina por completo los contenedores.
* `./caddy-manage.sh logs` — muestra los logs del servidor en tiempo real.
* `./caddy-manage.sh status` — muestra el estado del contenedor en ejecución.
* `./caddy-manage.sh help` — muestra la ayuda directamente en la terminal.

### Comandos de configuración de mapeo (Construcción dinámica):
* `./caddy-manage.sh rules-list` — muestra la lista de todas las reglas actuales junto con sus números de línea.
* `./caddy-manage.sh delete-rule 3` — elimina la regla ubicada en la tercera línea (requiere ejecutar `build-caddyfile`).
* `./caddy-manage.sh delete-all-rules` — borra todas las reglas personalizadas de redirección.
* `./caddy-manage.sh add-route /api/tags /v1/models` — redirige una ruta específica exacta a otra.
* `./caddy-manage.sh add-subroute /chat /v1/chat` — reemplaza una base de la ruta (por ejemplo, `/chat/completions` pasará a ser `/v1/chat/completions`).
* `./caddy-manage.sh add-response /api/version 200 '{ "version": "1.0" }'` — añade una regla para entregar una respuesta estática (mock) sin ir al backend.
* `./caddy-manage.sh set-host-port 1234` — actualiza el puerto externo (puerto de escucha). Los cambios se aplican con la orden `deploy`.
* `./caddy-manage.sh set-app-port 1235` — actualiza el puerto interno (a dónde se mandan las peticiones en el backend).
* `./caddy-manage.sh build-caddyfile` — **¡GENERA** el `Caddyfile` con tus reglas y reinicia el proxy!

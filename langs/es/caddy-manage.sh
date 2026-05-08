#!/usr/bin/env bash

set -euo pipefail

export SCRIPT_LANG="es"
if [ -z "${_REDIRECTED:-}" ]; then
    TARGET_LANG="en"
    if [ -f .env ]; then
        TARGET_LANG=$(grep -E '^LANG=' .env | cut -d= -f2 | tr -d '"' | tr -d "'" || true)
        [ -z "$TARGET_LANG" ] && TARGET_LANG="en"
    fi
    
    if [ "$TARGET_LANG" != "$SCRIPT_LANG" ]; then
        if [ "$TARGET_LANG" = "en" ]; then
            TARGET_SCRIPT="./caddy-manage.sh"
        else
            TARGET_SCRIPT="./langs/$TARGET_LANG/caddy-manage.sh"
        fi
        
        if [ -x "$TARGET_SCRIPT" ]; then
            export _REDIRECTED=1
            exec "$TARGET_SCRIPT" "$@"
        fi
    fi
fi


print_help() {
    echo "Uso: ./caddy-manage.sh [COMANDO] [ARGUMENTOS...]"
    echo ""
    echo "Script de administración para caddy-docker-proxy."
    echo ""
    echo "Comandos básicos:"
    echo "  start                       Iniciar el proyecto"
    echo "  stop                        Detener los contenedores"
    echo "  restart                     Reiniciar los contenedores del proxy"
    echo "  deploy                      Desplegar/Redesplegar (al cambiar docker-compose.yml o el puerto .env)"
    echo "  undeploy                    Eliminar contenedores y red"
    echo "  logs                        Ver los registros (logs)"
    echo "  status                      Mostrar el estado del contenedor"
    echo ""
    echo "Gestión de mapeo (Generación automática de Caddyfile):"
    echo "  rules-list                  Mostrar reglas actuales con sus números de línea"
        echo "  set-path-prefix <prefix>    Establecer o actualizar el prefijo de ruta global en proxy-rules.conf"
    echo "  add-route <in> <out>        Añadir una ruta estricta (ej. /api/tags -> /v1/models)"
    echo "  add-subroute <in> <out>     Añadir reemplazo de subruta (ej. /chat -> /v1/chat)"
    echo "  add-response <path> <code>  Añadir una respuesta mock estática (ej. /version 200 { \"version\": \"1.0\" })"
    echo "  delete-rule <number>        Eliminar una regla por su número (obtener el número de rules-list)"
    echo "  delete-all-rules            Eliminar TODAS las reglas"
    echo "  set-host-port <port>        Cambiar el puerto externo que escucha el proxy (por defecto 1234)"
    echo "  set-app-port <port>         Cambiar el puerto del backend a donde se envían las peticiones (por defecto 1235)"
    echo "  build-caddyfile             Generar el Caddyfile desde proxy-rules.conf y reiniciar Caddy"
    echo ""
    echo "  lang-list                   Mostrar idiomas disponibles
  set-lang <lang>             Cambiar idioma del CLI (en, ru, es, zh...)"
    echo "  help                        Mostrar este mensaje"
}

update_env() {
    local key=$1
    local val=$2
    touch .env
    if grep -q "^${key}=" .env; then
        sed "s|^${key}=.*|${key}=${val}|" .env > .env.tmp && mv .env.tmp .env
    else
        echo "${key}=${val}" >> .env
    fi
}

generate_caddyfile() {
    echo "Generando Caddyfile desde .env y proxy-rules.conf..."
    local OUT_FILE="Caddyfile"
    local backend_host="host.docker.internal"
    local backend_port="1235"
    local prefix=""

    if [ -f .env ]; then
        source .env
        [ -n "${PROXY_BACKEND_HOST:-}" ] && backend_host="$PROXY_BACKEND_HOST"
        [ -n "${PROXY_BACKEND_PORT:-}" ] && backend_port="$PROXY_BACKEND_PORT"
            fi

    # Caddyfile header
    cat <<CADDY > "$OUT_FILE"
{
    auto_https off
}

:8080 {
    log {
        output discard
    }

CADDY

    # Read custom routes
    if [ -f proxy-rules.conf ]; then
        local counter=1
        while IFS= read -r line || [ -n "$line" ]; do
            [[ -z "$line" || "$line" =~ ^# ]] && continue

            local type=$(echo "$line" | awk '{print $1}')
            local in_path=$(echo "$line" | awk '{print $2}')
            local out_path=$(echo "$line" | awk '{print $3}')

            if [ "$type" = "route" ]; then
                cat <<CADDY >> "$OUT_FILE"
    @route_$counter path $in_path
    handle @route_$counter {
        rewrite * $out_path
        reverse_proxy http://$backend_host:$backend_port {
            flush_interval -1
            header_up Host {upstream_hostport}
        }
    }

CADDY
            elif [ "$type" = "subroute" ]; then
                cat <<CADDY >> "$OUT_FILE"
    @subroute_$counter path $in_path $in_path/*
    handle @subroute_$counter {
        uri replace $in_path $out_path
        reverse_proxy http://$backend_host:$backend_port {
            flush_interval -1
            header_up Host {upstream_hostport}
        }
    }

CADDY
            elif [ "$type" = "response" ]; then
                local code="$out_path"
                local resp_body=$(echo "$line" | cut -d' ' -f4-)
                cat <<CADDY >> "$OUT_FILE"
    @response_$counter path $in_path
    handle @response_$counter {
        respond $code {
            body \`$resp_body\`
        }
    }

CADDY
            elif [ "$type" = "prefix" ]; then
                prefix="$in_path"
            fi
            ((counter++))
        done < proxy-rules.conf
    fi

    # Base logic adding missing prefix 
    if [ -n "$prefix" ]; then
        cat <<CADDY >> "$OUT_FILE"
    @missing_prefix {
        not path ${prefix}*
    }
    rewrite @missing_prefix ${prefix}{uri}

CADDY
    fi

    # Main Fallback mapping
    cat <<CADDY >> "$OUT_FILE"
    handle {
        reverse_proxy http://$backend_host:$backend_port {
            flush_interval -1
            header_up Host {upstream_hostport}
        }
    }
}
CADDY
    echo "¡Caddyfile generado con éxito!"
}

COMMAND="${1:-}"

case "$COMMAND" in
    start)
        docker compose up -d
        ;;
    stop)
        docker compose stop
        ;;
    restart)
        docker compose restart
        ;;
    deploy)
        docker compose up -d --build --force-recreate
        ;;
    undeploy|down)
        docker compose down
        ;;
    logs)
        docker compose logs -f
        ;;
    status|ps)
        docker compose ps
        ;;
    rules-list)
        if [ ! -f proxy-rules.conf ]; then
            echo "El archivo proxy-rules.conf está vacío o no existe."
            exit 0
        fi
        echo "Reglas de mapeo actuales (proxy-rules.conf):"
        awk -v c=0 'NF && !/^[[:space:]]*#/ {c++; printf "\033[36m%d\033[0m: %s\n", c, $0}' proxy-rules.conf
        ;;
    delete-rule)
        if [ -z "${2:-}" ]; then
            echo "Uso: ./caddy-manage.sh delete-rule <number>"
            exit 1
        fi
        if [ ! -f proxy-rules.conf ]; then
            echo "El archivo proxy-rules.conf no existe."
            exit 1
        fi
        awk -v n="$2" -v c=0 '
            NF && !/^[[:space:]]*#/ {
                c++
                if (c == n) {
                    next
                }
            }
            { print $0 }
        ' proxy-rules.conf > proxy-rules.conf.tmp && mv proxy-rules.conf.tmp proxy-rules.conf
        echo "Regla #$2 eliminada. No olvides ejecutar: ./caddy-manage.sh build-caddyfile"
        ;;
    delete-all-rules)
        cat << 'CADDY' > proxy-rules.conf
# Archivo de gestión de rutas (Usado en lugar de la edición manual del Caddyfile)
# Formato: <tipo> <ruta_entrada> <ruta_salida> [extra...]

CADDY
        echo "Todas las reglas eliminadas de proxy-rules.conf (archivo limpiado)."
        echo "No olvides ejecutar: ./caddy-manage.sh build-caddyfile"
        ;;
    add-route)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "Uso: ./caddy-manage.sh add-route <in_path> <out_path>"
            exit 1
        fi
        echo "route $2 $3" >> proxy-rules.conf
        echo "Ruta $2 -> $3 añadida. No olvides ejecutar: ./caddy-manage.sh build-caddyfile"
        ;;
    add-subroute)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "Uso: ./caddy-manage.sh add-subroute <in_path> <out_path>"
            exit 1
        fi
        echo "subroute $2 $3" >> proxy-rules.conf
        echo "Subruta $2 -> $3 añadida. No olvides ejecutar: ./caddy-manage.sh build-caddyfile"
        ;;
    add-response)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ] || [ -z "${4:-}" ]; then
            echo "Uso: ./caddy-manage.sh add-response <path> <code> <body>"
            exit 1
        fi
        path="$2"
        code="$3"
        shift 3
        body="$*"
        echo "response $path $code $body" >> proxy-rules.conf
        echo "Respuesta mock $path -> $code $body añadida. No olvides ejecutar: ./caddy-manage.sh build-caddyfile"
        ;;

    set-path-prefix)
        if [ -z "${2:-}" ]; then
            echo "Uso: ./caddy-manage.sh set-path-prefix <prefix>"
            exit 1
        fi
        if awk 'NF && !/^[[:space:]]*#/ {if ($1=="prefix") found=1} END {exit !found}' proxy-rules.conf; then
            awk -v p="$2" '{if ($1=="prefix") $0="prefix " p; print $0}' proxy-rules.conf > proxy-rules.conf.tmp && mv proxy-rules.conf.tmp proxy-rules.conf
        else
            echo "prefix $2" >> proxy-rules.conf
        fi
        echo "Prefijo de ruta establecido a $2. No olvides ejecutar: ./caddy-manage.sh build-caddyfile"
        ;;
    set-host-port)
        if [ -z "${2:-}" ]; then
            echo "Uso: ./caddy-manage.sh set-host-port <port>"
            exit 1
        fi
        update_env "PROXY_LISTEN_PORT" "$2"
        echo "Caddy ahora escuchará en el puerto del host: $2"
        echo "IMPORTANTE: Como este puerto está mapeado vía docker-compose.yml, necesitas redesplegar los contenedores:"
        echo "         ./caddy-manage.sh deploy"
        ;;
    set-app-port)
        if [ -z "${2:-}" ]; then
            echo "Uso: ./caddy-manage.sh set-app-port <port>"
            exit 1
        fi
        update_env "PROXY_BACKEND_PORT" "$2"
        echo "Las peticiones ahora serán reenviadas al puerto del backend: $2"
        echo "Aplica los ajustes:"
        echo "         ./caddy-manage.sh build-caddyfile"
        ;;
    build-caddyfile)
        generate_caddyfile
        echo "Reiniciando servicios para aplicar el nuevo Caddyfile..."
        docker compose restart caddy-mapper-proxy
        ;;
    lang-list)
        echo "Idiomas disponibles:"
        echo "  en (por defecto/raíz)"
        for d in langs/*/; do
            if [ -d "$d" ]; then
                l=$(basename "$d")
                echo "  $l"
            fi
        done
        ;;
    set-lang)
        if [ -z "${2:-}" ]; then
            echo "Uso: ./caddy-manage.sh set-lang <lang>"
            exit 1
        fi
        update_env "LANG" "$2"
        echo "Idioma cambiado a $2"
        ;;
    help|-h|--help|"")
        print_help
        ;;
    *)
        echo "Comando desconocido '$COMMAND'."
        print_help
        exit 1
        ;;
esac

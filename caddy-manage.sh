#!/usr/bin/env bash

set -euo pipefail

export SCRIPT_LANG="en"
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
    echo "Usage: ./caddy-manage.sh [COMMAND] [ARGS...]"
    echo ""
    echo "Management script for caddy-docker-proxy."
    echo ""
    echo "Basic commands:"
    echo "  start                       Start the project"
    echo "  stop                        Stop the containers"
    echo "  restart                     Restart proxy containers"
    echo "  deploy                      Deploy/Redeploy (when changing docker-compose.yml or port env)"
    echo "  undeploy                    Remove containers and network"
    echo "  logs                        Watch logs"
    echo "  status                      Show container status"
    echo ""
    echo "Mapping Management (Auto-generation of Caddyfile):"
    echo "  rules-list                  Show current rules with their line numbers"
        echo "  set-path-prefix <prefix>    Set or update the global path prefix in proxy-rules.conf"
    echo "  add-route <in> <out>        Add strict route (e.g. /api/tags -> /v1/models)"
    echo "  add-subroute <in> <out>     Add subroute replacement (e.g. /chat -> /v1/chat)"
    echo "  add-response <path> <code>  Add static mock response (e.g. /version 200 { \"version\": \"1.0\" })"
    echo "  delete-rule <number>        Delete a rule by its number (get number from rules-list)"
    echo "  delete-all-rules            Delete ALL rules"
    echo "  set-host-port <port>        Change external port proxy listens on (default 1234)"
    echo "  set-app-port <port>         Change backend port requests route to (default 1235)"
    echo "  build-caddyfile             Generate Caddyfile from proxy-rules.conf and restart Caddy"
    echo ""
    echo "  lang-list                   List available languages
  set-lang <lang>             Set CLI language (en, ru, es, zh...)"
    echo "  help                        Show this message"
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
    echo "Generating Caddyfile from .env and proxy-rules.conf..."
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
    echo "Caddyfile generated successfully!"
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
            echo "proxy-rules.conf is empty or does not exist."
            exit 0
        fi
        echo "Current mapping rules (proxy-rules.conf):"
        awk -v c=0 'NF && !/^[[:space:]]*#/ {c++; printf "\033[36m%d\033[0m: %s\n", c, $0}' proxy-rules.conf
        ;;
    delete-rule)
        if [ -z "${2:-}" ]; then
            echo "Usage: ./caddy-manage.sh delete-rule <number>"
            exit 1
        fi
        if [ ! -f proxy-rules.conf ]; then
            echo "proxy-rules.conf does not exist."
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
        echo "Rule #$2 removed. Do not forget to run: ./caddy-manage.sh build-caddyfile"
        ;;
    delete-all-rules)
        cat << 'CADDY' > proxy-rules.conf
# Route management file (Used instead of manual Caddyfile editing)
# Format: <type> <in_path> <out_path> [extra...]

CADDY
        echo "All rules removed from proxy-rules.conf (file cleared)."
        echo "Do not forget to run: ./caddy-manage.sh build-caddyfile"
        ;;
    add-route)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "Usage: ./caddy-manage.sh add-route <in_path> <out_path>"
            exit 1
        fi
        echo "route $2 $3" >> proxy-rules.conf
        echo "Route $2 -> $3 added. Do not forget to run: ./caddy-manage.sh build-caddyfile"
        ;;
    add-subroute)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "Usage: ./caddy-manage.sh add-subroute <in_path> <out_path>"
            exit 1
        fi
        echo "subroute $2 $3" >> proxy-rules.conf
        echo "Subroute $2 -> $3 added. Do not forget to run: ./caddy-manage.sh build-caddyfile"
        ;;
    add-response)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ] || [ -z "${4:-}" ]; then
            echo "Usage: ./caddy-manage.sh add-response <path> <code> <body>"
            exit 1
        fi
        path="$2"
        code="$3"
        shift 3
        body="$*"
        echo "response $path $code $body" >> proxy-rules.conf
        echo "Mock response $path -> $code $body added. Do not forget to run: ./caddy-manage.sh build-caddyfile"
        ;;

    set-path-prefix)
        if [ -z "${2:-}" ]; then
            echo "Usage: ./caddy-manage.sh set-path-prefix <prefix>"
            exit 1
        fi
        if awk 'NF && !/^[[:space:]]*#/ {if ($1=="prefix") found=1} END {exit !found}' proxy-rules.conf; then
            awk -v p="$2" '{if ($1=="prefix") $0="prefix " p; print $0}' proxy-rules.conf > proxy-rules.conf.tmp && mv proxy-rules.conf.tmp proxy-rules.conf
        else
            echo "prefix $2" >> proxy-rules.conf
        fi
        echo "Path prefix set to $2. Don't forget to run: ./caddy-manage.sh build-caddyfile"
        ;;
    set-host-port)
        if [ -z "${2:-}" ]; then
            echo "Usage: ./caddy-manage.sh set-host-port <port>"
            exit 1
        fi
        update_env "PROXY_LISTEN_PORT" "$2"
        echo "Caddy will now listen on host port: $2"
        echo "IMPORTANT: As this port is mapped via docker-compose.yml, you need to redeploy the containers:"
        echo "         ./caddy-manage.sh deploy"
        ;;
    set-app-port)
        if [ -z "${2:-}" ]; then
            echo "Usage: ./caddy-manage.sh set-app-port <port>"
            exit 1
        fi
        update_env "PROXY_BACKEND_PORT" "$2"
        echo "Requests will now be forwarded to backend port: $2"
        echo "Apply settings:"
        echo "         ./caddy-manage.sh build-caddyfile"
        ;;
    build-caddyfile)
        generate_caddyfile
        echo "Restarting services to apply the new Caddyfile..."
        docker compose restart caddy-mapper-proxy
        ;;
    lang-list)
        echo "Available languages:"
        echo "  en (default/root)"
        for d in langs/*/; do
            if [ -d "$d" ]; then
                l=$(basename "$d")
                echo "  $l"
            fi
        done
        ;;
    set-lang)
        if [ -z "${2:-}" ]; then
            echo "Usage: ./caddy-manage.sh set-lang <lang>"
            exit 1
        fi
        update_env "LANG" "$2"
        echo "Language set to $2"
        ;;
    help|-h|--help|"")
        print_help
        ;;
    *)
        echo "Unknown command '$COMMAND'."
        print_help
        exit 1
        ;;
esac

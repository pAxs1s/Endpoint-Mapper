#!/usr/bin/env bash

set -euo pipefail

export SCRIPT_LANG="ru"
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
    echo "Управление проектом caddy-docker-proxy."
    echo ""
    echo "Базовые команды:"
    echo "  start                       Запустить проект"
    echo "  stop                        Остановить контейнеры"
    echo "  restart                     Перезапустить контейнеры прокси"
    echo "  deploy                      Развернуть/Обновить (когда менялся docker-compose.yml или .env порт)"
    echo "  undeploy                    Удалить контейнеры и сеть"
    echo "  logs                        Смотреть логи"
    echo "  status                      Показать статус"
    echo ""
    echo "Управление маппингами (Авто-генерация Caddyfile):"
    echo "  rules-list                  Показать текущие инструкции с их номерами"
        echo "  set-path-prefix <prefix>    Установить или обновить глобальный префикс пути в proxy-rules.conf"
    echo "  add-route <in> <out>        Добавить прямой маршрут (например /api/tags -> /v1/models)"
    echo "  add-subroute <in> <out>     Добавить перенаправление подпутей (например /chat -> /v1/chat)"
    echo "  add-response <path> <code>  Добавить статический ответ (например /version 200 { \"version\": \"1.0\" })"
    echo "  delete-rule <number>        Удалить правило по номеру (номер взять из rules-list)"
    echo "  delete-all-rules            Удалить ВСЕ правила"
    echo "  set-host-port <port>        Сменить внешний порт, который слушает прокси (изначально 1234)"
    echo "  set-app-port <port>         Сменить порт бэкенда, куда идут запросы (изначально 1235)"
    echo "  build-caddyfile             Сгенерировать Caddyfile из правил по-умолчанию/proxy-rules.conf и перезапустить Caddy"
    echo ""
    echo "  lang-list                   Показать доступные языки
  set-lang <lang>             Изменить язык CLI (en, ru, es, zh...)"
    echo "  help                        Показать это сообщение"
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
    echo "Генерация Caddyfile из .env и proxy-rules.conf..."
    local OUT_FILE="Caddyfile"
    local backend_host="host.docker.internal"
    local backend_port="1235"
    local prefix=""

    if [ -f .env ]; then
        source .env
        [ -n "${PROXY_BACKEND_HOST:-}" ] && backend_host="$PROXY_BACKEND_HOST"
        [ -n "${PROXY_BACKEND_PORT:-}" ] && backend_port="$PROXY_BACKEND_PORT"
            fi

    # Шапка Caddyfile
    cat <<CADDY > "$OUT_FILE"
{
    auto_https off
}

:8080 {
    log {
        output discard
    }

CADDY

    # Чтение пользовательских маршрутов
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

    # Базовая логика добивания префикса /v1
    if [ -n "$prefix" ]; then
        cat <<CADDY >> "$OUT_FILE"
    @missing_prefix {
        not path ${prefix}*
    }
    rewrite @missing_prefix ${prefix}{uri}

CADDY
    fi

    # Основной Fallback-маппинг
    cat <<CADDY >> "$OUT_FILE"
    handle {
        reverse_proxy http://$backend_host:$backend_port {
            flush_interval -1
            header_up Host {upstream_hostport}
        }
    }
}
CADDY
    echo "Caddyfile успешно сгенерирован!"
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
            echo "Файл proxy-rules.conf пуст или не существует."
            exit 0
        fi
        echo "Текущие правила маппинга (proxy-rules.conf):"
        awk -v c=0 'NF && !/^[[:space:]]*#/ {c++; printf "\033[36m%d\033[0m: %s\n", c, $0}' proxy-rules.conf
        ;;
    delete-rule)
        if [ -z "${2:-}" ]; then
            echo "Использование: ./caddy-manage.sh delete-rule <number>"
            exit 1
        fi
        if [ ! -f proxy-rules.conf ]; then
            echo "Файл proxy-rules.conf не существует."
            exit 1
        fi
        # Ищем правило по номеру (пропуская комментарии и пустые строки)
        # и полностью удаляем эту строку
        awk -v n="$2" -v c=0 '
            NF && !/^[[:space:]]*#/ {
                c++
                if (c == n) {
                    next
                }
            }
            { print $0 }
        ' proxy-rules.conf > proxy-rules.conf.tmp && mv proxy-rules.conf.tmp proxy-rules.conf
        echo "Правило #$2 удалено. Не забудьте выполнить: ./caddy-manage.sh build-caddyfile"
        ;;
    delete-all-rules)
        cat << 'EOF' > proxy-rules.conf
# Файл управления маршрутами (Используется вместо ручного редактирования Caddyfile)
# Формат: <type> <in_path> <out_path> [extra...]

EOF
        echo "Все правила удалены из proxy-rules.conf (файл очищен)."
        echo "Не забудьте выполнить: ./caddy-manage.sh build-caddyfile"
        ;;
    add-route)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "Использование: ./caddy-manage.sh add-route <in_path> <out_path>"
            exit 1
        fi
        echo "route $2 $3" >> proxy-rules.conf
        echo "Маршрут $2 -> $3 добавлен. Не забудьте выполнить: ./caddy-manage.sh build-caddyfile"
        ;;
    add-subroute)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "Использование: ./caddy-manage.sh add-subroute <in_path> <out_path>"
            exit 1
        fi
        echo "subroute $2 $3" >> proxy-rules.conf
        echo "Подмаршрут $2 -> $3 добавлен. Не забудьте выполнить: ./caddy-manage.sh build-caddyfile"
        ;;
    add-response)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ] || [ -z "${4:-}" ]; then
            echo "Использование: ./caddy-manage.sh add-response <path> <code> <body>"
            exit 1
        fi
        path="$2"
        code="$3"
        shift 3
        body="$*"
        echo "response $path $code $body" >> proxy-rules.conf
        echo "Заглушка $path -> $code $body добавлена. Не забудьте выполнить: ./caddy-manage.sh build-caddyfile"
        ;;

    set-path-prefix)
        if [ -z "${2:-}" ]; then
            echo "Использование: ./caddy-manage.sh set-path-prefix <prefix>"
            exit 1
        fi
        if awk 'NF && !/^[[:space:]]*#/ {if ($1=="prefix") found=1} END {exit !found}' proxy-rules.conf; then
            awk -v p="$2" '{if ($1=="prefix") $0="prefix " p; print $0}' proxy-rules.conf > proxy-rules.conf.tmp && mv proxy-rules.conf.tmp proxy-rules.conf
        else
            echo "prefix $2" >> proxy-rules.conf
        fi
        echo "Префикс пути установлен в $2. Не забудьте запустить: ./caddy-manage.sh build-caddyfile"
        ;;
    set-host-port)
        if [ -z "${2:-}" ]; then
            echo "Использование: ./caddy-manage.sh set-host-port <port>"
            exit 1
        fi
        update_env "PROXY_LISTEN_PORT" "$2"
        echo "Caddy теперь будет слушать порт на хосте: $2"
        echo "ВАЖНО: так как порт маппится через docker-compose.yml, вам нужно пересоздать контейнеры:"
        echo "         ./caddy-manage.sh deploy"
        ;;
    set-app-port)
        if [ -z "${2:-}" ]; then
            echo "Использование: ./caddy-manage.sh set-app-port <port>"
            exit 1
        fi
        update_env "PROXY_BACKEND_PORT" "$2"
        echo "Запросы теперь уходят на бэкенд порт: $2"
        echo "Примените настройки:"
        echo "         ./caddy-manage.sh build-caddyfile"
        ;;
    build-caddyfile)
        generate_caddyfile
        echo "Перезапуск сервисов для применения нового Caddyfile..."
        docker compose restart caddy-mapper-proxy
        ;;
    lang-list)
        echo "Доступные языки:"
        echo "  en (по умолчанию/корень)"
        for d in langs/*/; do
            if [ -d "$d" ]; then
                l=$(basename "$d")
                echo "  $l"
            fi
        done
        ;;
    set-lang)
        if [ -z "${2:-}" ]; then
            echo "Использование: ./caddy-manage.sh set-lang <lang>"
            exit 1
        fi
        update_env "LANG" "$2"
        echo "Язык изменен на $2"
        ;;
    help|-h|--help|"")
        print_help
        ;;
    *)
        echo "Неизвестная команда '$COMMAND'."
        print_help
        exit 1
        ;;
esac

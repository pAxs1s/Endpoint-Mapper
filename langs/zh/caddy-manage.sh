#!/usr/bin/env bash

set -euo pipefail

export SCRIPT_LANG="zh"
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
    echo "用法: ./caddy-manage.sh [命令] [参数...]"
    echo ""
    echo "caddy-docker-proxy 的管理脚本。"
    echo ""
    echo "基本命令:"
    echo "  start                       启动项目"
    echo "  stop                        停止容器"
    echo "  restart                     重启代理容器"
    echo "  deploy                      部署/重新部署 (如果修改了 docker-compose.yml或 .env 端口)"
    echo "  undeploy                    删除容器和网络"
    echo "  logs                        查看日志"
    echo "  status                      显示容器状态"
    echo ""
    echo "路由管理 (自动生成 Caddyfile):"
    echo "  rules-list                  显示当前规则及其行号"
        echo "  set-path-prefix <prefix>    在 proxy-rules.conf 中设置或更新全局路径前缀"
    echo "  add-route <in> <out>        添加严格匹配的路由 (例如: /api/tags -> /v1/models)"
    echo "  add-subroute <in> <out>     添加子路由替换 (例如: /chat -> /v1/chat)"
    echo "  add-response <path> <code>  添加静态 mock 响应 (例如: /version 200 { \"version\": \"1.0\" })"
    echo "  delete-rule <number>        根据行号删除规则 (使用 rules-list 获取行号)"
    echo "  delete-all-rules            删除所有规则"
    echo "  set-host-port <port>        更改代理监听的外部端口 (默认: 1234)"
    echo "  set-app-port <port>         更改请求转发到的后端端口 (默认: 1235)"
    echo "  build-caddyfile             根据 proxy-rules.conf 生成 Caddyfile 并重启 Caddy"
    echo ""
    echo "  lang-list                   显示可用语言
  set-lang <lang>             设置 CLI 语言 (en, ru, es, zh...)"
    echo "  help                        显示此帮助信息"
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
    echo "正在根据 .env 和 proxy-rules.conf 生成 Caddyfile..."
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
    echo "Caddyfile 生成成功！"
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
            echo "文件 proxy-rules.conf 为空或不存在。"
            exit 0
        fi
        echo "当前路由规则 (proxy-rules.conf):"
        awk -v c=0 'NF && !/^[[:space:]]*#/ {c++; printf "\033[36m%d\033[0m: %s\n", c, $0}' proxy-rules.conf
        ;;
    delete-rule)
        if [ -z "${2:-}" ]; then
            echo "用法: ./caddy-manage.sh delete-rule <number>"
            exit 1
        fi
        if [ ! -f proxy-rules.conf ]; then
            echo "文件 proxy-rules.conf 不存在。"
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
        echo "已删除规则 #$2。请不要忘记执行: ./caddy-manage.sh build-caddyfile"
        ;;
    delete-all-rules)
        cat << 'CADDY' > proxy-rules.conf
# 路由管理文件（用于替代手动编辑 Caddyfile）
# 格式: <类型> <输入路径> <输出路径> [附加参数...]

CADDY
        echo "已从 proxy-rules.conf 中删除所有规则 (文件已被清除)。"
        echo "请不要忘记执行: ./caddy-manage.sh build-caddyfile"
        ;;
    add-route)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "用法: ./caddy-manage.sh add-route <in_path> <out_path>"
            exit 1
        fi
        echo "route $2 $3" >> proxy-rules.conf
        echo "已添加路由 $2 -> $3。请不要忘记执行: ./caddy-manage.sh build-caddyfile"
        ;;
    add-subroute)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ]; then
            echo "用法: ./caddy-manage.sh add-subroute <in_path> <out_path>"
            exit 1
        fi
        echo "subroute $2 $3" >> proxy-rules.conf
        echo "已添加子路由 $2 -> $3。请不要忘记执行: ./caddy-manage.sh build-caddyfile"
        ;;
    add-response)
        if [ -z "${2:-}" ] || [ -z "${3:-}" ] || [ -z "${4:-}" ]; then
            echo "用法: ./caddy-manage.sh add-response <path> <code> <body>"
            exit 1
        fi
        path="$2"
        code="$3"
        shift 3
        body="$*"
        echo "response $path $code $body" >> proxy-rules.conf
        echo "已添加 mock 响应 $path -> $code $body。请不要忘记执行: ./caddy-manage.sh build-caddyfile"
        ;;

    set-path-prefix)
        if [ -z "${2:-}" ]; then
            echo "用法: ./caddy-manage.sh set-path-prefix <prefix>"
            exit 1
        fi
        if awk 'NF && !/^[[:space:]]*#/ {if ($1=="prefix") found=1} END {exit !found}' proxy-rules.conf; then
            awk -v p="$2" '{if ($1=="prefix") $0="prefix " p; print $0}' proxy-rules.conf > proxy-rules.conf.tmp && mv proxy-rules.conf.tmp proxy-rules.conf
        else
            echo "prefix $2" >> proxy-rules.conf
        fi
        echo "路径前缀设置为 $2. 请不要忘记执行: ./caddy-manage.sh build-caddyfile"
        ;;
    set-host-port)
        if [ -z "${2:-}" ]; then
            echo "用法: ./caddy-manage.sh set-host-port <port>"
            exit 1
        fi
        update_env "PROXY_LISTEN_PORT" "$2"
        echo "Caddy 现在将监听主机端口: $2"
        echo "重要提示: 由于此端口通过 docker-compose.yml 映射，因此需要重新部署容器:"
        echo "         ./caddy-manage.sh deploy"
        ;;
    set-app-port)
        if [ -z "${2:-}" ]; then
            echo "用法: ./caddy-manage.sh set-app-port <port>"
            exit 1
        fi
        update_env "PROXY_BACKEND_PORT" "$2"
        echo "请求现在将转发到后端端口: $2"
        echo "应用更改:"
        echo "         ./caddy-manage.sh build-caddyfile"
        ;;
    build-caddyfile)
        generate_caddyfile
        echo "正在重启服务以应用新的 Caddyfile..."
        docker compose restart caddy-mapper-proxy
        ;;
    lang-list)
        echo "可用语言:"
        echo "  en (默认/根目录)"
        for d in langs/*/; do
            if [ -d "$d" ]; then
                l=$(basename "$d")
                echo "  $l"
            fi
        done
        ;;
    set-lang)
        if [ -z "${2:-}" ]; then
            echo "用法: ./caddy-manage.sh set-lang <lang>"
            exit 1
        fi
        update_env "LANG" "$2"
        echo "语言已设置为 $2"
        ;;
    help|-h|--help|"")
        print_help
        ;;
    *)
        echo "未知命令 '$COMMAND'。"
        print_help
        exit 1
        ;;
esac

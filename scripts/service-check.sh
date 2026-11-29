#!/usr/bin/bash

requested_domains=()
if [[ $# -gt 0 ]]; then
    for input in "$@"; do
        if [[ -f $input ]]; then
            if [[ ! -r $input ]]; then
                printf 'Cannot read domain file: %s\n' "$input" >&2
                exit 1
            fi
            domain=""
            while IFS= read -r domain || [[ -n $domain ]]; do
                [[ -z $domain ]] && continue
                requested_domains+=("$domain")
            done < "$input"
        else
            requested_domains+=("$input")
        fi
    done
    if [[ ${#requested_domains[@]} -eq 0 ]]; then
        printf 'No domains found.\n' >&2
        exit 1
    fi
    for domain in "${requested_domains[@]}"; do
        if [[ ! $domain =~ ^[[:alnum:]][[:alnum:].-]*$ ]]; then
            printf 'Invalid domain: %s\n' "$domain" >&2
            exit 2
        fi
    done
fi

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
registry_helper="$script_dir/lib/app-registry.sh"
if [[ ! -r $registry_helper ]]; then
    printf 'Cannot read app registry helper: %s\n' "$registry_helper" >&2
    exit 1
fi
source "$registry_helper"

load_metadata() {
    unset APP_SLUG SERVICE_USER APP_PORT ACCESS_MODE LAN_PORT PRIMARY_HOST
    unset UNIT_DESCRIPTION NGINX_SITE NGINX_ACCESS_LOG
    load_app_meta "$1"
}

add_check() {
    check_domains+=("$1")
    app_slugs+=("$2")
    ports+=("$3")
    labels+=("${1:-$2}")
}

add_app_domain() {
    local candidate="$1" existing
    [[ -z $candidate ]] && return
    if [[ ! $candidate =~ ^[[:alnum:]][[:alnum:].-]*$ ]]; then
        printf 'Invalid registered domain: %s\n' "$candidate" >&2
        exit 1
    fi
    for existing in "${app_domains[@]}"; do
        [[ $existing == "$candidate" ]] && return
    done
    app_domains+=("$candidate")
}

check_domains=()
app_slugs=()
ports=()
labels=()

if [[ $# -eq 0 ]]; then
    registered_apps=()
    while IFS= read -r app_slug; do
        [[ -n $app_slug ]] && registered_apps+=("$app_slug")
    done < <(list_app_slugs)
    if [[ ${#registered_apps[@]} -eq 0 ]]; then
        printf 'No registered apps found.\n' >&2
        exit 1
    fi

    apps_root=$(registry_root)
    config_root=${apps_root%/apps}
    for app_slug in "${registered_apps[@]}"; do
        if ! load_metadata "$app_slug"; then
            exit 1
        fi
        port=$APP_PORT
        app_domains=()
        add_app_domain "${PRIMARY_HOST:-}"

        hosts_file="$config_root/domains/${app_slug}.hosts"
        if [[ -r $hosts_file ]]; then
            domain=""
            while IFS= read -r domain || [[ -n $domain ]]; do
                [[ -z $domain || $domain == \#* ]] && continue
                add_app_domain "${domain%$'\r'}"
            done < "$hosts_file"
        fi

        alias_dir="$config_root/domain-aliases"
        if [[ -d $alias_dir ]]; then
            for alias_file in "$alias_dir"/*; do
                [[ -f $alias_file ]] || continue
                alias_slug=$(tr -d '[:space:]' < "$alias_file")
                if [[ $alias_slug == "$app_slug" ]]; then
                    add_app_domain "$(basename "$alias_file")"
                fi
            done
        fi

        if [[ ${#app_domains[@]} -eq 0 ]]; then
            add_check "" "$app_slug" "$port"
        else
            for domain in "${app_domains[@]}"; do
                add_check "$domain" "$app_slug" "$port"
            done
        fi
    done
else
    for domain in "${requested_domains[@]}"; do
        if ! app_slug=$(slug_for_domain "$domain"); then
            printf 'No app is registered for domain: %s\n' "$domain" >&2
            exit 1
        fi
        if ! load_metadata "$app_slug"; then
            exit 1
        fi
        add_check "$domain" "$app_slug" "$APP_PORT"
    done
fi

format="%-40s | %s\n"
printf "$format" "Test" "Result"
printf '%-40s-+-%s\n' "----------------------------------------" "--------------------------------"

for i in "${!check_domains[@]}"; do
    domain=${check_domains[$i]}
    label=${labels[$i]}
    app_slug=${app_slugs[$i]}
    port=${ports[$i]}
    if ! service_status=$(systemctl is-active "${app_slug}.service"); then
        :
    fi
    if ! local_health=$(curl -fsS "http://127.0.0.1:${port}/health"); then
        local_health="ERROR"
    fi
    if [[ -n $domain ]]; then
        if ! remote_health=$(curl -fsS "https://${domain}/health"); then
            remote_health="ERROR"
        fi
    else
        remote_health="N/A"
    fi

    printf "$format" "$label Service Status" "$service_status"
    printf "$format" "$label Local Health" "$local_health"
    printf "$format" "$label Remote Health" "$remote_health"
done

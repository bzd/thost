# Sourced by install scripts. Lists and loads per-app metadata from config/apps/*.meta
#
# Slug rules: lowercase letter first, then letters, digits, hyphens (max 32 chars).
# Safe for Linux usernames, systemd units, and fail2ban jail names.

registry_root() {
  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  echo "$(cd "$script_dir/../.." && pwd)/config/apps"
}

validate_app_slug() {
  local slug="$1"
  [[ "$slug" =~ ^[a-z][a-z0-9-]{0,31}$ ]]
}

slug_meta_exists() {
  local slug="$1"
  [[ -f "$(registry_root)/${slug}.meta" ]]
}

# Default app slug from a domain: drop a leading "www.", take the first label,
# lowercase it, and squeeze anything outside [a-z0-9-]. Falls back to "app" if empty.
derive_slug_from_domain() {
  local domain="${1#www.}" slug
  slug="${domain%%.*}"
  slug="$(printf '%s' "$slug" | tr 'A-Z' 'a-z' | sed -E 's/[^a-z0-9-]+/-/g; s/^-+//; s/-+$//')"
  [[ "$slug" =~ ^[a-z] ]] || slug="app-${slug}"
  printf '%s\n' "${slug:0:32}"
}

# Lowest unused port at or above $1 (default 8000), considering both APP_PORT
# (internal uvicorn) and LAN_PORT (nginx) across all registry metas so the two
# pools never collide.
next_free_port() {
  local base="${1:-8000}" root p port used="" m
  root="$(registry_root)"
  for m in "$root"/*.meta; do
    [[ -f "$m" ]] || continue
    while IFS= read -r p; do
      p="${p//[[:space:]]/}"
      [[ "$p" =~ ^[0-9]+$ ]] && used="$used $p "
    done < <(grep -E '^(APP_PORT|LAN_PORT)=' "$m" | cut -d= -f2)
  done
  port="$base"
  while [[ "$used" == *" $port "* ]]; do
    port=$((port + 1))
  done
  printf '%s\n' "$port"
}

# If a domain is already wired to an app, print its slug and return 0; else return 1.
# Checks domain-aliases, <slug>.hosts files, then meta PRIMARY_HOST.
slug_for_domain() {
  local domain="$1" cfg f m host
  cfg="$(cd "$(registry_root)/.." && pwd)"

  if [[ -f "$cfg/domain-aliases/$domain" ]]; then
    tr -d '[:space:]' <"$cfg/domain-aliases/$domain"
    echo
    return 0
  fi
  for f in "$cfg/domains/"*.hosts; do
    [[ -f "$f" ]] || continue
    if grep -qxF "$domain" "$f" 2>/dev/null; then
      basename "$f" .hosts
      return 0
    fi
  done
  for m in "$(registry_root)/"*.meta; do
    [[ -f "$m" ]] || continue
    host="$(grep -E '^PRIMARY_HOST=' "$m" | head -n1 | cut -d= -f2 | tr -d '[:space:]"')"
    if [[ -n "$host" && "$host" == "$domain" ]]; then
      basename "$m" .meta
      return 0
    fi
  done
  return 1
}

list_app_slugs() {
  local root dir base
  root="$(registry_root)"
  for dir in "$root"/*.meta; do
    [[ -f "$dir" ]] || continue
    base="$(basename "$dir" .meta)"
    validate_app_slug "$base" || continue
    echo "$base"
  done
}

load_app_meta() {
  local slug="$1"
  local root meta

  if ! validate_app_slug "$slug"; then
    echo "ERROR: invalid app slug: $slug (use lowercase [a-z0-9-], start with a letter, max 32 chars)" >&2
    return 1
  fi

  root="$(registry_root)"
  meta="$root/${slug}.meta"
  if [[ ! -f "$meta" ]]; then
    echo "ERROR: no registry entry: $meta" >&2
    echo "       Register the app: config/apps/${slug}.meta (see config/apps/README.md)" >&2
    return 1
  fi

  # shellcheck source=/dev/null
  source "$meta"

  SERVICE_USER="${SERVICE_USER:-$slug}"
  ACCESS_MODE="${ACCESS_MODE:-domain}"

  if [[ -z "${APP_PORT:-}" || -z "${NGINX_SITE:-}" || -z "${NGINX_ACCESS_LOG:-}" ]]; then
    echo "ERROR: $meta must set APP_PORT, NGINX_SITE, NGINX_ACCESS_LOG" >&2
    return 1
  fi
  case "$ACCESS_MODE" in
    lan)
      if [[ -z "${LAN_PORT:-}" ]]; then
        echo "ERROR: $meta is ACCESS_MODE=lan but does not set LAN_PORT" >&2
        return 1
      fi
      ;;
    domain) ;;
    *)
      echo "ERROR: $meta has invalid ACCESS_MODE='$ACCESS_MODE' (expected 'lan' or 'domain')" >&2
      return 1
      ;;
  esac

  LAN_PORT="${LAN_PORT:-}"
  PRIMARY_HOST="${PRIMARY_HOST:-}"
  UNIT_DESCRIPTION="${UNIT_DESCRIPTION:-${slug} FastAPI application}"
  export APP_SLUG="$slug" SERVICE_USER APP_PORT NGINX_SITE NGINX_ACCESS_LOG \
    UNIT_DESCRIPTION ACCESS_MODE LAN_PORT PRIMARY_HOST
}

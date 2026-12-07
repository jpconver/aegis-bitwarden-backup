#!/usr/bin/env bash

set -euo pipefail
set +o history 2>/dev/null || true
umask 077
ulimit -c 0 || true

readonly script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/paths.sh
source "$script_dir/lib/paths.sh"
aegis_load_config

usage() {
  cat <<'EOF'
Uso:
  ./configureDropbox.sh [opciones]

Opciones:
  --app-key KEY             Dropbox App key (se solicita si se omite)
  --credentials-file PATH  Destino de las credenciales locales
  --force                   Reemplaza credenciales existentes sin preguntar
  --no-browser              No abre el navegador automaticamente
  -h, --help                Muestra esta ayuda
EOF
}

app_key=""
force=0
no_browser=0
readonly configured_secrets_path="$(aegis_resolve_secrets_path)"
readonly configured_state_dir="$(aegis_resolve_state_dir "$configured_secrets_path")"
credentials_file="$(aegis_resolve_dropbox_credentials_file "$configured_state_dir")"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-key)
      [[ $# -ge 2 ]] || { printf 'Error: --app-key requiere un valor.\n' >&2; exit 1; }
      app_key="$2"
      shift 2
      ;;
    --credentials-file)
      [[ $# -ge 2 ]] || { printf 'Error: --credentials-file requiere un path.\n' >&2; exit 1; }
      credentials_file="$2"
      shift 2
      ;;
    --force)
      force=1
      shift
      ;;
    --no-browser)
      no_browser=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'Error: argumento no soportado: %s\n' "$1" >&2
      exit 1
      ;;
  esac
done

if [[ -f "$credentials_file" && "$force" != "1" ]]; then
  if [[ ! -t 0 ]]; then
    printf 'Error: ya existen credenciales en %s; usa --force para reemplazarlas.\n' "$credentials_file" >&2
    exit 1
  fi
  read -r -p "Ya existen credenciales en $credentials_file. Reemplazarlas? [y/N] " answer
  case "$answer" in
    y|Y|yes|YES|si|SI) ;;
    *) printf 'Configuracion cancelada; se conservaron las credenciales existentes.\n'; exit 0 ;;
  esac
fi

if [[ -z "$app_key" ]]; then
  read -r -p 'Dropbox App key: ' app_key
fi
if [[ -z "$app_key" ]]; then
  printf 'Error: Dropbox App key no puede estar vacio.\n' >&2
  exit 1
fi

args=(
  --app-key "$app_key"
  --credentials-file "$credentials_file"
)
if [[ "$no_browser" == "1" ]]; then
  args+=(--no-browser)
fi

python3 "$script_dir/authenticateDropbox.py" "${args[@]}"
chmod 600 "$credentials_file"
printf '\nDropbox quedo configurado para futuras subidas.\n'
printf 'Proba la configuracion con: %s/uploadToDropbox.sh\n' "$script_dir"

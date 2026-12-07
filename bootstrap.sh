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
  ./bootstrap.sh
  ./bootstrap.sh --restore PATH [opciones]
  ./bootstrap.sh --inspect PATH [opciones]
  ./bootstrap.sh --new-backup [opciones]
  ./bootstrap.sh --configure-dropbox [opciones]

Modos:
  --restore PATH             Restaura los exports cifrados para uso normal
  --inspect PATH             Ademas genera plaintext para inspeccion de emergencia
  --new-backup               Inicializa o genera un backup desde source/
  --configure-dropbox        Configura OAuth para futuras subidas a Dropbox

Aliases compatibles:
  --restore-only PATH        Alias de --restore
  --recover PATH             Alias de --inspect

Opciones:
  --checksum PATH            Checksum del archivo descargado (default: PATH.sha256)
  --secrets-path PATH        Directorio persistente de secretos
  --target-root PATH         Directorio base para la salida plaintext
  --paranoid                 Exige usar /dev/shm para la salida plaintext
  --skip-venv                No crea ni activa .venv
  --app-key KEY              Dropbox App key (solo con --configure-dropbox)
  --force                    Reemplaza credenciales de Dropbox existentes
  --no-browser               No abre el navegador durante OAuth
  -h, --help                 Muestra esta ayuda

Sin un modo, muestra un menu interactivo.
EOF
}

mode=""
archive_arg=""
checksum_arg=""
secrets_path="$(aegis_resolve_secrets_path)"
target_root_arg=""
paranoid_mode=0
skip_venv=0
dropbox_args=()

set_mode() {
  local requested_mode="$1"
  if [[ -n "$mode" && "$mode" != "$requested_mode" ]]; then
    printf 'Error: elegi un solo modo de bootstrap.\n' >&2
    exit 1
  fi
  mode="$requested_mode"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --inspect|--recover)
      [[ $# -ge 2 ]] || { printf 'Error: --inspect requiere un archivo.\n' >&2; exit 1; }
      set_mode recover
      archive_arg="$2"
      shift 2
      ;;
    --restore|--restore-only)
      [[ $# -ge 2 ]] || { printf 'Error: --restore requiere un archivo.\n' >&2; exit 1; }
      set_mode restore-only
      archive_arg="$2"
      shift 2
      ;;
    --new-backup)
      set_mode new-backup
      shift
      ;;
    --configure-dropbox)
      set_mode configure-dropbox
      shift
      ;;
    --app-key)
      [[ $# -ge 2 ]] || { printf 'Error: --app-key requiere un valor.\n' >&2; exit 1; }
      dropbox_args+=(--app-key "$2")
      shift 2
      ;;
    --force|--no-browser)
      dropbox_args+=("$1")
      shift
      ;;
    --checksum)
      [[ $# -ge 2 ]] || { printf 'Error: --checksum requiere un archivo.\n' >&2; exit 1; }
      checksum_arg="$2"
      shift 2
      ;;
    --secrets-path)
      [[ $# -ge 2 ]] || { printf 'Error: --secrets-path requiere un path.\n' >&2; exit 1; }
      secrets_path="$2"
      shift 2
      ;;
    --target-root)
      [[ $# -ge 2 ]] || { printf 'Error: --target-root requiere un path.\n' >&2; exit 1; }
      target_root_arg="$2"
      shift 2
      ;;
    --paranoid)
      paranoid_mode=1
      shift
      ;;
    --skip-venv)
      skip_venv=1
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

if [[ ${#dropbox_args[@]} -gt 0 && "$mode" != "configure-dropbox" ]]; then
  printf 'Error: --app-key, --force y --no-browser solo aplican a --configure-dropbox.\n' >&2
  exit 1
fi

if [[ -z "$mode" ]]; then
  if [[ ! -t 0 ]]; then
    printf 'Error: indica un modo cuando stdin no es interactivo.\n' >&2
    usage >&2
    exit 1
  fi

  cat <<'EOF'
Que queres hacer?

  1) Restaurar para volver a usar Aegis y Bitwarden
  2) Descifrar para inspeccion de emergencia
  3) Inicializar un backup nuevo
  4) Configurar Dropbox para futuras subidas
EOF
  read -r -p '> ' menu_choice
  case "$menu_choice" in
    1) mode="restore-only" ;;
    2) mode="recover" ;;
    3) mode="new-backup" ;;
    4) mode="configure-dropbox" ;;
    *) printf 'Error: opcion invalida.\n' >&2; exit 1 ;;
  esac
fi

expand_home() {
  local value="$1"
  if [[ "$value" == "~" ]]; then
    printf '%s\n' "$HOME"
  elif [[ "$value" == "~/"* ]]; then
    printf '%s/%s\n' "$HOME" "${value#\~/}"
  else
    printf '%s\n' "$value"
  fi
}

require_command() {
  local command_name="$1"
  if ! command -v "$command_name" >/dev/null 2>&1; then
    printf 'Error: falta el comando requerido: %s\n' "$command_name" >&2
    exit 1
  fi
}

write_config_if_missing() {
  local config_dir config_file state_dir credentials_file
  config_dir="$(aegis_default_config_dir)"
  config_file="${AEGIS_CONFIG_FILE:-$config_dir/config.env}"

  if [[ -f "$config_file" ]]; then
    printf 'Using existing config: %s\n' "$config_file"
    return
  fi

  state_dir="${AEGIS_STATE_DIR:-$config_dir}"
  credentials_file="${AEGIS_DROPBOX_CREDENTIALS_FILE:-$state_dir/dropbox.json}"
  mkdir -p "$(dirname "$config_file")"
  chmod 700 "$(dirname "$config_file")"
  {
    printf 'AEGIS_SECRETS_PATH="%s"\n' "$secrets_path"
    printf 'AEGIS_STATE_DIR="%s"\n' "$state_dir"
    printf 'AEGIS_DROPBOX_CREDENTIALS_FILE="%s"\n' "$credentials_file"
  } > "$config_file"
  chmod 600 "$config_file"
  printf 'Created config: %s\n' "$config_file"
}

prepare_base() {
  secrets_path="$(expand_home "$secrets_path")"
  mkdir -p "$secrets_path"
  secrets_path="$(cd "$secrets_path" && pwd -P)"
  chmod 700 "$secrets_path"
  write_config_if_missing
}

prepare_python_environment() {
  if [[ "$skip_venv" == "1" ]]; then
    require_command python3
    return
  fi
  # shellcheck source=setup_venv.sh
  source "$script_dir/setup_venv.sh"
}

resolve_existing_file() {
  local value="$1" parent base
  value="$(expand_home "$value")"
  if [[ ! -f "$value" ]]; then
    printf 'Error: no existe el archivo: %s\n' "$value" >&2
    exit 1
  fi
  parent="$(cd "$(dirname "$value")" && pwd -P)"
  base="$(basename "$value")"
  printf '%s/%s\n' "$parent" "$base"
}

select_archive_interactively() {
  local default_archive="$HOME/Downloads/source.7z" entered_path
  printf 'Ruta del source.7z [%s]: ' "$default_archive"
  read -r entered_path
  archive_arg="${entered_path:-$default_archive}"
}

stage_archive() {
  local archive_path checksum_path destination_archive destination_checksum
  local backup_dir backup_timestamp

  if [[ -z "$archive_arg" ]]; then
    select_archive_interactively
  fi
  archive_path="$(resolve_existing_file "$archive_arg")"

  if [[ -n "$checksum_arg" ]]; then
    checksum_path="$(resolve_existing_file "$checksum_arg")"
  elif [[ -f "$archive_path.sha256" ]]; then
    checksum_path="$archive_path.sha256"
  else
    checksum_path=""
  fi

  if [[ -n "$checksum_path" ]]; then
    printf 'Verifying checksum: %s\n' "$checksum_path"
    (
      cd "$(dirname "$checksum_path")"
      sha256sum -c "$(basename "$checksum_path")"
    )
  else
    printf 'WARNING: no checksum found; archive corruption cannot be checked.\n' >&2
  fi

  destination_archive="$secrets_path/source.7z"
  destination_checksum="$destination_archive.sha256"

  if [[ "$archive_path" != "$destination_archive" && -f "$destination_archive" ]]; then
    backup_dir="$secrets_path/backups"
    backup_timestamp="$(date +%Y%m%d%H%M%S)"
    mkdir -p "$backup_dir"
    chmod 700 "$backup_dir"
    cp -- "$destination_archive" "$backup_dir/source_${backup_timestamp}.7z"
    if [[ -f "$destination_checksum" ]]; then
      cp -- "$destination_checksum" "$backup_dir/source_${backup_timestamp}.7z.sha256"
    fi
    printf 'Previous archive backed up under: %s\n' "$backup_dir"
  fi

  if [[ "$archive_path" != "$destination_archive" ]]; then
    cp -- "$archive_path" "$destination_archive"
  fi
  chmod 600 "$destination_archive"

  if [[ -n "$checksum_path" ]]; then
    (
      cd "$secrets_path"
      sha256sum source.7z > source.7z.sha256
    )
    chmod 600 "$destination_checksum"
  elif [[ "$archive_path" != "$destination_archive" && -f "$destination_checksum" ]]; then
    mkdir -p "$secrets_path/backups"
    chmod 700 "$secrets_path/backups"
    mv -- "$destination_checksum" "$secrets_path/backups/stale-source-${backup_timestamp:-$(date +%Y%m%d%H%M%S)}.7z.sha256"
  fi

  printf 'Archive ready at: %s\n' "$destination_archive"
}

run_recovery() {
  local recovery_args
  require_command 7z
  require_command sha256sum
  prepare_python_environment
  stage_archive

  if [[ -z "$target_root_arg" ]]; then
    if [[ -d /dev/shm && -w /dev/shm ]]; then
      target_root_arg="/dev/shm/aegis-recovery-${USER:-user}-$$"
    elif [[ "$paranoid_mode" == "1" ]]; then
      printf 'Error: --paranoid requiere /dev/shm escribible.\n' >&2
      exit 1
    else
      target_root_arg="$secrets_path/recovery-output"
      printf 'WARNING: plaintext recovery output will be written to disk.\n' >&2
    fi
  fi
  target_root_arg="$(expand_home "$target_root_arg")"

  if [[ "$paranoid_mode" == "1" && "$target_root_arg" != /dev/shm && "$target_root_arg" != /dev/shm/* ]]; then
    printf 'Error: --paranoid requiere que --target-root este bajo /dev/shm.\n' >&2
    exit 1
  fi

  recovery_args=(
    --secrets-path "$secrets_path"
    --source-root "$secrets_path"
    --target-root "$target_root_arg"
  )
  if [[ "$paranoid_mode" == "1" ]]; then
    recovery_args+=(--paranoid)
  fi

  "$script_dir/generateTargetFromZipFile.sh" "${recovery_args[@]}"
  printf '\nEmergency plaintext inspection output generated.\n'
  printf 'Encrypted exports: %s/source\n' "$secrets_path"
  printf 'Plaintext inspection output: %s/target\n' "$target_root_arg"
  printf 'Remove the plaintext target when you finish.\n'
}

run_restore_only() {
  require_command 7z
  require_command sha256sum
  stage_archive
  "$script_dir/generateSourceFromZipFile.sh" \
    --secrets-path "$secrets_path" \
    --source-root "$secrets_path"
  printf '\nEncrypted exports restored at: %s/source\n' "$secrets_path"
  printf 'Import those encrypted exports into Aegis and Bitwarden to resume normal use.\n'
}

run_new_backup() {
  local source_path="$secrets_path/source"
  require_command 7z
  require_command sha256sum
  mkdir -p "$source_path"
  chmod 700 "$source_path"

  if [[ ! -f "$source_path/aegis-diario.json" || ! -f "$source_path/aegis-vault.json" ]]; then
    cat <<EOF
New backup directory initialized at:
  $source_path

Copy these encrypted Aegis exports into it:
  aegis-diario.json
  aegis-vault.json

Optional encrypted Bitwarden exports must be named bitwarden*.json.
Run this command again when the files are ready:
  $script_dir/bootstrap.sh --new-backup --secrets-path "$secrets_path"
EOF
    return
  fi

  "$script_dir/zipSource.sh" --secrets-path "$secrets_path"
  printf '\nEncrypted backup created at: %s/source.7z\n' "$secrets_path"
}

run_configure_dropbox() {
  require_command python3
  "$script_dir/configureDropbox.sh" "${dropbox_args[@]}"
}

prepare_base

case "$mode" in
  recover) run_recovery ;;
  restore-only) run_restore_only ;;
  new-backup) run_new_backup ;;
  configure-dropbox) run_configure_dropbox ;;
esac

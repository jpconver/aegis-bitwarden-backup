#!/usr/bin/env bash

set -euo pipefail

readonly script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
printf 'Nota: authenticateDropbox.sh ahora delega en configureDropbox.sh.\n' >&2
exec "$script_dir/configureDropbox.sh" "$@"

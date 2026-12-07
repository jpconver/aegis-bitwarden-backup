# Aegis / Bitwarden Backup Workflow

Utilities for keeping encrypted Aegis and Bitwarden exports in one encrypted
archive, with optional Dropbox upload and temporary plaintext generation for
local inspection.

The project uses three concepts:

- `source/`: encrypted exports from Aegis and Bitwarden. This is the source of truth.
- `source.7z`: encrypted archive of `source/`. This is the persistent backup.
- `target/`: decrypted derived output for inspection. This is temporary and contains plaintext secrets.

## Requirements

- `bash`
- `python3`
- `7z`
- `sha256sum`
- Python packages from `requirements.txt`

## Full PC Setup Or Recovery

For the fastest setup on a new machine, clone the repository and run the
interactive bootstrap:

```bash
mkdir -p ~/workspaces
cd ~/workspaces
git clone git@github.com:YOUR_USER/aegis-bitwarden-backup.git
cd aegis-bitwarden-backup
./bootstrap.sh
```

For normal recovery, choose **Restore for normal use**. This extracts the
original encrypted exports so you can import them into Aegis and Bitwarden.
Choose plaintext inspection only for an emergency where you need to read the
stored secrets outside the applications.

The same flows can run directly:

```bash
./bootstrap.sh --restore ~/Downloads/source.7z
./bootstrap.sh --inspect ~/Downloads/source.7z  # emergency plaintext inspection
./bootstrap.sh --new-backup
```

The older `--restore-only` and `--recover` names remain available as compatible
aliases.

The bootstrap creates the local configuration and, when decryption is needed,
the Python environment. It detects an adjacent `source.7z.sha256`, preserves an
existing archive before replacing it, and then runs the normal scripts. It does
not download from Dropbox; first place the archive in Downloads or copy it from
external storage.

## Resume Normal Operation After Recovery

Normal recovery stops with encrypted JSON exports under:

```text
$HOME/projects/security/secrets/source/
```

Import the appropriate `aegis-*.json` files into Aegis and the
`bitwarden-*.json` files into Bitwarden, using their export passwords when the
applications request them. Make all changes inside Aegis or Bitwarden, not in
`target/`. The plaintext `target/` output is only for emergency inspection and
is never used to build the next backup.

### Generate An Emergency 2FA Code Without A Phone

If you do not yet have an Android phone, generate a standard TOTP directly from
an encrypted Aegis export:

```bash
./generateOtp.py
```

Without arguments, the utility resolves `AEGIS_SECRETS_PATH` from the environment
or `~/.config/aegis/config.env`, finds `source/aegis-*.json`, and asks which
export to use when more than one exists. You can still override discovery by
passing an explicit path.

It asks for the export password, decrypts the vault only in process memory,
lists the account names without displaying their seeds, and lets you select one
entry. Copy the temporary code it prints into the service login. It does not
create `target/` or write decrypted JSON, seeds, or passwords to disk.

You can also enter a Base32 seed through a hidden prompt when no Aegis export is
available:

```bash
./generateOtp.py --manual
```

This emergency utility currently supports standard TOTP entries using SHA-1,
SHA-256, or SHA-512. It rejects HOTP, Steam, mOTP, Yandex, and other entry types
instead of producing a potentially incorrect code. Make sure the computer's
clock is synchronized before using the generated code.

## Configure Dropbox Upload (Optional)

Complete this step after recovery if you want future archives uploaded to
Dropbox. It is not required to restore or use the local backup, and it does not
download an existing archive from Dropbox.

Normally, the Dropbox app already exists in your account. Open the
[Dropbox App Console](https://www.dropbox.com/developers/apps), select that app,
and keep its **Settings** page available so you can copy the App key and reveal
the App secret when the assistant requests them. Do not put either value in a
tracked file.

Run the setup assistant and authorize the existing app in the browser:

```bash
./bootstrap.sh --configure-dropbox
```

You can also run `./configureDropbox.sh` directly when you only need to renew
or replace the credentials. The assistant asks for the App key, reads the App
secret without displaying it, opens the OAuth authorization page, and writes
the resulting credentials to `~/.config/aegis/dropbox.json` with owner-only
permissions. It never asks you to place credentials in a tracked script and
does not display the refresh token.

The existing redirect URI and permissions should remain configured in Dropbox.
If authorization fails, verify that **Settings -> OAuth 2 -> Redirect URIs**
contains exactly `http://127.0.0.1:53682/callback`, and that **Permissions** has
`files.content.write` enabled. An app in **Development** status is sufficient
when it is used only with your own Dropbox account.

Once configured, upload the current archive with:

```bash
./uploadToDropbox.sh
```

## Update The Backup After Changes

Use this flow when Aegis or Bitwarden changed and you need to refresh the
backup.

Export the changed vaults from Aegis or Bitwarden, then copy the encrypted JSON
files into:

```text
$AEGIS_SECRETS_PATH/source/
```

Use the filenames documented under **Expected Source Files** below. Replace only
the files that changed.

Rebuild the encrypted archive:

```bash
cd ~/workspaces/aegis-bitwarden-backup
./zipSource.sh
```

The archive password is requested twice and must match. The script writes
`source.7z`, writes `source.7z.sha256`, and backs up any previous archive under
`backups/`.

Upload the new archive if Dropbox upload is configured:

```bash
./uploadToDropbox.sh
```

This is the normal working loop:

```text
Aegis / Bitwarden
  -> encrypted JSON exports
  -> source/
  -> source.7z
  -> Dropbox or external storage
```

There is no supported flow that edits `target/` and encrypts it back into an
application export.

## Manual Setup And Recovery

Use this section to customize paths or troubleshoot the bootstrap.

### Common Setup

```bash
mkdir -p ~/workspaces
cd ~/workspaces
git clone git@github.com:YOUR_USER/aegis-bitwarden-backup.git
cd aegis-bitwarden-backup
source ./setup_venv.sh
```

Create the local config and base secrets directory:

```bash
mkdir -p ~/.config/aegis "$HOME/projects/security/secrets"
cat > ~/.config/aegis/config.env <<'EOF'
AEGIS_SECRETS_PATH="$HOME/projects/security/secrets"
AEGIS_STATE_DIR="$HOME/.config/aegis"
AEGIS_DROPBOX_CREDENTIALS_FILE="$HOME/.config/aegis/dropbox.json"
EOF
```

### Restore Encrypted Exports For Normal Use

```bash
recovery_secrets="$HOME/projects/security/secrets"
cp ~/Downloads/source.7z "$recovery_secrets/source.7z"
if [[ -f ~/Downloads/source.7z.sha256 ]]; then
  cp ~/Downloads/source.7z.sha256 "$recovery_secrets/source.7z.sha256"
fi

./generateSourceFromZipFile.sh \
  --secrets-path "$recovery_secrets" \
  --source-root "$recovery_secrets"
```

### Generate Plaintext For Emergency Inspection

```bash
./generateTargetFromZipFile.sh \
  --secrets-path "$recovery_secrets" \
  --source-root "$recovery_secrets" \
  --target-root /dev/shm/aegis-recovery
```

This requests the archive password, the Aegis export password, and one password
for each Bitwarden export. Remove `/dev/shm/aegis-recovery/target/` when you
finish inspecting it.

### Initialize A New Backup Manually

Create `$HOME/projects/security/secrets/source/`, place the encrypted exports
listed below in it, and run:

```bash
./zipSource.sh
```

## Configuration

Scripts resolve paths in this order:

1. CLI flags such as `--secrets-path`
2. Environment variables
3. `~/.config/aegis/config.env`, or the file pointed to by `AEGIS_CONFIG_FILE`
4. Defaults under `~/projects/security/secrets` and `~/.config/aegis`

Supported config values:

```text
AEGIS_SECRETS_PATH
AEGIS_STATE_DIR
AEGIS_DROPBOX_CREDENTIALS_FILE
```

## Expected Source Files

Place encrypted exports in `source/` with these names:

```text
aegis-diario.json
aegis-vault.json
bitwarden-diario.json
bitwarden-vault.json
```

The Aegis files must be encrypted Aegis JSON exports.

Bitwarden files are optional, but when present they must be password-protected
encrypted JSON exports. The derived plaintext Bitwarden JSON is written only to
`target/`. Target generation asks for the password of each Bitwarden export
separately, so the vaults do not need to share a password.

### In Short: Which Script to Use

- `generateSourceFromZipFile.sh`: extracts the original files from the backup.
  It opens `source.7z` and restores `source/`, but the Aegis and Bitwarden
  exports remain encrypted. Use it when you only need to restore or preserve
  the source files without viewing their secrets.
- `generateTargetFromZipFile.sh`: restores the backup and makes its contents
  readable. It first performs the same restore as the previous script, then
  decrypts the exports into `target/`. Use it when you need to inspect the
  recovered keys and data; `target/` contains sensitive plaintext information.

## Inspect Derived Plaintext

Generate `target/` from the current source:

```bash
./generateTargetFromSource.sh
```

Expected derived files:

```text
aegis-diario-json
aegis-vault-json
bitwarden-diario-json
bitwarden-vault-json
```

The Aegis outputs are plaintext seed summaries despite their legacy `-json`
names. The Bitwarden outputs are decrypted JSON documents. All of them contain
sensitive plaintext and are intended only for inspection.

By default, `target/` is kept so you can inspect the generated plaintext files.
Use `--cleanup-target` to remove it automatically before the script exits.

## RAM-Backed Paths

When `/dev/shm` exists and is writable, restore and target generation default to
RAM-backed paths. You can also pass explicit roots:

```bash
./generateSourceFromZipFile.sh --source-root /dev/shm/aegis-source
./generateTargetFromSource.sh --source-root /dev/shm/aegis-source --target-root /dev/shm/aegis-target
./zipSource.sh --source-root /dev/shm/aegis-source
```

Use `--paranoid` to require `/dev/shm` for restore or target generation.

## Exporting Files

### Aegis

In Aegis:

1. Open `Settings -> Import & Export -> Export`.
2. Select `Aegis (.json)`.
3. Enable `Encrypt the vault`.
4. Save the file.
5. Copy it into `source/` as either `aegis-diario.json` or `aegis-vault.json`.

### Bitwarden

In each Bitwarden vault:

1. Open `Settings -> Vault Options -> Export`.
2. Select `Json (Encrypted)`.
3. Select `Use same vault password`.
4. Save the file.
5. Copy it into `source/` as either `bitwarden-diario.json` or `bitwarden-vault.json`.

## Recreate The Dropbox App (Only If Needed)

This is not part of a normal laptop recovery. Use these instructions only if
the original Dropbox app was deleted, its configuration is no longer
available, or you are moving the backup to another Dropbox account.

In the [Dropbox App Console](https://www.dropbox.com/developers/apps), select
**Create app** and configure it as follows:

1. Under **Choose an API**, select **Scoped access**.
2. Under **Choose the type of access you need**, select **App folder**. The
   backup utility does not need access to the rest of your Dropbox.
3. Enter a unique, backup-specific app name and select **Create app**.
4. Open **Permissions**, enable only `files.content.write`, and submit the
   change.
5. Open **Settings** and add this exact value under **OAuth 2 -> Redirect URIs**:

   ```text
   http://127.0.0.1:53682/callback
   ```

6. Turn off **Allow public clients**. The current assistant uses the OAuth code
   flow with an App secret, not PKCE or the implicit grant.
7. Do not generate a temporary access token. Run
   `./bootstrap.sh --configure-dropbox` and let the assistant complete OAuth and
   create the refresh-token credentials instead.

The App key identifies the application, while the App secret and refresh token
are credentials and must not be shared or committed. With **App folder**
access, the default upload is stored under approximately:

```text
Dropbox/Apps/<app-name>/backups/source.7z
Dropbox/Apps/<app-name>/backups/source.7z.sha256
```

For background on these choices, see Dropbox's official
[Developer Console guide](https://docs.dropboxapi.com/dropbox-api/docs/get-started/tutorial/app-console)
and [OAuth guide](https://docs.dropboxapi.com/dropbox-api/docs/oauth).

## Advanced Dropbox Upload Options

The normal upload includes `source.7z` and its checksum. To call Python
directly:

```bash
python3 ./uploadToDropbox.py \
  --credentials-file ~/.config/aegis/dropbox.json \
  --include-checksum
```

Upload to a specific Dropbox folder:

```bash
python3 ./uploadToDropbox.py \
  --credentials-file ~/.config/aegis/dropbox.json \
  --dropbox-folder /backups/aegis
```

## Scripts

- `bootstrap.sh`: automates first-time setup, local archive recovery, and new-backup initialization.
- `configureDropbox.sh`: securely configures local Dropbox OAuth credentials.
- `zipSource.sh`: compresses `source/` into `source.7z` and writes `source.7z.sha256`.
- `generateSourceFromZipFile.sh`: verifies the checksum when present and restores `source/`.
- `generateTargetFromSource.sh`: generates temporary decrypted `target/` output.
- `generateTargetFromZipFile.sh`: restores `source/` and then generates `target/`.
- `decodeAegis.py`: decrypts encrypted Aegis JSON exports.
- `decodeBitwarden.py`: decrypts password-protected encrypted Bitwarden JSON exports.
- `generateOtp.py`: generates one emergency TOTP without persisting decrypted Aegis data.
- `authenticateDropbox.py`: creates the initial Dropbox refresh-token credentials file.
- `uploadToDropbox.py`: uploads `source.7z` and optionally its checksum.
- `copyToUsb.sh`: copies the archive, checksum, and backups to removable storage.
- `testSmoke.sh`: runs smoke tests.

Most scripts support `--help`:

```bash
./bootstrap.sh --help
./configureDropbox.sh --help
./generateOtp.py --help
./zipSource.sh --help
./generateSourceFromZipFile.sh --help
./generateTargetFromSource.sh --help
./generateTargetFromZipFile.sh --help
```

## Security Model

- Normal workflows prompt for passwords interactively.
- `generateOtp.py` decrypts Aegis data only in process memory and disables core dumps when supported.
- The shell scripts pass decoder passwords to Python through `stdin`, not through argv or environment variables.
- `target/` is kept by default for inspection. Use `--cleanup-target` when you want it removed automatically on exit.
- `source.7z.sha256` detects accidental corruption only. It is not an authenticity check if an attacker can replace both files.
- `7z` requires passwords via `-p...`, so `zipSource.sh` and `generateSourceFromZipFile.sh` still have residual argv exposure while `7z` is running.

## Password Handling

Use interactive prompts for normal operation.

The Python decoders also support:

- `--password-stdin` for tests or controlled local automation.
- `--password` as an unsafe compatibility mode. It prints a warning because it exposes secrets through argv.
- `--no-output` to validate password and format without writing decrypted output.

Examples:

```bash
python3 ./decodeAegis.py export-aegis.json --no-output
python3 ./decodeBitwarden.py export-bitwarden.json --no-output
printf '%s\n' 'password' | python3 ./decodeBitwarden.py export-bitwarden.json --password-stdin --no-output
```

## Physical Recovery Codes

Keep physical recovery or verification codes separately from this digital
backup. Include the generation date, group labels, and enough context to know
which service each code belongs to. Store the paper in a secure physical
location and destroy outdated versions.

## Testing

Run the smoke suite:

```bash
./testSmoke.sh
```

## Public Repository Checklist

Before publishing a repository that uses these scripts, make sure these are not
tracked:

- `source/`
- `target/`
- `source.7z`
- `source.7z.sha256`
- `backups/`
- local Dropbox credentials JSON files
- real Aegis or Bitwarden exports

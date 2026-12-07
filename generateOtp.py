#!/usr/bin/env python3
"""Generate an emergency TOTP without persisting decrypted Aegis data."""

import argparse
import base64
import binascii
import getpass
import hashlib
import hmac
import json
import os
import resource
import struct
import sys
import time
from pathlib import Path

from config import load_config_file, resolve_secrets_path
from decodeAegis import decrypt_db, decrypt_master_key, find_password_slot, load_json


SUPPORTED_ALGORITHMS = {
    "SHA1": hashlib.sha1,
    "SHA256": hashlib.sha256,
    "SHA512": hashlib.sha512,
}


def disable_core_dumps() -> None:
    try:
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    except (OSError, ValueError):
        pass


def decode_base32_secret(secret: str) -> bytes:
    normalized = "".join(secret.split()).replace("-", "").upper()
    if not normalized:
        raise ValueError("la semilla está vacía")
    normalized += "=" * ((8 - len(normalized) % 8) % 8)
    try:
        return base64.b32decode(normalized, casefold=True)
    except binascii.Error as exc:
        raise ValueError("la semilla no es Base32 válida") from exc


def generate_totp(
    secret: str,
    *,
    algorithm: str = "SHA1",
    digits: int = 6,
    period: int = 30,
    timestamp: int | None = None,
) -> tuple[str, int]:
    algorithm = algorithm.upper().replace("-", "")
    digest = SUPPORTED_ALGORITHMS.get(algorithm)
    if digest is None:
        raise ValueError(f"algoritmo no soportado: {algorithm}")
    if not 1 <= digits <= 10:
        raise ValueError("digits debe estar entre 1 y 10")
    if period <= 0:
        raise ValueError("period debe ser mayor que cero")

    current_time = int(time.time()) if timestamp is None else int(timestamp)
    counter = current_time // period
    key = decode_base32_secret(secret)
    digest_bytes = hmac.new(key, struct.pack(">Q", counter), digest).digest()
    offset = digest_bytes[-1] & 0x0F
    binary = struct.unpack(">I", digest_bytes[offset : offset + 4])[0] & 0x7FFFFFFF
    code = str(binary % (10**digits)).zfill(digits)
    remaining = period - (current_time % period)
    return code, remaining


def load_aegis_entries(encrypted_path: Path, password: str) -> list[dict]:
    vault = load_json(encrypted_path)
    if vault.get("version") != 1:
        raise ValueError("versión de vault Aegis no soportada")
    slot = find_password_slot(vault)
    master_key = decrypt_master_key(slot, password)
    try:
        plain = decrypt_db(vault, master_key)
        entries = plain.get("entries")
        if not isinstance(entries, list):
            raise ValueError("el vault Aegis no contiene una lista de entradas")
        return entries
    finally:
        master_key = None


def safe_label(value: object) -> str:
    text = str(value or "")
    return "".join(char if char.isprintable() and char not in "\r\n\t" else "?" for char in text)


def entry_label(entry: dict) -> str:
    issuer = safe_label(entry.get("issuer")) or "Sin issuer"
    name = safe_label(entry.get("name")) or "Sin nombre"
    return f"{issuer} — {name}"


def discover_aegis_exports(secrets_path: Path | None = None) -> list[Path]:
    base_path = secrets_path or resolve_secrets_path(load_config_file())
    source_path = base_path / "source"
    if not source_path.is_dir():
        return []
    return sorted(path for path in source_path.glob("aegis-*.json") if path.is_file())


def select_aegis_export(paths: list[Path]) -> Path:
    if not paths:
        configured_path = resolve_secrets_path(load_config_file()) / "source"
        raise ValueError(f"no se encontraron exports aegis-*.json en {configured_path}")
    if len(paths) == 1:
        print(f"Usando export Aegis: {paths[0]}")
        return paths[0]

    print("Exports Aegis disponibles:")
    for index, path in enumerate(paths, start=1):
        print(f"  {index}) {safe_label(path.name)}")
    if not sys.stdin.isatty():
        raise ValueError("hay varios exports; indica el path explícitamente")
    raw_choice = input("Selecciona un export: ").strip()
    try:
        requested_index = int(raw_choice)
    except ValueError as exc:
        raise ValueError("la selección debe ser un número") from exc
    if requested_index < 1 or requested_index > len(paths):
        raise ValueError("el número de export está fuera de rango")
    return paths[requested_index - 1]


def select_entry(entries: list[dict], requested_index: int | None) -> dict:
    if not entries:
        raise ValueError("el vault Aegis no contiene entradas")

    print("Entradas disponibles:")
    for index, entry in enumerate(entries, start=1):
        otp_type = safe_label(entry.get("type")) or "unknown"
        suffix = "" if otp_type == "totp" else f" [no soportado: {otp_type}]"
        print(f"  {index}) {entry_label(entry)}{suffix}")

    if requested_index is None:
        if not sys.stdin.isatty():
            raise ValueError("usa --entry N cuando stdin no es interactivo")
        raw_choice = input("Selecciona una entrada: ").strip()
        try:
            requested_index = int(raw_choice)
        except ValueError as exc:
            raise ValueError("la selección debe ser un número") from exc

    if requested_index < 1 or requested_index > len(entries):
        raise ValueError("el número de entrada está fuera de rango")
    return entries[requested_index - 1]


def totp_parameters(entry: dict) -> tuple[str, str, int, int]:
    otp_type = str(entry.get("type", "")).lower()
    if otp_type != "totp":
        raise ValueError(
            f"la entrada es de tipo {otp_type or 'desconocido'}; esta versión solo soporta TOTP"
        )
    info = entry.get("info")
    if not isinstance(info, dict):
        raise ValueError("la entrada TOTP no contiene parámetros válidos")
    return (
        str(info.get("secret", "")),
        str(info.get("algo", "SHA1")),
        int(info.get("digits", 6)),
        int(info.get("period", 30)),
    )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Genera un TOTP sin guardar datos descifrados de Aegis."
    )
    parser.add_argument(
        "aegis_export",
        nargs="?",
        help="Export cifrado de Aegis (default: busca source/aegis-*.json)",
    )
    parser.add_argument(
        "--manual",
        action="store_true",
        help="Solicita una semilla Base32 de forma oculta en vez de leer Aegis",
    )
    parser.add_argument("--entry", type=int, help="Número de entrada Aegis")
    parser.add_argument(
        "--password-stdin",
        action="store_true",
        help="Lee la contraseña de Aegis desde stdin (automatización controlada)",
    )
    parser.add_argument("--algorithm", default="SHA1", help="Algoritmo para --manual")
    parser.add_argument("--digits", type=int, default=6, help="Dígitos para --manual")
    parser.add_argument("--period", type=int, default=30, help="Período para --manual")
    return parser


def main() -> int:
    os.umask(0o077)
    disable_core_dumps()
    parser = build_parser()
    args = parser.parse_args()

    if args.manual and args.aegis_export:
        parser.error("usa un export Aegis o --manual, no ambos")
    if args.manual and (args.entry is not None or args.password_stdin):
        parser.error("--entry y --password-stdin solo aplican a un export Aegis")

    try:
        if args.manual:
            secret = getpass.getpass("Semilla Base32: ")
            label = "Entrada manual"
            algorithm, digits, period = args.algorithm, args.digits, args.period
        else:
            encrypted_path = (
                Path(args.aegis_export)
                if args.aegis_export
                else select_aegis_export(discover_aegis_exports())
            )
            if not encrypted_path.is_file():
                raise ValueError(f"no existe el export cifrado: {encrypted_path}")
            password = (
                sys.stdin.readline().rstrip("\r\n")
                if args.password_stdin
                else getpass.getpass("Password del export de Aegis: ")
            )
            entries = load_aegis_entries(encrypted_path, password)
            password = None
            entry = select_entry(entries, args.entry)
            label = entry_label(entry)
            secret, algorithm, digits, period = totp_parameters(entry)
            entries = None
            entry = None

        code, remaining = generate_totp(
            secret,
            algorithm=algorithm,
            digits=digits,
            period=period,
        )
        print()
        print(label)
        print(f"Código: {code}")
        print(f"Vence en: {remaining} segundos")
        return 0
    except (ValueError, KeyError, TypeError, json.JSONDecodeError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1
    except Exception:
        print(
            "Error: no se pudo descifrar el export. Verifica la contraseña y el formato.",
            file=sys.stderr,
        )
        return 2
    finally:
        if "secret" in locals():
            secret = None


if __name__ == "__main__":
    raise SystemExit(main())

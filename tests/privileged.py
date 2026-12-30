#!/usr/bin/env python3
"""Configuración y utilidades comunes para las pruebas con privilegios de root.

La contraseña se lee de la variable `ROOT_PASSWORD` declarada en un archivo
local (por defecto `tests/root_password.env`, ignorado por git; se puede
cambiar con `TUXWARPD_ROOT_PASSWORD_FILE`) y se entrega a `sudo -S` únicamente
por stdin, nunca por argumentos ni en salida. Si el proceso ya es root no se lee
la contraseña.
"""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_PASSWORD_FILE = ROOT / "tests" / "root_password.env"
PASSWORD_KEYS = ("ROOT_PASSWORD", "TUXWARPD_ROOT_PASSWORD")
SUDO_TIMEOUT_S = 60


class PrivilegedError(RuntimeError):
    """Error controlado de la configuración o ejecución privilegiada."""


def is_root() -> bool:
    """True si el proceso actual se ejecuta como root."""
    return os.geteuid() == 0


def password_file() -> Path:
    """Ruta del archivo con la variable `ROOT_PASSWORD`."""
    override = os.environ.get("TUXWARPD_ROOT_PASSWORD_FILE", "").strip()
    return Path(override) if override else DEFAULT_PASSWORD_FILE


def _strip_quotes(value: str) -> str:
    if (
        len(value) >= 2
        and value[0] == value[-1]
        and value[0] in ("'", '"')
    ):
        return value[1:-1]
    return value


def read_root_password(path: Path | None = None) -> str:
    """Lee `ROOT_PASSWORD` del archivo `KEY=VALUE` indicado."""
    target = path or password_file()
    if not target.is_file():
        raise PrivilegedError(
            f"no existe {target}. Crea el archivo con `chmod 600 {target}` y "
            "define la variable ROOT_PASSWORD=<contraseña>"
        )
    try:
        mode = target.stat().st_mode
    except OSError as exc:
        raise PrivilegedError(f"no se puede consultar {target}: {exc}") from exc
    if mode & 0o077:
        print(
            f"AVISO: {target} es accesible por grupo/otros; se recomienda "
            f"`chmod 600 {target}`",
            flush=True,
        )
    try:
        text = target.read_text(encoding="utf-8")
    except OSError as exc:
        raise PrivilegedError(f"no se puede leer {target}: {exc}") from exc
    for raw in text.splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line[len("export ") :].strip()
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        if key.strip() in PASSWORD_KEYS:
            password = _strip_quotes(value.strip())
            if password:
                return password
    raise PrivilegedError(
        f"la variable ROOT_PASSWORD está vacía o no existe en {target}"
    )


def sanitize(text: str, password: str) -> str:
    """Elimina la contraseña de cualquier texto antes de mostrarlo."""
    return text.replace(password, "***") if password else text


def sudo_auth_failed(output: str) -> bool:
    """True si la salida de `sudo` indica autenticación fallida."""
    low = output.lower()
    return (
        "incorrect password" in low
        or "sorry, try again" in low
        or "a password is required" in low
        or "a terminal is required" in low
    )


def run_as_root(
    args: list[str],
    password: str = "",
    cwd: Path = ROOT,
    timeout: int = SUDO_TIMEOUT_S,
) -> subprocess.CompletedProcess[str]:
    """Ejecuta `args` como root (directo si ya lo somos, si no vía `sudo -S`).

    La contraseña se pasa únicamente por stdin con `-k` (sin credenciales
    cacheadas) y `-p ""` (sin prompt visible).
    """
    try:
        if is_root():
            return subprocess.run(
                args,
                cwd=str(cwd),
                capture_output=True,
                text=True,
                timeout=timeout,
            )
        sudo = shutil.which("sudo")
        if sudo is None:
            raise PrivilegedError(
                "sudo no está disponible y el usuario actual no es root"
            )
        return subprocess.run(
            [sudo, "-k", "-S", "-p", "", *args],
            cwd=str(cwd),
            input=password + "\n",
            capture_output=True,
            text=True,
            timeout=timeout,
        )
    except subprocess.TimeoutExpired as exc:
        raise PrivilegedError(
            f"tiempo de espera agotado ejecutando {' '.join(args)}"
        ) from exc

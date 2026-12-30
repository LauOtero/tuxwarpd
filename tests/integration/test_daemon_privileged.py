#!/usr/bin/env python3
"""Prueba E2E del daemon `tuxwarpd` ejecutado como root.

Usa la configuración de privilegios común (`tests/privileged.py`): lee la
contraseña de root de `ROOT_PASSWORD` en `tests/root_password.env` (override
con `TUXWARPD_ROOT_PASSWORD_FILE`) y lanza el daemon con `sudo -S`, pasando la
contraseña únicamente por stdin (nunca por argumentos ni en mensajes de error).

Con todos los permisos comprueba:
1. `tuxwarpd --check <config>`: arranque y validación completa.
2. `tuxwarpd --once <config>`: un ciclo del bucle principal y parada limpia.
3. Tiempo real duro si el kernel lo soporta (`rt_mode=RtMode.hard`,
   `degradado=False`) y afinidad/memlock aplicados en Linux.
4. Socket de control UDS y región SHM creados correctamente.
5. Sin trazas ni errores en la salida.

Uso:
    # Editar tests/root_password.env (chmod 600) y poner ROOT_PASSWORD=...
    pixi run test-privileged

Para usar una configuración real con NICs:
    TUXWARPD_PRIV_CONFIG=/etc/tuxwarp/tuxwarpd.conf pixi run test-privileged

Si ya se ejecuta como root, no se invoca `sudo` ni se lee la contraseña.
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from tests.privileged import (  # noqa: E402
    PrivilegedError,
    is_root,
    password_file,
    read_root_password,
    run_as_root,
    sanitize,
    sudo_auth_failed,
)

TIMEOUT_S = 60


def ensure_daemon(root: Path) -> Path:
    """Devuelve `build/tuxwarpd`, compilándolo si no existe o está obsoleto."""
    daemon = root / "build" / "tuxwarpd"
    sources = root / "src" / "tuxwarpd"
    needs_build = not daemon.is_file()
    if not needs_build and sources.is_dir():
        latest = max(
            (p.stat().st_mtime for p in sources.rglob("*.mojo")),
            default=0.0,
        )
        needs_build = latest > daemon.stat().st_mtime
    if os.environ.get("TUXWARPD_REBUILD", "").strip() == "1":
        needs_build = True
    if not needs_build:
        return daemon
    print("[build] compilando build/tuxwarpd con -O3...", flush=True)
    try:
        proc = subprocess.run(
            ["pixi", "run", "build"],
            cwd=str(root),
            capture_output=True,
            text=True,
            timeout=600,
        )
    except subprocess.TimeoutExpired as exc:
        raise PrivilegedError(
            "tiempo de espera agotado compilando el daemon"
        ) from exc
    if proc.returncode != 0 or not daemon.is_file():
        detail = (proc.stderr or proc.stdout or "").strip()[-500:]
        raise PrivilegedError(f"falló la compilación del daemon:\n{detail}")
    return daemon


def write_config(root: Path, control_socket: str) -> tuple[Path, bool]:
    """Configuración mínima (sin NICs) o la indicada por TUXWARPD_PRIV_CONFIG.

    Devuelve `(ruta, es_temporal)`.
    """
    override = os.environ.get("TUXWARPD_PRIV_CONFIG", "").strip()
    if override:
        path = Path(override)
        if not path.is_file():
            raise PrivilegedError(f"TUXWARPD_PRIV_CONFIG no existe: {path}")
        return path, False
    path = root / "build" / f"tuxwarpd-priv-{os.getpid()}.conf"
    path.write_text(
        "AUTO_ISOLATED_CORES=yes\n"
        "ISOLATED_CORE=auto\n"
        "ISOLATED_CORE_ALL_THREADS=yes\n"
        f"CONTROL_SOCKET={control_socket}\n",
        encoding="utf-8",
    )
    return path, True


def _require(output: str, needle: str, context: str) -> str:
    for line in output.splitlines():
        if needle in line:
            return line
    raise PrivilegedError(
        f"no se encontró {needle!r} en la salida de {context}:\n{output}"
    )


def validate_check_output(output: str) -> None:
    """Valida la salida de `tuxwarpd --check` ejecutado como root."""
    kernel_line = _require(output, "kernel_rt=", "--check")
    hard_kernel = (
        "kernel_rt=RtSupport.full" in kernel_line
        or "kernel_rt=RtSupport.realtime" in kernel_line
    )
    if hard_kernel:
        if "rt_mode=RtMode.hard" not in kernel_line:
            raise PrivilegedError(
                "el kernel soporta tiempo real duro pero con root no se aplicó "
                f"RtMode.hard:\n{kernel_line}"
            )
        if "degradado=False" not in kernel_line:
            raise PrivilegedError(
                f"el enlace RT apareció degradado con root:\n{kernel_line}"
            )
    if sys.platform.startswith("linux"):
        if "afinidad=True" not in kernel_line:
            raise PrivilegedError(
                f"no se aplicó afinidad de CPU con root:\n{kernel_line}"
            )
        if "memlock=True" not in kernel_line:
            raise PrivilegedError(
                f"no se bloqueó memoria (mlockall) con root:\n{kernel_line}"
            )
    _require(output, "control socket en ", "--check")
    _require(output, "SHM ", "--check")
    _require(output, "check completado", "--check")


def validate_once_output(output: str) -> None:
    """Valida la salida de `tuxwarpd --once` ejecutado como root."""
    _require(output, "parando (envíos=", "--once")
    _require(output, "SHM ", "--once")


def main() -> int:
    password = ""
    temp_config: Path | None = None
    control_socket = f"/tmp/tuxwarpd-priv-{os.getpid()}.sock"
    try:
        if not is_root():
            password = read_root_password(password_file())
        else:
            print("[info] ya se ejecuta como root; no se lee contraseña")
        daemon = ensure_daemon(ROOT)
        config, is_temp = write_config(ROOT, control_socket)
        if is_temp:
            temp_config = config
        print(f"[info] daemon={daemon} config={config}")
        for mode, validator in (
            ("--check", validate_check_output),
            ("--once", validate_once_output),
        ):
            proc = run_as_root(
                [str(daemon), mode, str(config)], password, ROOT, TIMEOUT_S
            )
            output = (proc.stdout or "") + (proc.stderr or "")
            safe_output = sanitize(output, password)
            if proc.returncode != 0:
                if sudo_auth_failed(safe_output):
                    raise PrivilegedError(
                        "la contraseña de root no es válida (sudo rechazó "
                        f"la autenticación):\n{safe_output.strip()}"
                    )
                raise PrivilegedError(
                    f"tuxwarpd {mode} falló con rc={proc.returncode}:\n"
                    f"{safe_output.strip()}"
                )
            if "Traceback" in safe_output:
                raise PrivilegedError(
                    f"traza inesperada en tuxwarpd {mode}:\n{safe_output.strip()}"
                )
            validator(safe_output)
            print(f"[OK] tuxwarpd {mode} como root")
            for line in safe_output.splitlines():
                if line.startswith("tuxwarpd:"):
                    print("     " + line)
        print("OK: prueba privilegiada del daemon superada")
        return 0
    except PrivilegedError as exc:
        print(f"FALLO: {exc}", file=sys.stderr)
        return 1
    finally:
        if temp_config is not None:
            try:
                temp_config.unlink(missing_ok=True)
            except OSError:
                pass
        try:
            Path(control_socket).unlink(missing_ok=True)
        except OSError:
            pass


if __name__ == "__main__":
    raise SystemExit(main())

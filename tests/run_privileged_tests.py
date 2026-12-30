#!/usr/bin/env python3
"""Ejecuta como root todas las pruebas de `tuxwarpd` con la configuración común.

Descubre automáticamente:
- suites Mojo `tests/**/test_*.mojo` (se compilan AOT como usuario y se
  ejecutan como root, para ejercitar con todos los permisos SCHED_FIFO,
  afinidad, `mlockall`, sockets L2 crudos, señales, SHM y control UDS);
- pruebas Python `tests/**/test_*.py` (se ejecutan y usan `tests/privileged.py`
  para elevar sus comandos concretos).

La contraseña de root se lee de `ROOT_PASSWORD` en `tests/root_password.env`
(o `TUXWARPD_ROOT_PASSWORD_FILE`) y se pasa a `sudo -S` únicamente por stdin.
Si ya se ejecuta como root no se lee ninguna contraseña.

Uso:
    pixi run test-privileged

Si un cambio en las fuentes requiere recompilar los binarios de prueba:
    TUXWARPD_REBUILD=1 pixi run test-privileged
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from tests.privileged import (  # noqa: E402
    PrivilegedError,
    is_root,
    read_root_password,
    run_as_root,
    sanitize,
    sudo_auth_failed,
)

INCLUDE_ARGS = (
    "-O3",
    "-I",
    "src/tux_framework_common",
    "-I",
    "src/tux_framework_gpu",
    "-I",
    "src",
)
MOJO_SUITE_TIMEOUT_S = 180
PYTHON_TEST_TIMEOUT_S = 300


def latest_source_mtime(root: Path) -> float:
    """Mtime más reciente de las fuentes Mojo del workspace."""
    latest = 0.0
    for rel in ("src/tuxwarpd", "src/tux_framework", "src/tux_framework_common", "src/tux_framework_gpu"):
        base = root / rel
        if not base.is_dir():
            continue
        for path in base.rglob("*.mojo"):
            try:
                latest = max(latest, path.stat().st_mtime)
            except OSError:
                continue
    return latest


def _mojo_build_prefix() -> list[str]:
    mojo = shutil.which("mojo")
    if mojo:
        return [mojo, "build"]
    return ["pixi", "run", "mojo", "build"]


def build_mojo_suite(root: Path, suite: Path, sources_mtime: float) -> Path:
    """Compila una suite Mojo AOT en `build/tests/` como usuario normal."""
    out_dir = root / "build" / "tests"
    out_dir.mkdir(parents=True, exist_ok=True)
    binary = out_dir / suite.stem
    needs_build = not binary.is_file()
    if not needs_build:
        try:
            needs_build = (
                suite.stat().st_mtime > binary.stat().st_mtime
                or sources_mtime > binary.stat().st_mtime
            )
        except OSError:
            needs_build = True
    if os.environ.get("TUXWARPD_REBUILD", "").strip() == "1":
        needs_build = True
    if not needs_build:
        return binary
    print(f"[build] {suite.relative_to(root)} -> {binary.relative_to(root)}", flush=True)
    cmd = [
        *_mojo_build_prefix(),
        *INCLUDE_ARGS,
        "-o",
        str(binary),
        str(suite),
    ]
    try:
        proc = subprocess.run(
            cmd,
            cwd=str(root),
            capture_output=True,
            text=True,
            timeout=600,
        )
    except subprocess.TimeoutExpired as exc:
        raise PrivilegedError(
            f"tiempo de espera agotado compilando {suite}"
        ) from exc
    if proc.returncode != 0 or not binary.is_file():
        detail = (proc.stderr or proc.stdout or "").strip()[-500:]
        raise PrivilegedError(
            f"falló la compilación de {suite.relative_to(root)}:\n{detail}"
        )
    return binary


def summary_line(output: str) -> str:
    """Última línea de resumen `Summary [...]` de una suite Mojo."""
    for line in reversed(output.splitlines()):
        if line.strip().startswith("Summary"):
            return line.strip()
    return ""


def run_mojo_suite(
    root: Path, suite: Path, binary: Path, password: str
) -> tuple[bool, str]:
    """Ejecuta el binario de la suite como root y devuelve `(ok, detalle)`."""
    try:
        proc = run_as_root(
            [str(binary)], password, root, MOJO_SUITE_TIMEOUT_S
        )
    except PrivilegedError as exc:
        return False, str(exc)
    output = sanitize((proc.stdout or "") + (proc.stderr or ""), password)
    if proc.returncode != 0:
        if sudo_auth_failed(output):
            return False, (
                "autenticación de root rechazada por sudo:\n"
                + output.strip()
            )
        return False, (
            f"rc={proc.returncode} en {suite.relative_to(root)}:\n"
            + output.strip()
        )
    return True, summary_line(output)


def run_python_test(root: Path, test: Path) -> tuple[bool, str]:
    """Ejecuta una prueba Python de integración (los privilegios los gestiona ella)."""
    try:
        proc = subprocess.run(
            [sys.executable, str(test)],
            cwd=str(root),
            capture_output=True,
            text=True,
            timeout=PYTHON_TEST_TIMEOUT_S,
        )
    except subprocess.TimeoutExpired:
        return False, f"tiempo de espera agotado en {test.relative_to(root)}"
    output = (proc.stdout or "") + (proc.stderr or "")
    if proc.returncode != 0:
        return False, (
            f"rc={proc.returncode} en {test.relative_to(root)}:\n"
            + output.strip()
        )
    last = ""
    for line in output.splitlines():
        if line.startswith("OK:"):
            last = line.strip()
    return True, (last or f"{test.name} superada")


def main() -> int:
    mojo_suites = sorted((ROOT / "tests").rglob("test_*.mojo"))
    python_tests = sorted(
        p
        for p in (ROOT / "tests").rglob("test_*.py")
        if p.name != Path(__file__).name
    )
    if not mojo_suites and not python_tests:
        print("FALLO: no se encontraron pruebas privilegiadas", file=sys.stderr)
        return 1
    try:
        if is_root():
            password = ""
            print("[info] ya se ejecuta como root; no se lee contraseña")
        else:
            password = read_root_password()
        sources_mtime = latest_source_mtime(ROOT)
        failures: list[str] = []
        for suite in mojo_suites:
            try:
                binary = build_mojo_suite(ROOT, suite, sources_mtime)
            except PrivilegedError as exc:
                failures.append(str(exc))
                print(f"[FALLO] {suite.relative_to(ROOT)}: {exc}", flush=True)
                break
            ok, detail = run_mojo_suite(ROOT, suite, binary, password)
            if ok:
                print(
                    f"[OK] {suite.relative_to(ROOT)} como root"
                    + (f" — {detail}" if detail else ""),
                    flush=True,
                )
            else:
                failures.append(f"{suite.relative_to(ROOT)}: {detail}")
                print(
                    f"[FALLO] {suite.relative_to(ROOT)}: {detail}",
                    flush=True,
                )
                if sudo_auth_failed(detail):
                    break
        if not failures:
            for test in python_tests:
                ok, detail = run_python_test(ROOT, test)
                if ok:
                    print(
                        f"[OK] {test.relative_to(ROOT)} como root"
                        + (f" — {detail}" if detail else ""),
                        flush=True,
                    )
                else:
                    failures.append(f"{test.relative_to(ROOT)}: {detail}")
                    print(
                        f"[FALLO] {test.relative_to(ROOT)}: {detail}",
                        flush=True,
                    )
        total = len(mojo_suites) + len(python_tests)
        if failures:
            print(
                f"FALLO: {len(failures)} de {total} pruebas privilegiadas "
                "con errores",
                file=sys.stderr,
            )
            return 1
        print(
            f"OK: {len(mojo_suites)} suite(s) Mojo y {len(python_tests)} "
            "prueba(s) Python ejecutadas como root"
        )
        return 0
    except PrivilegedError as exc:
        print(f"FALLO: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

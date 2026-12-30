#!/usr/bin/env python3
"""Ejecuta las suites de tux-framework (`tux-framework`) y las de tuxwarpd (`tests/`).

1. Delega en `tux-framework/scripts/run-tests.sh` (fuente canónica de las
   suites del framework).
2. Ejecuta después las suites propias de `tuxwarpd` bajo `tests/**/test_*.mojo`
   con los include paths del framework enlazado.

Si el entorno Pixi del framework está disponible, se prioriza su toolchain
(incluye MAX) para ambas fases.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FRAMEWORK = (ROOT / "tux-framework").resolve()
LOCAL_INCLUDES = ("-I", "src/tux_framework_common", "-I", "src/tux_framework_gpu", "-I", "src")


def _toolchain_env() -> tuple[dict[str, str], Path | None]:
    env = os.environ.copy()
    fw_bin = FRAMEWORK / ".pixi" / "envs" / "default" / "bin"
    local_bin = ROOT / ".pixi" / "envs" / "default" / "bin"
    for candidate in (fw_bin, local_bin):
        if (candidate / "mojo").is_file():
            env["PATH"] = str(candidate) + os.pathsep + env.get("PATH", "")
            modular_home = candidate.parent / "share" / "max"
            if modular_home.is_dir():
                env["MODULAR_HOME"] = str(modular_home)
            return env, candidate / "mojo"
    mojo = shutil.which("mojo", path=env.get("PATH"))
    return env, (Path(mojo) if mojo else None)


def _run_framework(env: dict[str, str]) -> int:
    script = FRAMEWORK / "scripts" / "run-tests.sh"
    if not script.is_file():
        print(f"ERROR: no se encontró {script}", file=sys.stderr)
        return 1
    return subprocess.call(["bash", str(script)], cwd=str(FRAMEWORK), env=env)


def _run_tuxwarpd_tests(
    env: dict[str, str], mojo_bin: Path | None
) -> int:
    tests_dir = ROOT / "tests"
    if not tests_dir.is_dir():
        return 0
    suites = sorted(tests_dir.rglob("test_*.mojo"))
    if not suites:
        return 0
    failures = 0
    for suite in suites:
        print(f"=== {suite.relative_to(ROOT)} ===", flush=True)
        if mojo_bin is not None:
            cmd = [str(mojo_bin)]
        else:
            cmd = ["pixi", "run", "mojo"]
        cmd += ["run", "-O3", *LOCAL_INCLUDES, str(suite)]
        if subprocess.call(cmd, cwd=str(ROOT), env=env) != 0:
            failures += 1
    if failures:
        print(
            f"FALLO: {failures} suite(s) de tuxwarpd con errores "
            f"de {len(suites)}",
            file=sys.stderr,
        )
        return 1
    print(f"OK: {len(suites)} suites de tuxwarpd superadas")
    return 0


def main() -> int:
    env, mojo_bin = _toolchain_env()
    rc = _run_framework(env)
    if rc != 0:
        return rc
    return _run_tuxwarpd_tests(env, mojo_bin)


if __name__ == "__main__":
    raise SystemExit(main())

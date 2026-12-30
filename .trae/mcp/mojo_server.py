#!/usr/bin/env python3
"""Servidor MCP de tux-framework (Mojo 1.3 + MAX 26.8) para el workspace tuxwarpd.

Servidor stdio JSON-RPC 2.0 sin dependencias externas. Detecta el toolchain
(Mojo, Pixi, MAX, Python, compilador C) y el perfil del proyecto en tiempo de
ejecución; si no encuentra tux-framework se degrada a modo genérico.

Perfil del proyecto `tuxwarpd + tux-framework`:
  • Código propio del consumidor en `src/tuxwarpd/` (core, hardware, platform,
    protocols/{ethertux,ethercat}, transport, integration, daemon, main.mojo).
  • Fuentes tux-framework enlazadas en `src/{tux_framework,tux_framework_common,tux_framework_gpu}` vía
    `tux-framework/`; includes por defecto:
    `-I src/tux_framework_common -I src/tux_framework_gpu -I src -I .`.
  • Repositorio canónico del framework en la raíz del workspace
    (`tux-framework/`, enlace a `../lib_mojo/tux-framework`): tests, tools/ci,
    scripts, docs, sdk, plugins y examples; regla de arquitectura enlazada en
    `.trae/rules/arquitectura-tux-framework.md` y mapa del proyecto en
    `.trae/rules/arquitectura-tuxwarpd.md`.
  • Pruebas del framework: 54 suites `TestSuite` en
    `tux-framework/tests/{unit(25),kat(6),integration(12),constant_time(4),conformance(1),arch(5),performance(1)}`
    más 3 modos en `tests/modes/`.
  • Pruebas propias: `tests/unit/test_tuxwarpd_{core,protocols,transport}.mojo`
    y E2E privilegiada `tests/integration/test_daemon_privileged.py`; configuración
    común en `tests/privileged.py` (`ROOT_PASSWORD` en `tests/root_password.env`).
  • Compuertas CI: `tux-framework/tools/ci/check_no_malloc.py`,
    `check_abi_versions.py`, `check_traceability.py`, `check_selective_compile.py`
    y compilación C23 de `tux-framework/plugins/example/csrc/driver_shim.c`.
  • Tareas Pixi del workspace: `fetch-deps`, `build`, `format`, `test`,
    `test-privileged`, `bench`, `doc-gate`.

Herramientas expuestas:
  Workspace y entorno
    • workspace_info  — Raíz, manifiestos, tareas Pixi, git, toolchain y perfil tux-framework
    • env_check       — SO, CPU/memoria, binarios del toolchain y versiones (Mojo/MAX/Pixi)
    • mojo_version    — Versión del toolchain Mojo
  Pixi
    • pixi_tasks      — Lista las tareas declaradas en pixi.toml
    • run_task        — Ejecuta `pixi run <tarea> [args]`
  Ejecución Mojo
    • run_command     — Ejecuta un comando shell dentro del workspace
    • mojo_run        — Ejecuta un archivo .mojo (includes del framework por defecto)
    • mojo_build      — Compila un archivo .mojo
    • mojo_fmt        — Formatea archivos .mojo (rutas de tuxwarpd por defecto)
  Calidad tux-framework y tuxwarpd
    • run_tests       — Ejecuta suites TestSuite del framework (54) o propias de tuxwarpd
    • run_checks      — Ejecuta compuertas CI (malloc, ABI, trazabilidad, compilación selectiva -O3, C23)
    • doc_gate        — Gate de docstrings (mojo doc --diagnose-missing-doc-strings)
  Archivos
    • read_file       — Lee un archivo de texto (offset/límite de líneas)
    • write_file      — Escribe un archivo de texto (crea directorios)
    • list_dir        — Lista el contenido de un directorio
    • search_text     — Busca texto o regex en archivos del workspace
"""

from __future__ import annotations

import argparse
import asyncio
import fnmatch
import json
import os
import re
import shutil
import sys
from pathlib import Path
from typing import Any, Optional

try:  # Python 3.11+
    import tomllib
except ModuleNotFoundError:  # pragma: no cover
    tomllib = None  # type: ignore[assignment]

# ═══════════════════════════════════════════════════════════════════
# Configuración (por entorno, con valores por defecto)
# ═══════════════════════════════════════════════════════════════════

# Variables de entorno: MOJO_MCP_TIMEOUT, MOJO_MCP_LONG_TIMEOUT,
# MOJO_MCP_MAX_OUTPUT y MOJO_MCP_LOG_LEVEL.
_DEFAULT_TIMEOUT: int = int(os.environ.get("MOJO_MCP_TIMEOUT", "900"))
_LONG_TIMEOUT: int = int(os.environ.get("MOJO_MCP_LONG_TIMEOUT", "3600"))
_MAX_OUTPUT: int = int(os.environ.get("MOJO_MCP_MAX_OUTPUT", "65536"))
_LOG_LEVEL: str = os.environ.get("MOJO_MCP_LOG_LEVEL", "info")
_LOG_LEVELS: dict[str, int] = {"debug": 0, "info": 1, "warn": 2, "error": 3}

PROTOCOL_VERSION = "2024-11-05"
SERVER_NAME = "tux-framework-mojo-mcp"

# Directorios ignorados por defecto en búsquedas y listados
_IGNORED_DIRS = {
    ".git", ".hg", ".svn", ".pixi", ".venv", "venv", "node_modules",
    "build", "dist", "__pycache__", ".mypy_cache", ".pytest_cache",
    ".ruff_cache", ".tox", ".eggs",
}

# Límites de seguridad de las herramientas de archivos
_MAX_READ_BYTES = 2 * 1024 * 1024
_MAX_SEARCH_RESULTS = 200
_MAX_LIST_ENTRIES = 500

# Perfil del proyecto `tuxwarpd + tux-framework`.
_PROJECT_NAME = "tuxwarpd + tux-framework"
_PROJECT_SRC_DIR = "src/tuxwarpd"
_PROJECT_FRAMEWORK_DIR = "tux-framework"
_PROJECT_PACKAGE_INIT = "src/tux_framework/__init__.mojo"
_PROJECT_TEST_CATEGORIES = (
    "unit",
    "kat",
    "integration",
    "constant_time",
    "conformance",
    "arch",
    "performance",
)
_PROJECT_DEFAULT_FORMAT = (
    "src/tuxwarpd",
)
_PROJECT_CI_SCRIPTS = (
    "tools/ci/check_no_malloc.py",
    "tools/ci/check_abi_versions.py",
    "tools/ci/check_traceability.py",
    "tools/ci/check_selective_compile.py",
)
_PROJECT_C_DRIVER = "plugins/example/csrc/driver_shim.c"
_PROJECT_SDK_INCLUDE = "sdk/include"
_PROJECT_DOCS = (
    "docs/ESPECIFICACION-FRAMEWORK-TUX-HETEROGENEO.md",
    "docs/MANUAL-DESARROLLO-TUX-FRAMEWORK.md",
    "docs/MANUAL-FUNCIONALIDADES-TUX-FRAMEWORK.md",
    "docs/MODULARIZACION-TUX-FRAMEWORK.md",
)


# ═══════════════════════════════════════════════════════════════════
# Utilidades generales
# ═══════════════════════════════════════════════════════════════════

def _log(level: str, msg: str) -> None:
    if _LOG_LEVELS.get(level, 1) >= _LOG_LEVELS.get(_LOG_LEVEL, 1):
        print(f"[{level.upper()}] {msg}", file=sys.stderr, flush=True)


def _error(message: str) -> dict[str, Any]:
    return {"isError": True, "content": [{"type": "text", "text": message}]}


def _json_result(data: Any) -> dict[str, Any]:
    return {
        "isError": False,
        "content": [{"type": "text", "text": json.dumps(data, indent=2, ensure_ascii=False)}],
    }


def _tail(text: str, limit: int = _MAX_OUTPUT) -> str:
    """Trunca la salida conservando la cola (la más informativa)."""
    if len(text) <= limit:
        return text
    return f"...[truncados {len(text) - limit} chars]...\n" + text[-limit:]


def q(s: str) -> str:
    """Escapa una cadena para pasarla al shell entre comillas simples."""
    return "'" + s.replace("'", "'\\''") + "'"


def _is_ignored(rel_parts: tuple[str, ...]) -> bool:
    for ignored in _IGNORED_DIRS:
        if "/" in ignored:
            if "/".join(rel_parts[: len(ignored.split("/"))]) == ignored:
                return True
        elif any(part == ignored for part in rel_parts):
            return True
    return False


async def run_bash(
    cmd: str,
    timeout: int = _DEFAULT_TIMEOUT,
    cwd: Optional[Path] = None,
    env: Optional[dict[str, str]] = None,
) -> tuple[int, str, str]:
    """Ejecuta un comando shell asíncrono con timeout."""
    try:
        proc = await asyncio.create_subprocess_shell(
            cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
            cwd=str(cwd) if cwd else None,
            env=env,
        )
    except OSError as exc:
        return (-1, "", f"ERROR al ejecutar comando: {exc}")
    try:
        stdout_bytes, stderr_bytes = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        return (
            proc.returncode or 0,
            stdout_bytes.decode("utf-8", errors="replace"),
            stderr_bytes.decode("utf-8", errors="replace"),
        )
    except asyncio.TimeoutError:
        proc.kill()
        return (-1, "", f"TIMEOUT after {timeout}s: {cmd[:120]}")


# ═══════════════════════════════════════════════════════════════════
# Clase Workspace: detección universal de rutas y binarios
# ═══════════════════════════════════════════════════════════════════

class Workspace:
    def __init__(self, root: str):
        self.root = Path(root).resolve()
        self.framework_root = self._resolve_framework_root()
        self.pixi_bin = self._which("pixi")
        self.mojo_bin: Optional[str] = None
        self.max_bin: str = ""
        self.python_bin: str = ""
        self._find_toolchain()
        self._configure_tool_env()

    def _resolve_framework_root(self) -> Path:
        """Raíz que contiene el repositorio canónico de tux-framework.

        Preferencia: `tux-framework/` en el workspace (symlink o directorio).
        Si el workspace vende las fuentes directamente en `src/`, se usa el
        propio workspace.
        """
        candidate = self.root / _PROJECT_FRAMEWORK_DIR
        if (candidate / _PROJECT_PACKAGE_INIT).is_file():
            return candidate.resolve()
        if (
            (self.root / _PROJECT_PACKAGE_INIT).is_file()
            and (self.root / "src" / "tux_framework_common").is_dir()
            and (self.root / "src" / "tux_framework_gpu").is_dir()
        ):
            return self.root
        return candidate.resolve()

    @staticmethod
    def _which(name: str) -> str:
        found = shutil.which(name)
        if found:
            return found
        home_bin = Path.home() / ".pixi" / "bin" / name
        if home_bin.is_file():
            return str(home_bin)
        return ""

    def _pixi_env_dirs(self) -> list[Path]:
        envs = self.root / ".pixi" / "envs"
        if not envs.is_dir():
            return []
        dirs = [envs / "default"]
        dirs += [p for p in sorted(envs.iterdir()) if p.name != "default"]
        return [d for d in dirs if (d / "bin").is_dir()]

    def _find_toolchain(self) -> None:
        # Python: entorno Pixi del workspace y, si no, Python del sistema
        for env in self._pixi_env_dirs():
            py = env / "bin" / "python"
            if py.is_file():
                self.python_bin = str(py)
                break
        if not self.python_bin:
            self.python_bin = shutil.which("python3") or shutil.which("python") or ""

        # Mojo: binario del entorno Pixi, junto al python, o en PATH
        mojo: Optional[Path] = None
        for env in self._pixi_env_dirs():
            mb = env / "bin" / "mojo"
            if mb.is_file():
                mojo = mb
                break
        if mojo is None and self.python_bin:
            mb = Path(self.python_bin).parent / "mojo"
            if mb.is_file():
                mojo = mb
        if mojo is None:
            found = shutil.which("mojo")
            if found:
                mojo = Path(found)
        self.mojo_bin = str(mojo) if mojo else None

        # MAX: binario junto a mojo (entorno Pixi) o en PATH
        max_bin: Optional[Path] = None
        for env in self._pixi_env_dirs():
            mb = env / "bin" / "max"
            if mb.is_file():
                max_bin = mb
                break
        if max_bin is None and mojo is not None:
            mb = mojo.parent / "max"
            if mb.is_file():
                max_bin = mb
        if max_bin is None:
            found_max = shutil.which("max")
            if found_max:
                max_bin = Path(found_max)
        self.max_bin = str(max_bin) if max_bin else ""

    def _configure_tool_env(self) -> None:
        """Inyecta MODULAR_HOME y PATH del entorno Pixi para invocar mojo directo.

        Sin MODULAR_HOME, un binario `.pixi/envs/<env>/bin/mojo` lanzado fuera
        de la activación de Pixi no localiza el paquete `std`.
        """
        for env in self._pixi_env_dirs():
            modular_home = env / "share" / "max"
            if not modular_home.is_dir():
                continue
            os.environ["MODULAR_HOME"] = str(modular_home)
            env_bin = str(env / "bin")
            path_parts = os.environ.get("PATH", "").split(os.pathsep)
            if env_bin not in path_parts:
                os.environ["PATH"] = env_bin + os.pathsep + os.environ.get("PATH", "")
            break

    @property
    def has_pixi(self) -> bool:
        return bool(self.pixi_bin) and Path(self.pixi_bin).is_file()

    @property
    def has_mojo(self) -> bool:
        return bool(self.mojo_bin) and Path(self.mojo_bin).is_file()

    @property
    def has_max(self) -> bool:
        return bool(self.max_bin) and Path(self.max_bin).is_file()

    @property
    def is_tux_framework(self) -> bool:
        """True si el workspace tiene el paquete tux-framework (enlazado o vendido)."""
        return (self.framework_root / _PROJECT_PACKAGE_INIT).is_file()

    def framework_includes(self) -> list[str]:
        """Include paths relativos a la raíz del framework (suites/CI)."""
        return ["src/tux_framework_common", "src/tux_framework_gpu", "src", "."]

    def default_includes(self) -> list[str]:
        """Include paths por defecto para compilar código del consumidor."""
        if self.is_tux_framework:
            roots = ["src/tux_framework_common", "src/tux_framework_gpu", "src", "."]
            return [r for r in roots if r == "." or (self.root / r).exists()]
        return ["src"] if (self.root / "src").is_dir() else []

    def default_format_paths(self) -> list[str]:
        """Rutas de formateo por defecto según el perfil del workspace."""
        if self.is_tux_framework:
            existing = [p for p in _PROJECT_DEFAULT_FORMAT if (self.root / p).exists()]
            if existing:
                return existing
        return ["src"] if (self.root / "src").is_dir() else ["."]

    def mojo_prefix(self) -> Optional[list[str]]:
        """Prefijo para invocar mojo: directo o vía `pixi run mojo`."""
        if self.has_mojo:
            return [self.mojo_bin]  # type: ignore[list-item]
        if self.has_pixi:
            return [self.pixi_bin, "run", "mojo"]
        return None

    def framework_env(self) -> Optional[dict[str, str]]:
        """Entorno para suites/CI del framework (incluye MAX si está instalado)."""
        if not self.is_tux_framework:
            return None
        fw_env = self.framework_root / ".pixi" / "envs" / "default"
        if not (fw_env / "bin" / "mojo").is_file():
            return None
        env = os.environ.copy()
        env["PATH"] = str(fw_env / "bin") + os.pathsep + env.get("PATH", "")
        modular_home = fw_env / "share" / "max"
        if modular_home.is_dir():
            env["MODULAR_HOME"] = str(modular_home)
        return env

    def framework_mojo_prefix(self) -> Optional[list[str]]:
        """Prefijo de mojo del framework si su entorno Pixi está disponible."""
        if self.is_tux_framework:
            fw_mojo = self.framework_root / ".pixi" / "envs" / "default" / "bin" / "mojo"
            if fw_mojo.is_file():
                return [str(fw_mojo)]
        return self.mojo_prefix()

    def resolve_path(self, raw: str, must_exist: bool = False) -> Path:
        """Resuelve una ruta del workspace o del framework (siguiendo symlinks)."""
        path = Path(raw).expanduser()
        resolved = (path if path.is_absolute() else self.root / path).resolve()
        allowed = False
        for base in (self.root, self.framework_root):
            try:
                resolved.relative_to(base)
                allowed = True
                break
            except ValueError:
                continue
        if not allowed:
            raise ValueError(f"ruta fuera del workspace: {raw}")
        if must_exist and not resolved.exists():
            raise FileNotFoundError(f"no existe: {raw}")
        return resolved

    def rel(self, path: Path) -> str:
        resolved = path.resolve()
        try:
            return str(resolved.relative_to(self.root))
        except ValueError:
            pass
        try:
            rel = resolved.relative_to(self.framework_root)
            return "tux-framework" if str(rel) == "." else "tux-framework/" + str(rel)
        except ValueError:
            return str(path)

    def rel_parts(self, path: Path) -> tuple[str, ...]:
        """Partes relativas al workspace o al framework (vacío si es externo)."""
        resolved = path.resolve()
        for base in (self.root, self.framework_root):
            try:
                return resolved.relative_to(base).parts
            except ValueError:
                continue
        return ()

    # ── Perfil tux-framework ───────────────────────────────────────────────
    def _read_constant(self, base: Path, rel_path: str, pattern: str) -> Optional[str]:
        """Extrae una constante de un archivo Mojo mediante regex (grupo 1)."""
        path = base / rel_path
        if not path.is_file():
            return None
        try:
            match = re.search(pattern, path.read_text(encoding="utf-8", errors="replace"))
        except OSError:
            return None
        return match.group(1) if match else None

    def read_mojo_constant(self, rel_path: str, pattern: str) -> Optional[str]:
        """Extrae una constante de un archivo del workspace (grupo 1)."""
        return self._read_constant(self.root, rel_path, pattern)

    def read_framework_constant(self, rel_path: str, pattern: str) -> Optional[str]:
        """Extrae una constante del repositorio canónico de tux-framework (grupo 1)."""
        return self._read_constant(self.framework_root, rel_path, pattern)

    def tux_framework_version(self) -> Optional[str]:
        return self.read_framework_constant(
            _PROJECT_PACKAGE_INIT, r'VERSION\s*=\s*"([^"]+)"'
        )

    def tux_framework_abi_version(self) -> Optional[str]:
        return self.read_framework_constant(
            "src/tux_framework/plugin/driver_abi.mojo",
            r"(?i)(?:tux[-_]?framework|tuxhal)_ABI_VERSION\s*=\s*(\d+)",
        )

    def tux_framework_tests(self) -> dict[str, list[str]]:
        """Mapa categoría -> rutas relativas al framework de suites test_*.mojo."""
        suites: dict[str, list[str]] = {}
        tests_dir = self.framework_root / "tests"
        if not tests_dir.is_dir():
            return suites
        for category in _PROJECT_TEST_CATEGORIES:
            cat_dir = tests_dir / category
            if not cat_dir.is_dir():
                continue
            files = sorted(cat_dir.glob("test_*.mojo"))
            if files:
                suites[category] = [
                    str(p.relative_to(self.framework_root)) for p in files
                ]
        return suites

    def tuxwarpd_tests(self) -> list[str]:
        """Rutas relativas al workspace de las suites Mojo propias (tests/**)."""
        tests_dir = self.root / "tests"
        if not tests_dir.is_dir():
            return []
        return [
            str(p.relative_to(self.root))
            for p in sorted(tests_dir.rglob("test_*.mojo"))
        ]

    def project_info(self) -> Optional[dict[str, Any]]:
        """Resumen específico de tuxwarpd + tux-framework, o None si es genérico."""
        if not self.is_tux_framework:
            return None
        suites = self.tux_framework_tests()
        own_suites = self.tuxwarpd_tests()
        linked = {
            comp: (self.root / "src" / comp).is_symlink()
            for comp in ("tux_framework", "tux_framework_common", "tux_framework_gpu")
        }
        src_dir = self.root / _PROJECT_SRC_DIR
        own_files = list(src_dir.rglob("*.mojo")) if src_dir.is_dir() else []
        sdk_root = self.framework_root / _PROJECT_SDK_INCLUDE
        sdk_headers = sorted(sdk_root.rglob("*_abi.h")) if sdk_root.is_dir() else []
        return {
            "name": _PROJECT_NAME,
            "package": "src/tux_framework",
            "framework_root": str(self.framework_root),
            "framework_linked": linked,
            "own_src": _PROJECT_SRC_DIR,
            "own_src_files": len(own_files),
            "version": self.tux_framework_version(),
            "abi_version": self.tux_framework_abi_version(),
            "test_suites": {cat: len(files) for cat, files in suites.items()},
            "test_total": sum(len(files) for files in suites.values()),
            "own_test_suites": own_suites,
            "docs": {p: (self.framework_root / p).is_file() for p in _PROJECT_DOCS},
            "c_abi_driver": (self.framework_root / _PROJECT_C_DRIVER).is_file(),
            "sdk_header": (
                str(sdk_headers[0].relative_to(self.framework_root))
                if sdk_headers else False
            ),
            "privileged_config": (
                self.root / "tests" / "root_password.env"
            ).is_file(),
        }

    # ── Manifiestos y metadatos ─────────────────────────────────────
    def load_pixi_toml(self) -> dict[str, Any]:
        toml_path = self.root / "pixi.toml"
        if not toml_path.is_file() or tomllib is None:
            return {}
        try:
            return tomllib.loads(toml_path.read_bytes().decode("utf-8"))
        except Exception:
            return {}

    @staticmethod
    def collect_tasks(manifest: dict[str, Any]) -> dict[str, str]:
        """Recoge tareas de `[tasks]` y de `[feature.<f>.tasks]`."""
        tasks: dict[str, str] = {}
        for name, value in (manifest.get("tasks") or {}).items():
            tasks[name] = Workspace._task_description(value, None)
        for feat_name, feat in (manifest.get("feature") or {}).items():
            if not isinstance(feat, dict):
                continue
            for name, value in (feat.get("tasks") or {}).items():
                tasks.setdefault(name, Workspace._task_description(value, feat_name))
        return dict(sorted(tasks.items()))

    @staticmethod
    def _task_description(value: Any, feature: Optional[str]) -> str:
        if isinstance(value, str):
            desc = value
        elif isinstance(value, dict):
            desc = str(value.get("cmd") or value.get("description") or "")
        else:
            desc = str(value)
        return f"[{feature}] {desc}" if feature else desc

    def platform_info(self) -> dict[str, Any]:
        info: dict[str, Any] = {
            "system": os.uname().sysname,
            "release": os.uname().release,
            "arch": os.uname().machine,
            "nprocs": os.cpu_count() or 1,
        }
        try:
            for line in Path("/proc/meminfo").read_text().splitlines():
                parts = line.split()
                if parts[0] == "MemTotal:" and len(parts) >= 2:
                    info["mem_total_mb"] = int(parts[1]) // 1024
                elif parts[0] == "MemAvailable:" and len(parts) >= 2:
                    info["mem_available_mb"] = int(parts[1]) // 1024
        except Exception:
            pass
        return info


# ═══════════════════════════════════════════════════════════════════
# Handlers: workspace y entorno
# ═══════════════════════════════════════════════════════════════════

async def handle_workspace_info(ws: Workspace, _args: dict) -> dict[str, Any]:
    """Información genérica del workspace y sus manifiestos."""
    manifest = ws.load_pixi_toml()
    tasks = ws.collect_tasks(manifest) if manifest else {}
    info: dict[str, Any] = {
        "root": str(ws.root),
        "name": ws.root.name,
        "pixi_manifest": bool(manifest),
        "pixi_workspace": manifest.get("workspace", {}).get("name") if manifest else None,
        "pixi_version": manifest.get("workspace", {}).get("version") if manifest else None,
        "tasks": list(tasks.keys()),
        "top_level": sorted(
            p.name + ("/" if p.is_dir() else "")
            for p in ws.root.iterdir()
            if p.name not in {".git", ".pixi", "__pycache__"}
        )[:_MAX_LIST_ENTRIES],
        "platform": ws.platform_info(),
        "toolchain": {
            "python_bin": ws.python_bin,
            "mojo_bin": ws.mojo_bin,
            "max_bin": ws.max_bin or None,
            "pixi_bin": ws.pixi_bin,
            "framework_root": str(ws.framework_root) if ws.is_tux_framework else None,
            "default_includes": ws.default_includes(),
        },
    }
    project = ws.project_info()
    if project is not None:
        info["project"] = project
    if (ws.root / ".git").exists():
        git: dict[str, Any] = {}
        for key, args in {
            "branch": ["rev-parse", "--abbrev-ref", "HEAD"],
            "commit": ["rev-parse", "--short", "HEAD"],
            "dirty": ["status", "--porcelain"],
        }.items():
            code, out, _ = await run_bash(
                "git " + " ".join(q(a) for a in args), timeout=10, cwd=ws.root
            )
            git[key] = (out.strip() if key != "dirty" else bool(out.strip())) if code == 0 else None
        info["git"] = git
    return _json_result(info)


async def handle_env_check(ws: Workspace, _args: dict) -> dict[str, Any]:
    """Diagnóstico del entorno y de los binarios disponibles."""
    info = ws.platform_info()
    info["cwd"] = os.getcwd()
    info["workspace_root"] = str(ws.root)
    info["python_bin"] = ws.python_bin
    info["mojo_bin"] = ws.mojo_bin
    info["max_bin"] = ws.max_bin or None
    info["pixi_bin"] = ws.pixi_bin
    info["python_version"] = sys.version.split()[0]
    info["project"] = ws.project_info()
    info["framework_root"] = str(ws.framework_root) if ws.is_tux_framework else None
    fw_max = ws.framework_root / ".pixi" / "envs" / "default" / "bin" / "max"
    info["framework_max_bin"] = str(fw_max) if fw_max.is_file() else None

    tools: dict[str, Any] = {}
    for tool in ("git", "pixi", "mojo", "python3", "uv", "cmake", "ninja", "make", "cc", "gcc", "clang", "cargo", "node", "npm", "rg"):
        path = shutil.which(tool)
        tools[tool] = path or False
    info["tools"] = tools

    # Versiones de los binarios clave
    versions: dict[str, str] = {}
    if ws.has_mojo:
        code, out, err = await run_bash(
            " ".join(q(p) for p in (ws.mojo_prefix() or []) + ["--version"]), cwd=ws.root
        )
        versions["mojo"] = (out or err).strip() or None
    if ws.has_max:
        code, out, err = await run_bash(f"{q(ws.max_bin)} --version", cwd=ws.root)
        versions["max"] = (out or err).strip() or None
    if ws.has_pixi:
        code, out, err = await run_bash(f"{q(ws.pixi_bin)} --version", cwd=ws.root)
        versions["pixi"] = out.strip() if code == 0 else None
    if ws.python_bin:
        code, out, err = await run_bash(f"{q(ws.python_bin)} --version", cwd=ws.root)
        versions["python"] = (out or err).strip() if code == 0 else None
    info["versions"] = versions
    return _json_result(info)


async def handle_mojo_version(ws: Workspace, _args: dict) -> dict[str, Any]:
    prefix = ws.mojo_prefix()
    if not prefix:
        return _error("mojo no encontrado (ni en .pixi/envs ni en PATH)")
    code, out, err = await run_bash(" ".join(q(p) for p in prefix + ["--version"]), cwd=ws.root)
    text = (out or err).strip()
    if code != 0:
        return _error(f"mojo --version falló (código {code}): {text[-500:]}")
    return _json_result({"toolchain": "mojo", "version_raw": text})


# ═══════════════════════════════════════════════════════════════════
# Handlers: Pixi
# ═══════════════════════════════════════════════════════════════════

async def handle_pixi_tasks(ws: Workspace, _args: dict) -> dict[str, Any]:
    manifest = ws.load_pixi_toml()
    if not manifest:
        return _error("no hay pixi.toml en el workspace (o tomllib no está disponible)")
    tasks = ws.collect_tasks(manifest)
    return _json_result({"manifest": str(ws.root / "pixi.toml"), "count": len(tasks), "tasks": tasks})


async def handle_run_task(ws: Workspace, args: dict) -> dict[str, Any]:
    task = args.get("task")
    if not task:
        return _error("falta el parámetro 'task'")
    if not ws.has_pixi:
        return _error("pixi no encontrado en PATH ni en ~/.pixi/bin")
    known = ws.collect_tasks(ws.load_pixi_toml())
    if known and task not in known:
        return _error(f"tarea desconocida '{task}'. Disponibles: {', '.join(known)}")
    timeout = min(int(args.get("timeout") or _LONG_TIMEOUT), _LONG_TIMEOUT)
    cmd = f"{q(ws.pixi_bin)} run {q(task)}"
    for extra in args.get("args") or []:
        cmd += " " + q(str(extra))
    code, out, err = await run_bash(cmd, timeout=timeout, cwd=ws.root)
    return _json_result({
        "task": task,
        "command": cmd,
        "success": code == 0,
        "exit_code": code,
        "stdout": _tail(out),
        "stderr": _tail(err, 8000),
    })


# ═══════════════════════════════════════════════════════════════════
# Handlers: ejecución
# ═══════════════════════════════════════════════════════════════════

async def handle_run_command(ws: Workspace, args: dict) -> dict[str, Any]:
    command = args.get("command")
    if not command:
        return _error("falta el parámetro 'command'")
    timeout = min(int(args.get("timeout") or _DEFAULT_TIMEOUT), _LONG_TIMEOUT)
    try:
        cwd = ws.resolve_path(args["cwd"], must_exist=True) if args.get("cwd") else ws.root
    except (ValueError, FileNotFoundError) as exc:
        return _error(str(exc))
    code, out, err = await run_bash(command, timeout=timeout, cwd=cwd)
    return _json_result({
        "command": command,
        "cwd": str(cwd),
        "success": code == 0,
        "exit_code": code,
        "stdout": _tail(out),
        "stderr": _tail(err, 8000),
    })


async def handle_mojo_run(ws: Workspace, args: dict) -> dict[str, Any]:
    file_arg = args.get("file")
    if not file_arg:
        return _error("falta el parámetro 'file'")
    try:
        path = ws.resolve_path(file_arg, must_exist=True)
    except (ValueError, FileNotFoundError) as exc:
        return _error(str(exc))
    if not path.is_file():
        return _error(f"no es un archivo: {file_arg}")
    prefix = ws.mojo_prefix()
    if not prefix:
        return _error("mojo no encontrado")

    includes = args.get("includes")
    if includes is None:
        includes = ws.default_includes()
    parts = list(prefix) + ["run"]
    for inc in includes:
        parts += ["-I", str(ws.resolve_path(str(inc)))]
    parts.append(str(path))
    parts += [str(a) for a in (args.get("args") or [])]
    cmd = " ".join(q(p) for p in parts)
    timeout = min(int(args.get("timeout") or _LONG_TIMEOUT), _LONG_TIMEOUT)
    code, out, err = await run_bash(cmd, timeout=timeout, cwd=ws.root)
    return _json_result({
        "file": ws.rel(path),
        "command": cmd,
        "success": code == 0,
        "exit_code": code,
        "stdout": _tail(out),
        "stderr": _tail(err, 8000),
    })


async def handle_mojo_build(ws: Workspace, args: dict) -> dict[str, Any]:
    file_arg = args.get("file")
    if not file_arg:
        return _error("falta el parámetro 'file'")
    try:
        path = ws.resolve_path(file_arg, must_exist=True)
    except (ValueError, FileNotFoundError) as exc:
        return _error(str(exc))
    prefix = ws.mojo_prefix()
    if not prefix:
        return _error("mojo no encontrado")

    parts = list(prefix) + ["build"]
    if args.get("werror"):
        parts.append("--Werror")
    includes = args.get("includes")
    if includes is None:
        includes = ws.default_includes()
    for inc in includes:
        parts += ["-I", str(ws.resolve_path(str(inc)))]
    output = args.get("output")
    if output:
        try:
            out_path = ws.resolve_path(str(output))
        except ValueError as exc:
            return _error(str(exc))
        out_path.parent.mkdir(parents=True, exist_ok=True)
        parts += ["-o", str(out_path)]
    parts.append(str(path))
    cmd = " ".join(q(p) for p in parts)
    timeout = min(int(args.get("timeout") or _LONG_TIMEOUT), _LONG_TIMEOUT)
    code, out, err = await run_bash(cmd, timeout=timeout, cwd=ws.root)
    return _json_result({
        "file": ws.rel(path),
        "command": cmd,
        "success": code == 0,
        "exit_code": code,
        "stdout": _tail(out),
        "stderr": _tail(err, 8000),
    })


async def handle_mojo_fmt(ws: Workspace, args: dict) -> dict[str, Any]:
    prefix = ws.mojo_prefix()
    if not prefix:
        return _error("mojo no encontrado")
    raw_paths = args.get("paths")
    if not raw_paths:
        raw_paths = ws.default_format_paths()
    paths: list[str] = []
    for raw in raw_paths:
        try:
            paths.append(str(ws.resolve_path(str(raw), must_exist=True)))
        except (ValueError, FileNotFoundError) as exc:
            return _error(str(exc))
    cmd = " ".join(q(p) for p in list(prefix) + ["format"] + paths)
    code, out, err = await run_bash(cmd, timeout=_DEFAULT_TIMEOUT, cwd=ws.root)
    return _json_result({
        "command": cmd,
        "success": code == 0,
        "exit_code": code,
        "stdout": _tail(out),
        "stderr": _tail(err, 8000),
    })


# ═══════════════════════════════════════════════════════════════════
# Handlers: calidad tux-framework (suites TestSuite y compuertas CI)
# ═══════════════════════════════════════════════════════════════════

async def handle_run_tests(ws: Workspace, args: dict) -> dict[str, Any]:
    """Ejecuta suites TestSuite del framework (54) o propias de tuxwarpd (3)."""
    prefix = ws.mojo_prefix()
    if not prefix:
        return _error("mojo no encontrado")
    if not ws.is_tux_framework:
        return _error("tux-framework no está disponible (falta tux-framework o src/tux_framework)")
    suites = ws.tux_framework_tests()
    own_suites = ws.tuxwarpd_tests()
    if not suites and not own_suites:
        return _error("no se encontraron suites test_*.mojo")

    category = str(args.get("category") or "all")
    verbose = bool(args.get("verbose", False))
    selected: list[tuple[str, Path]] = []

    file_arg = args.get("file")
    if file_arg:
        target: Optional[Path] = None
        try:
            target = ws.resolve_path(str(file_arg), must_exist=True)
        except (ValueError, FileNotFoundError):
            pass
        if target is None or not target.is_file():
            fw_candidate = (ws.framework_root / str(file_arg)).resolve()
            if fw_candidate.is_file():
                target = fw_candidate
        if target is None or not target.is_file():
            return _error(f"no existe el archivo: {file_arg}")
        selected.append(("file", target))
    elif category == "all":
        for cat, files in suites.items():
            for rel in files:
                selected.append((cat, (ws.framework_root / rel).resolve()))
        for rel in own_suites:
            selected.append(("tuxwarpd", (ws.root / rel).resolve()))
    elif category in ("tuxwarpd", "own"):
        if not own_suites:
            return _error("no se encontraron suites propias en tests/**/test_*.mojo")
        for rel in own_suites:
            selected.append(("tuxwarpd", (ws.root / rel).resolve()))
    elif category in suites:
        for rel in suites[category]:
            selected.append((category, (ws.framework_root / rel).resolve()))
    else:
        return _error(
            f"categoría desconocida '{category}'. "
            f"Disponibles: {', '.join(suites)}, 'tuxwarpd' o 'all'"
        )

    timeout = min(int(args.get("timeout") or _LONG_TIMEOUT), _LONG_TIMEOUT)
    results: list[dict[str, Any]] = []
    failures = 0

    for cat, suite_path in selected:
        try:
            suite_path.relative_to(ws.framework_root)
            base = ws.framework_root
            includes = ws.framework_includes()
            run_prefix = ws.framework_mojo_prefix() or prefix
            run_env = ws.framework_env()
        except ValueError:
            base = ws.root
            includes = ws.default_includes()
            run_prefix = prefix
            run_env = None
        parts = list(run_prefix) + ["run"]
        for inc in includes:
            parts += ["-I", str((base / inc).resolve())]
        parts.append(str(suite_path))
        cmd = " ".join(q(p) for p in parts)
        code, out, err = await run_bash(cmd, timeout=timeout, cwd=base, env=run_env)
        ok = code == 0
        if not ok:
            failures += 1
        try:
            rel = str(suite_path.relative_to(base))
        except ValueError:
            rel = str(suite_path)
        results.append({
            "category": cat,
            "file": rel,
            "success": ok,
            "exit_code": code,
            "stdout": _tail(out, 12000 if verbose else 1200),
            "stderr": _tail(err, 4000 if verbose else 900),
        })

    return _json_result({
        "category": category,
        "framework_root": str(ws.framework_root),
        "includes": ws.framework_includes(),
        "total": len(results),
        "failures": failures,
        "success": failures == 0,
        "results": results,
    })


async def handle_run_checks(ws: Workspace, args: dict) -> dict[str, Any]:
    """Ejecuta las compuertas CI de tux-framework y la comprobación C23 del driver."""
    if not ws.is_tux_framework:
        return _error("tux-framework no está disponible (falta tux-framework o src/tux_framework)")
    python_bin = ws.python_bin or shutil.which("python3") or shutil.which("python")
    if not python_bin:
        return _error("python no encontrado")
    timeout = min(int(args.get("timeout") or _DEFAULT_TIMEOUT), _LONG_TIMEOUT)
    framework = ws.framework_root
    run_env = ws.framework_env()
    steps: list[dict[str, Any]] = []

    for script in _PROJECT_CI_SCRIPTS:
        path = framework / script
        if not path.is_file():
            steps.append({"name": script, "skipped": True, "reason": "no existe"})
            continue
        cmd = f"{q(python_bin)} {q(str(path))}"
        code, out, err = await run_bash(cmd, timeout=timeout, cwd=framework, env=run_env)
        steps.append({
            "name": script,
            "success": code == 0,
            "exit_code": code,
            "stdout": _tail(out, 4000),
            "stderr": _tail(err, 2000),
        })

    driver = framework / _PROJECT_C_DRIVER
    if driver.is_file():
        cc = shutil.which("cc") or shutil.which("gcc") or shutil.which("clang")
        if cc:
            include_dir = framework / _PROJECT_SDK_INCLUDE
            cmd = (
                f"{q(cc)} -std=c23 -Wall -Wextra -Werror -Wpedantic "
                f"-I {q(str(include_dir))} -fsyntax-only {q(str(driver))}"
            )
            code, out, err = await run_bash(cmd, timeout=120, cwd=framework)
            steps.append({
                "name": "c23 driver_shim.c",
                "success": code == 0,
                "exit_code": code,
                "stdout": _tail(out, 2000),
                "stderr": _tail(err, 2000),
            })
        else:
            steps.append({"name": "c23 driver_shim.c", "skipped": True, "reason": "cc no encontrado"})

    failures = sum(1 for step in steps if step.get("success") is False)
    return _json_result({
        "framework_root": str(framework),
        "success": failures == 0,
        "failures": failures,
        "steps": steps,
    })


async def handle_doc_gate(ws: Workspace, args: dict) -> dict[str, Any]:
    """Gate de docstrings: `mojo doc --diagnose-missing-doc-strings`."""
    prefix = ws.mojo_prefix()
    if not prefix:
        return _error("mojo no encontrado")

    targets: list[tuple[Path, Path]] = []
    raw_paths = args.get("paths")
    if raw_paths:
        for raw in raw_paths:
            candidates = [ws.root / str(raw), ws.framework_root / str(raw)]
            resolved = next((c.resolve() for c in candidates if c.exists()), None)
            if resolved is None:
                continue
            base = ws.root
            if ws.is_tux_framework and resolved.is_relative_to(ws.framework_root):
                base = ws.framework_root
            targets.append((base, resolved))
    else:
        own = ws.root / _PROJECT_SRC_DIR
        own_files = list(own.rglob("*.mojo")) if own.is_dir() else []
        if own_files:
            targets.append((ws.root, own.resolve()))
        elif ws.is_tux_framework:
            targets.append((ws.framework_root, (ws.framework_root / "src").resolve()))
        else:
            targets.append((ws.root, (ws.root / "src").resolve()))

    files: list[tuple[Path, Path]] = []
    for base, target in targets:
        if target.is_file() and target.suffix == ".mojo":
            files.append((base, target))
        elif target.is_dir():
            files.extend((base, f) for f in sorted(target.rglob("*.mojo")))
    if not files:
        return _error("no se encontraron archivos .mojo para el gate de docstrings")

    per_file: dict[str, Any] = {}
    total = 0
    for base, f in files:
        try:
            rel = str(f.relative_to(base))
        except ValueError:
            rel = str(f)
        includes = (
            ws.framework_includes()
            if ws.is_tux_framework and base == ws.framework_root
            else ws.default_includes()
        )
        include_args = " ".join(f"-I {q(str((base / inc).resolve()))}" for inc in includes)
        cmd = (
            f"{' '.join(q(p) for p in prefix)} doc --diagnose-missing-doc-strings "
            f"-o /dev/null {include_args} {q(str(f))}"
        )
        code, out, err = await run_bash(cmd, cwd=base, timeout=300)
        text = out + err
        warnings = sum(1 for line in text.splitlines() if "warning" in line.lower())
        total += warnings
        entry: dict[str, Any] = {"warnings": warnings, "ok": warnings == 0}
        if warnings:
            entry["detail"] = _tail(text, 2000)
        per_file[rel] = entry

    return _json_result({
        "gate": "mojo doc --diagnose-missing-doc-strings",
        "total_warnings": total,
        "pass": total == 0,
        "files": per_file,
    })


# ═══════════════════════════════════════════════════════════════════
# Handlers: archivos
# ═══════════════════════════════════════════════════════════════════

async def handle_read_file(ws: Workspace, args: dict) -> dict[str, Any]:
    path_arg = args.get("path")
    if not path_arg:
        return _error("falta el parámetro 'path'")
    try:
        path = ws.resolve_path(path_arg, must_exist=True)
    except (ValueError, FileNotFoundError) as exc:
        return _error(str(exc))
    if not path.is_file():
        return _error(f"no es un archivo: {path_arg}")
    if path.stat().st_size > _MAX_READ_BYTES:
        return _error(f"archivo demasiado grande ({path.stat().st_size} bytes): {path_arg}")

    text = path.read_text(encoding="utf-8", errors="replace")
    offset = max(int(args.get("offset") or 1), 1)
    limit = args.get("limit")
    lines = text.splitlines()
    end = len(lines) if limit is None else min(offset - 1 + int(limit), len(lines))
    selected = lines[offset - 1:end]
    body = "\n".join(selected)
    return _json_result({
        "path": ws.rel(path),
        "offset": offset,
        "limit": limit,
        "total_lines": len(lines),
        "truncated": end < len(lines),
        "content": _tail(body),
    })


async def handle_write_file(ws: Workspace, args: dict) -> dict[str, Any]:
    path_arg = args.get("path")
    if not path_arg:
        return _error("falta el parámetro 'path'")
    if "content" not in args:
        return _error("falta el parámetro 'content'")
    try:
        path = ws.resolve_path(path_arg)
    except ValueError as exc:
        return _error(str(exc))
    content = str(args["content"])
    if args.get("create_dirs", True):
        path.parent.mkdir(parents=True, exist_ok=True)
    existed = path.exists()
    path.write_text(content, encoding="utf-8")
    return _json_result({
        "path": ws.rel(path),
        "created": not existed,
        "bytes": len(content.encode("utf-8")),
    })


async def handle_list_dir(ws: Workspace, args: dict) -> dict[str, Any]:
    raw = args.get("path", ".")
    try:
        base = ws.resolve_path(str(raw), must_exist=True)
    except (ValueError, FileNotFoundError) as exc:
        return _error(str(exc))
    if not base.is_dir():
        return _error(f"no es un directorio: {raw}")
    depth = max(int(args.get("depth") or 1), 1)
    show_hidden = bool(args.get("hidden", False))

    entries: list[dict[str, Any]] = []
    for current, dirs, files in os.walk(base):
        cur = Path(current)
        rel_parts = ws.rel_parts(cur)
        dirs[:] = sorted(
            d for d in dirs
            if (show_hidden or not d.startswith(".")) and not _is_ignored(rel_parts + (d,))
        )
        level = 0 if cur == base else len(cur.relative_to(base).parts)
        if level >= depth:
            dirs[:] = []
            continue
        for name in dirs:
            p = cur / name
            if _is_ignored(rel_parts + (name,)):
                continue
            entries.append({"path": ws.rel(p), "type": "dir"})
        for name in sorted(files):
            if not show_hidden and name.startswith("."):
                continue
            p = cur / name
            entries.append({"path": ws.rel(p), "type": "file", "size": p.stat().st_size})
        if len(entries) >= _MAX_LIST_ENTRIES:
            break
    entries = entries[:_MAX_LIST_ENTRIES]
    return _json_result({"path": ws.rel(base), "depth": depth, "count": len(entries), "entries": entries})


async def handle_search_text(ws: Workspace, args: dict) -> dict[str, Any]:
    query = args.get("query")
    if not query:
        return _error("falta el parámetro 'query'")
    use_regex = bool(args.get("regex", False))
    try:
        pattern = re.compile(query) if use_regex else None
    except re.error as exc:
        return _error(f"regex inválida: {exc}")
    needle = query if use_regex else query.lower()

    try:
        base = ws.resolve_path(str(args.get("path", ".")), must_exist=True)
    except (ValueError, FileNotFoundError) as exc:
        return _error(str(exc))
    glob_filter = args.get("glob") or "*"
    case_sensitive = bool(args.get("case_sensitive", False))
    max_results = min(int(args.get("max_results") or 100), _MAX_SEARCH_RESULTS)
    results: list[dict[str, Any]] = []

    for current, dirs, files in os.walk(base):
        cur = Path(current)
        rel_parts = ws.rel_parts(cur)
        dirs[:] = sorted(d for d in dirs if not _is_ignored(rel_parts + (d,)))
        for name in sorted(files):
            p = cur / name
            rel = ws.rel(p)
            if not fnmatch.fnmatch(rel, glob_filter):
                continue
            try:
                if p.stat().st_size > _MAX_READ_BYTES:
                    continue
                lines = p.read_text(encoding="utf-8", errors="ignore").splitlines()
            except OSError:
                continue
            for lineno, line in enumerate(lines, 1):
                if pattern is not None:
                    matched = bool(pattern.search(line) if case_sensitive else pattern.search(line, re.I))
                else:
                    matched = (query in line) if case_sensitive else (needle in line.lower())
                if matched:
                    results.append({"file": rel, "line": lineno, "text": line[:300]})
                    if len(results) >= max_results:
                        return _json_result({"query": query, "count": len(results), "truncated": True, "matches": results})
    return _json_result({"query": query, "count": len(results), "truncated": False, "matches": results})


# ═══════════════════════════════════════════════════════════════════
# Registro de herramientas MCP
# ═══════════════════════════════════════════════════════════════════

TOOL_REGISTRY: dict[str, dict[str, Any]] = {}


def register_tool(name: str, description: str, handler, schema: Optional[dict[str, Any]] = None) -> None:
    TOOL_REGISTRY[name] = {
        "description": description,
        "handler": handler,
        "input_schema": schema or {"type": "object", "properties": {}, "additionalProperties": False},
    }


def _schema(properties: dict[str, Any], required: Optional[list[str]] = None) -> dict[str, Any]:
    return {
        "type": "object",
        "properties": properties,
        "required": required or [],
        "additionalProperties": False,
    }


def _register_all() -> None:
    register_tool(
        "workspace_info",
        "Información del workspace: raíz, manifiesto pixi.toml, tareas declaradas, "
        "estado git, plataforma y binarios del toolchain.",
        handle_workspace_info,
    )
    register_tool(
        "env_check",
        "Diagnóstico del entorno: SO/CPU/memoria, herramientas disponibles y versiones de "
        "mojo, pixi y python.",
        handle_env_check,
    )
    register_tool(
        "mojo_version",
        "Muestra la versión del toolchain Mojo instalado (directo o vía pixi).",
        handle_mojo_version,
    )

    register_tool(
        "pixi_tasks",
        "Lista las tareas declaradas en pixi.toml ([tasks] y [feature.*.tasks]).",
        handle_pixi_tasks,
    )
    register_tool(
        "run_task",
        "Ejecuta `pixi run <tarea>` en la raíz del workspace.",
        handle_run_task,
        _schema(
            {
                "task": {"type": "string", "description": "Nombre de la tarea de pixi.toml"},
                "args": {"type": "array", "items": {"type": "string"}, "description": "Argumentos extra para la tarea"},
                "timeout": {"type": "integer", "description": "Timeout en segundos"},
            },
            ["task"],
        ),
    )

    register_tool(
        "run_command",
        "Ejecuta un comando shell dentro del workspace (cwd relativo a la raíz, timeout opcional).",
        handle_run_command,
        _schema(
            {
                "command": {"type": "string", "description": "Comando shell a ejecutar"},
                "cwd": {"type": "string", "description": "Directorio de trabajo relativo al workspace"},
                "timeout": {"type": "integer", "description": "Timeout en segundos"},
            },
            ["command"],
        ),
    )
    register_tool(
        "mojo_run",
        "Ejecuta un archivo .mojo con `mojo run` e include paths (-I) configurables; "
        "en tuxwarpd + tux-framework usa por defecto las 3 raíces (-I src/tux_framework_common "
        "-I src/tux_framework_gpu -I src -I .).",
        handle_mojo_run,
        _schema(
            {
                "file": {"type": "string", "description": "Ruta del .mojo relativa al workspace"},
                "includes": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Include paths (-I); por defecto las 3 raíces de tux-framework y '.'",
                },
                "args": {"type": "array", "items": {"type": "string"}, "description": "Argumentos para el programa"},
                "timeout": {"type": "integer", "description": "Timeout en segundos"},
            },
            ["file"],
        ),
    )
    register_tool(
        "mojo_build",
        "Compila un archivo .mojo con `mojo build` (opcionalmente con --Werror, -I y -o).",
        handle_mojo_build,
        _schema(
            {
                "file": {"type": "string", "description": "Ruta del .mojo relativa al workspace"},
                "output": {"type": "string", "description": "Ruta del binario de salida"},
                "werror": {"type": "boolean", "description": "Tratar warnings como errores (--Werror)"},
                "includes": {"type": "array", "items": {"type": "string"}, "description": "Include paths (-I); por defecto las 3 raíces de tux-framework y '.'"},
                "timeout": {"type": "integer", "description": "Timeout en segundos"},
            },
            ["file"],
        ),
    )
    register_tool(
        "mojo_fmt",
        "Formatea código Mojo con `mojo format` (por defecto src/tuxwarpd; no "
        "toca el framework enlazado).",
        handle_mojo_fmt,
        _schema(
            {
                "paths": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Rutas a formatear (relativas al workspace)",
                },
            }
        ),
    )

    register_tool(
        "run_tests",
        "Ejecuta suites TestSuite de tux-framework (54 en tux-framework/tests) y las "
        "suites propias de tuxwarpd (tests/**/test_*.mojo). Acepta categoría "
        "(unit, kat, integration, constant_time, conformance, arch, performance, "
        "tuxwarpd o all) o un archivo concreto en `file`.",
        handle_run_tests,
        _schema(
            {
                "category": {
                    "type": "string",
                    "description": "Categoría de tests: unit, kat, integration, constant_time, conformance, arch, performance, tuxwarpd o all",
                    "enum": ["all", "unit", "kat", "integration", "constant_time", "conformance", "arch", "performance", "tuxwarpd"],
                },
                "file": {"type": "string", "description": "Suite concreta relativa al workspace (tiene prioridad sobre category)"},
                "verbose": {"type": "boolean", "description": "Incluir más salida por suite (por defecto false)"},
                "timeout": {"type": "integer", "description": "Timeout por suite en segundos"},
            }
        ),
    )
    register_tool(
        "run_checks",
        "Ejecuta las compuertas CI de tux-framework (en tux-framework): check_no_malloc.py, "
        "check_abi_versions.py, check_traceability.py, "
        "check_selective_compile.py (-O3) y la compilación C23 estricta de "
        "tux-framework/plugins/example/csrc/driver_shim.c.",
        handle_run_checks,
        _schema(
            {
                "timeout": {"type": "integer", "description": "Timeout por comprobación en segundos"},
            }
        ),
    )
    register_tool(
        "doc_gate",
        "Gate de docstrings: `mojo doc --diagnose-missing-doc-strings` sobre las rutas "
        "indicadas (por defecto src/tuxwarpd; si está vacío, las fuentes tux-framework).",
        handle_doc_gate,
        _schema(
            {
                "paths": {
                    "type": "array",
                    "items": {"type": "string"},
                    "description": "Rutas a auditar (relativas a la raíz del workspace o del framework)",
                },
            }
        ),
    )

    register_tool(
        "read_file",
        "Lee un archivo de texto del workspace; acepta offset (línea inicial, 1-based) y limit.",
        handle_read_file,
        _schema(
            {
                "path": {"type": "string", "description": "Ruta relativa al workspace"},
                "offset": {"type": "integer", "description": "Línea inicial (1-based)"},
                "limit": {"type": "integer", "description": "Máximo de líneas a devolver"},
            },
            ["path"],
        ),
    )
    register_tool(
        "write_file",
        "Escribe un archivo de texto en el workspace (crea directorios intermedios).",
        handle_write_file,
        _schema(
            {
                "path": {"type": "string", "description": "Ruta relativa al workspace"},
                "content": {"type": "string", "description": "Contenido completo del archivo"},
                "create_dirs": {"type": "boolean", "description": "Crear directorios intermedios (por defecto true)"},
            },
            ["path", "content"],
        ),
    )
    register_tool(
        "list_dir",
        "Lista archivos y directorios de una ruta del workspace con profundidad y ocultos opcionales.",
        handle_list_dir,
        _schema(
            {
                "path": {"type": "string", "description": "Directorio relativo al workspace (por defecto '.')"},
                "depth": {"type": "integer", "description": "Profundidad de recursión (por defecto 1)"},
                "hidden": {"type": "boolean", "description": "Incluir entradas ocultas"},
            }
        ),
    )
    register_tool(
        "search_text",
        "Busca texto literal o una regex en archivos del workspace (glob y mayúsculas opcionales).",
        handle_search_text,
        _schema(
            {
                "query": {"type": "string", "description": "Texto o expresión regular a buscar"},
                "path": {"type": "string", "description": "Directorio raíz de la búsqueda (por defecto '.')"},
                "glob": {"type": "string", "description": "Filtro glob sobre rutas relativas (por defecto '*')"},
                "regex": {"type": "boolean", "description": "Interpretar query como regex"},
                "case_sensitive": {"type": "boolean", "description": "Distinguir mayúsculas"},
                "max_results": {"type": "integer", "description": "Máximo de coincidencias (por defecto 100)"},
            },
            ["query"],
        ),
    )


# ═══════════════════════════════════════════════════════════════════
# JSON-RPC 2.0 sobre stdio
# ═══════════════════════════════════════════════════════════════════

class MCPClient:
    """Manejador de requests JSON-RPC 2.0 para un cliente stdio."""

    def __init__(self, workspace: Workspace, reader: asyncio.StreamReader) -> None:
        self.ws = workspace
        self._reader = reader

    async def list_tools(self) -> list[dict[str, Any]]:
        return [
            {"name": name, "description": meta["description"], "inputSchema": meta["input_schema"]}
            for name, meta in TOOL_REGISTRY.items()
        ]

    async def call_tool(self, name: str, args: dict) -> dict[str, Any]:
        entry = TOOL_REGISTRY.get(name)
        if not entry:
            return _error(f"Herramienta desconocida: {name}")
        try:
            return await entry["handler"](self.ws, args or {})
        except Exception as exc:  # noqa: BLE001 — se reporta al cliente MCP
            _log("error", f"Error en {name}: {exc!r}")
            return _error(f"Error interno en {name}: {exc!r}")

    async def initialize(self, params: dict) -> dict[str, Any]:
        client_name = params.get("clientInfo", {}).get("name", "unknown")
        _log("info", f"initialize from {client_name}")
        if self.ws.is_tux_framework:
            version = self.ws.tux_framework_version() or "desconocida"
            abi = self.ws.tux_framework_abi_version() or "?"
            project_line = (
                f"Proyecto: {_PROJECT_NAME} {version} (Mojo 1.3 + MAX 26.8, ABI {abi})\n"
                f"Framework: {self.ws.framework_root}\n"
                f"Includes por defecto: {', '.join(self.ws.default_includes())}\n"
                "Calidad: run_tests (tux-framework/tests + tests propias) · run_checks (malloc/ABI/trazabilidad/selectiva -O3/C23) · doc_gate\n"
                "Tareas Pixi del workspace: fetch-deps, build, format, test, test-privileged, bench, doc-gate\n"
            )
        else:
            project_line = "Workspace Mojo genérico (sin perfil tux-framework).\n"
        return {
            "protocolVersion": params.get("protocolVersion", PROTOCOL_VERSION),
            "capabilities": {"tools": {"listChanged": False}},
            "serverInfo": {"name": SERVER_NAME, "version": "1.2.0"},
            "instructions": (
                f"MCP de tux-framework (Mojo 1.3 + MAX 26.8).\n"
                f"{project_line}"
                f"Workspace: {self.ws.root}\n"
                f"Python:   {self.ws.python_bin or 'not found'}\n"
                f"Mojo:     {self.ws.mojo_bin or 'not found'}\n"
                f"MAX:      {self.ws.max_bin or 'not found'}\n"
                f"Pixi:     {self.ws.pixi_bin or 'not found'}\n\n"
                "Usa tools/list para el catálogo completo."
            ),
        }

    async def _read_message(self) -> Optional[str]:
        while True:
            raw = await self._reader.readline()
            if not raw:
                return None
            line = raw.decode("utf-8", errors="replace").strip()
            if line:
                return line

    async def serve_once(self) -> bool:
        """Procesa una petición y responde. Devuelve False si el flujo cierra."""
        line = await self._read_message()
        if line is None:
            return False
        try:
            req = json.loads(line)
        except json.JSONDecodeError as exc:
            await self._write({
                "jsonrpc": "2.0",
                "error": {"code": -32700, "message": f"Parse error: {exc}"},
                "id": None,
            })
            return True

        method = req.get("method", "")
        params = req.get("params") or {}
        req_id = req.get("id")
        is_notification = "id" not in req

        try:
            if method in ("initialized", "notifications/initialized"):
                return True
            if method == "ping":
                result: Any = {"status": "pong"}
            elif method == "initialize":
                result = await self.initialize(params)
            elif method == "tools/list":
                result = {"tools": await self.list_tools()}
            elif method == "tools/call":
                result = await self.call_tool(params.get("name", ""), params.get("arguments") or {})
            else:
                if is_notification:
                    return True
                result = None
                await self._write({
                    "jsonrpc": "2.0",
                    "error": {"code": -32601, "message": f"Method not found: {method}"},
                    "id": req_id,
                })
                return True
        except Exception as exc:  # noqa: BLE001
            _log("error", f"Unhandled exception: {exc!r}")
            if is_notification:
                return True
            await self._write({
                "jsonrpc": "2.0",
                "error": {"code": -32603, "message": str(exc)},
                "id": req_id,
            })
            return True

        if is_notification:
            return True
        await self._write({"jsonrpc": "2.0", "result": result, "id": req_id})
        return True

    async def _write(self, obj: dict) -> None:
        payload = (json.dumps(obj, ensure_ascii=False) + "\n").encode("utf-8")
        sys.stdout.buffer.write(payload)
        sys.stdout.buffer.flush()


async def main_async(argv: list[str]) -> int:
    global _LOG_LEVEL

    parser = argparse.ArgumentParser(description="Servidor MCP de tuxwarpd + tux-framework (Mojo 1.3 + MAX 26.8)")
    parser.add_argument("--workspace", default=os.getcwd(), help="Raíz del workspace (por defecto cwd)")
    parser.add_argument("--timeout", type=int, default=_DEFAULT_TIMEOUT, help="Timeout por comando en segundos")
    parser.add_argument(
        "--backend", choices=["native", "auto"], default="auto",
        help="Compatibilidad con lanzadores existentes (sin efecto)",
    )
    parser.add_argument("--log-level", choices=["debug", "info", "warn", "error"], default=_LOG_LEVEL)
    args = parser.parse_args(argv)

    _LOG_LEVEL = args.log_level
    root = Path(args.workspace).resolve()
    if not root.is_dir():
        _log("error", f"workspace no existe: {root}")
        return 1

    _log("info", f"Starting {SERVER_NAME} (workspace={root})")
    workspace = Workspace(str(root))
    _log("info", f"Python: {workspace.python_bin or 'NOT FOUND'}")
    _log("info", f"Mojo:   {workspace.mojo_bin or 'NOT FOUND'}")
    _log("info", f"Pixi:   {workspace.pixi_bin or 'NOT FOUND'}")
    _log("info", f"Tools:  {len(TOOL_REGISTRY)} registered")

    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader()
    protocol = asyncio.StreamReaderProtocol(reader)
    await loop.connect_read_pipe(lambda: protocol, sys.stdin)
    _log("info", "stdio transport ready")

    client = MCPClient(workspace, reader)
    while True:
        try:
            if not await client.serve_once():
                break
        except asyncio.CancelledError:
            break
        except Exception as exc:  # noqa: BLE001
            _log("error", f"Request loop error: {exc!r}")
            break

    _log("info", "MCP server shutting down")
    return 0


def main() -> None:
    _register_all()
    try:
        sys.exit(asyncio.run(main_async(sys.argv[1:])))
    except KeyboardInterrupt:
        sys.exit(0)
    except Exception as exc:  # noqa: BLE001
        print(json.dumps(
            {"jsonrpc": "2.0", "error": {"code": -32603, "message": str(exc)}, "id": None}
        ), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()

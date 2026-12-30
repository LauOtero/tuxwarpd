#!/usr/bin/env python3
"""Enlaza el framework tux-framework (tux-framework) dentro del workspace mediante symlinks.

Idempotente. Mantiene enlaces **relativos** (portables, p. ej. tras clonar desde
GitHub) a la fuente canónica del framework:

  tux-framework                      -> ../lib_mojo/tux-framework (según tux-framework_DIR)
  src/tux_framework                         -> ../tux-framework/src/tux_framework
  src/tux_framework_common                  -> ../tux-framework/src/tux_framework_common
  src/tux_framework_gpu                     -> ../tux-framework/src/tux_framework_gpu
  .trae/rules/arquitectura-tux-framework.md -> ../../tux-framework/rules/arquitectura-tux-framework.md
  .trae/skills/mojo-tux-framework-*         -> ../../tux-framework/skills/mojo-tux-framework-*

Orden de búsqueda del framework:

  1. Variable de entorno `tux-framework_DIR`.
  2. `tux-framework` en la raíz del workspace (enlace o directorio).
  3. Directorio hermano `../lib_mojo/tux-framework` (disposición local).
  4. Directorio hermano `../tux-framework` (clon hermano habitual).

No se clona ni se copia el framework: los enlaces externos están ignorados por
`.gitignore` y este script los recrea en cada clon limpio.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPONENTS = ("tux_framework", "tux_framework_common", "tux_framework_gpu")


def resolve_framework() -> Path:
    """Localiza la raíz del repositorio canónico tux-framework."""
    override = os.environ.get("tux-framework_DIR", "").strip()
    if override:
        return Path(override).expanduser().resolve()
    workspace_link = ROOT / "tux-framework"
    if (workspace_link / "src").is_dir():
        return workspace_link.resolve()
    for candidate in (
        ROOT.parent / "lib_mojo" / "tux-framework",
        ROOT.parent / "tux-framework",
    ):
        if (candidate / "src").is_dir():
            return candidate.resolve()
    return (ROOT.parent / "lib_mojo" / "tux-framework").resolve()


def ensure_symlink(link: Path, target: Path) -> str:
    """Crea o actualiza `link` como symlink relativo hacia `target`.

    Si el enlace existe pero es absoluto o apunta a otro sitio, se reemplaza
    por uno relativo para no publicar rutas de máquina.
    """
    expected = os.path.relpath(target, link.parent)
    if link.is_symlink():
        if os.readlink(link) == expected and link.resolve() == target.resolve():
            return "ok"
        link.unlink()
        link.symlink_to(expected)
        return "actualizado"
    if link.exists():
        raise RuntimeError(
            f"{link} existe y no es un symlink; no se sobrescribe automáticamente"
        )
    link.parent.mkdir(parents=True, exist_ok=True)
    link.symlink_to(expected)
    return "creado"


def ensure_framework_link(framework: Path) -> str:
    """Mantiene el enlace raíz `tux-framework` apuntando al framework."""
    root_link = ROOT / "tux-framework"
    if root_link.is_dir() and not root_link.is_symlink():
        return "ok (directorio local)"
    return ensure_symlink(root_link, framework)


def framework_links(framework: Path) -> list[tuple[Path, Path]]:
    """Pares (enlace, destino) que pasan por el enlace raíz `tux-framework`."""
    base = ROOT / "tux-framework"
    links: list[tuple[Path, Path]] = []
    for component in COMPONENTS:
        if (framework / "src" / component).is_dir():
            links.append((ROOT / "src" / component, base / "src" / component))
    if (framework / "rules" / "arquitectura-tux-framework.md").is_file():
        links.append(
            (
                ROOT / ".trae" / "rules" / "arquitectura-tux-framework.md",
                base / "rules" / "arquitectura-tux-framework.md",
            )
        )
    skills_dir = framework / "skills"
    if skills_dir.is_dir():
        for skill in sorted(skills_dir.glob("mojo-tux-framework-*")):
            if skill.is_dir():
                links.append(
                    (ROOT / ".trae" / "skills" / skill.name, base / "skills" / skill.name)
                )
    return links


def main() -> int:
    framework = resolve_framework()
    if not (framework / "src").is_dir():
        print(
            f"ERROR: no se encontró el framework tux-framework en {framework}. "
            "Clónalo como directorio hermano (`../tux-framework`), enlázalo en "
            "`tux-framework` o define tux-framework_DIR.",
            file=sys.stderr,
        )
        return 1

    errors = 0
    try:
        state = ensure_framework_link(framework)
        print(f"{state:<18} tux-framework")
    except RuntimeError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        errors += 1

    for component in COMPONENTS:
        if not (framework / "src" / component).is_dir():
            print(f"ERROR: falta {framework / 'src' / component}", file=sys.stderr)
            errors += 1

    for link, target in framework_links(framework):
        try:
            state = ensure_symlink(link, target)
        except RuntimeError as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            errors += 1
            continue
        rel_link = link.relative_to(ROOT)
        print(f"{state:<18} {rel_link} -> {os.readlink(link)}")

    return 1 if errors else 0


if __name__ == "__main__":
    raise SystemExit(main())

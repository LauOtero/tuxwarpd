## Descripción de los cambios

Breve descripción de qué cambios se realizaron y por qué.

## Tipo de cambio

Por favor, elimina las que no correspondan:

- [ ] **Nueva funcionalidad** (nueva característica, módulo)
- [ ] **Corrección de bug** (fix que no rompe compatibilidad)
- [ ] **Refactorización** (mejoras internas, sin nueva funcionalidad)
- [ ] **Documentación** (solo docs, sin cambios de código)
- [ ] **Testing** (nuevos tests o KAT)

## Checklist antes de merge

- [ ] He seguido el [checklist de máximo aprovechamiento §3](.trae/rules/arquitectura-tuxwarpd.md) de portabilidad, rendimiento, resiliencia y RT determinista
- [ ] He actualizado el mapa de arquitectura `.trae/rules/arquitectura-tuxwarpd.md` si es necesario
- [ ] He ejecutado `pixi run build` y compila sin errores con `-O3`
- [ ] He ejecutado `pixi run test` (54 suites framework + 3 suites propias) en verde
- [ ] He ejecutado `pixi run doc-gate` sin warnings de docstrings faltantes
- [ ] He verificado cross-compile IR en las arquitecturas objetivo
- [ ] No hay duplicación de capacidades del framework (`tux_framework/crc`, `tux_framework/crypto`, etc.)
- [ ] He añadido tests unitarios/KAT correspondientes si añado nueva funcionalidad
- [ ] He probado con `pixi run format` el código modificado

## Lista de cambios

- 

## Problema relacionado

Fixes # (issue number)

## Checklist de RT determinista (si toca)

- [ ] No afecta al determinismo RT sin guarded `comptime if`
- [ ] Alineación de caché 64B/128B documentada si es pertinente
- [ ] WCET documentado para operaciones críticas
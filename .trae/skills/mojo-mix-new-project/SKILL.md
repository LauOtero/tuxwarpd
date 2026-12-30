---
name: mojo-mix-new-project
description: Estructura inicial para un proyecto Mojo 1.3.0 usando pixi/uv. Cubre configuración del toolchain, directorios estándar, flags de compilación (incluidas las correcciones de --march/--mcpu en 1.3), precompilación con --namespace (1.3), flags de diagnóstico ocultos (--elaboration-stats, --parser-stats, --max-expr-nesting-depth) y tooling de desarrollo (mojo run --print-*, mojo debug con targets, señal de crash en mojo run).
metadata:
  author: Tuxedo Team
---

# Nuevo proyecto Mojo 1.3.0

> **NOTA**: Esta skill cubre la configuración inicial de un proyecto **Mojo** desde cero. Para migración de código existente o funcionalidades específicas, consulta las otras skills de esta colección (`mojo-syntax`, `mojo-api-design`, `mojo-metaprogramming`, etc.).

## Cuándo usar esta skill

Al iniciar un **nuevo proyecto Mojo** desde cero. Si ya tienes un proyecto existente y deseas agregar funcionalidad Mojo, usa las skills correspondientes (`mojo-syntax`, `mojo-api-design`, etc.) en lugar de esta.

## Estructura de proyecto mínima

```text
mi-nuevo-proyecto/
├── src/
│   └── mi_nuevo_proyecto/
│       └── __init__.mojo
├── test.mojo
├── conda.recipe/
│   └── recipe.yaml
├── LICENSE
└── README.md
```

## `recipe.yaml` mínimo

```yaml
context:
  version: "0.1.0"

package:
  name: mi-nuevo-proyecto
  version: ${{ version }}

source:
  - git: https://github.com/yourname/mi-nuevo-proyecto.git
    rev: a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5f6a1b2

build:
  number: 0
  script:
    - mojo precompile src -o $PREFIX/lib/mojo/mi_nuevo_proyecto.mojoc
```

**1.1+ (breaking):** `.mojopkg` se **eliminó**; la salida de `mojo precompile` es `.mojoc`. Un `recipe.yaml` con `.mojopkg` no publica un paquete cargable por Mojo 1.3.0.

**1.3 (opcional):** si el paquete se importa con namespace (p. ej. `foo.bar.mi_nuevo_proyecto`), pasa `--namespace`:

```yaml
    - mojo precompile --namespace foo.bar src -o $PREFIX/lib/mojo/foo/bar/mi_nuevo_proyecto.mojoc
```

Un paquete `pkg` construido con `--namespace foo.bar` debe colocarse en `foo/bar/pkg.mojoc` e importarse como `foo.bar.pkg`. Mientras precompila, el paquete puede referirse a sí mismo tanto por `pkg` como por `foo.bar.pkg`; ambos resuelven al source.

**1.3 (útil):** `mojo precompile` honra `--warn-on-unstable-apis`; añádelo si quieres detectar uso de APIs inestables durante la precompilación:

```yaml
    - mojo precompile --warn-on-unstable-apis src -o $PREFIX/lib/mojo/mi_nuevo_proyecto.mojoc
```

## Herramientas de inicialización

### Usando `pixi`

```bash
pixi init --template mojo mi-nuevo-proyecto
cd mi-nuevo-proyecto
pixi add mojo=1.3
```

### Usando `uv`

```bash
uvx mojo mix new mi-nuevo-proyecto
```

### Instalación directa con `pip` (alternativa)

```bash
pip install mojo==1.3.0 max-core>=26.7.0
```

`mojo` (stdlib + compilador) y `max-core` (paquete MAX: `max.gpu`, `max.algorithm`, `max.profiler`, `parallelize`, `DeviceContext`, etc.) son paquetes separados. Si el proyecto usa `max.gpu`, `parallelize`, `profiling_range` o `max.profiler.cpu`, fija una versión mínima de `max-core` en el README.

## Configuración del toolchain

Verifica la versión del compilador Mojo:

```bash
pixi run mojo --version
```

o vía MCP:

```python
run_mcp(
    server_name="tuxedort-mojo",
    tool_name="mojo_version",
    args={}
)
```

El toolchain de Mojo 1.3.0 requiere MAX 26.7+ para las APIs de runtime (`max.gpu`, `max.algorithm`, `max.profiler.cpu`, `parallelize`). Consulta las skills `mojo-gpu-fundamentals`, `mojo-parallelize` y `mojo-max-runtime-tuning` para los detalles.

## Flags de compilación para Mojo 1.3.0

| Flag | Propósito | Cuándo usarlo |
|------|-----------|---------------|
| `-O0` | Sin optimizar | Depuración; `mojo debug` lo implica |
| `-O2`, `-O3` (por defecto) | Optimización | Producción; **no** perfiles builds sin optimizar |
| `-g0` (defecto) / `-g1` / `-g2` | Nivel de depuración | `-g1` (line-tables) para `perf`/VTune; `-g2` (full) solo si no importa el overhead |
| `--debug-level=<nivel>` | Alias de `-g` | Igual que arriba |
| `--emit llvm` / `--emit asm` / `--emit object` | Emitir IR LLVM / asm / object | Debug, interop C, inspección de codegen |
| `--emit` con targets GPU | 1.2: un fichero por kernel offload; Metal añade `air` | Kernels GPU |
| `--march=<cpu>` / `--mcpu=<cpu>` | Fijar CPU y features para codegen | **1.3: ahora sí tienen efecto** (antes se ignoraban). Si el benchmark o el binario debe reflejar la CPU real, pásalos |
| `--target-cpu` / `--target-accelerator` | Target de CPU/GPU | `mojo debug` los reenvía al programa (1.3) |
| `--sanitize thread` | ThreadSanitizer | **1.3: no aborta antes de `main()`**; TSan sin falsas carreras del runtime |
| `--diagnostic-format json` | Diagnósticos en JSON | Parseo en CI; verifica con `mojo build --help` que `mojo build` lo acepte |
| `--warn-on-unstable-apis` | Avisar de APIs inestables | `mojo precompile` lo honra (1.3) |
| `--namespace <ns>` (solo `mojo precompile`) | Embeber namespace en el `.mojoc` | 1.3 |
| `--interpreter-libs=<ruta>` (oculto) | Cargar shared library para `external_call` en comptime | 1.3, experimental; repetir para varias librerías |

**No uses `-Werror` ni `--release`**: Mojo no los expone como flags del CLI (aunque alguna documentación antigua los mencione). Usa `-O3` para release y revisa `--help`/`--help-hidden` para el conjunto exacto en tu versión.

**INCORRECTO**: `mojo build -target mojo1.2 app.mojo` — `-target mojoX.Y` no es una flag de Mojo. La versión del toolchain se gestiona con `pixi add mojo=X.Y` o `pip install mojo==X.Y.Z`.
**CORRECTO**: `pixi add mojo=1.3` y `mojo build -O3 -g1 app.mojo`.

## Flags de diagnóstico y perfilado (ocultos, 1.1/1.3)

`--help-hidden` lista las flags ocultas. Útiles durante el desarrollo:

| Flag | Versión | Propósito |
|------|---------|-----------|
| `--mlir-timing` | 1.1 | Tiempo por pass/análisis de MLIR |
| `--mlir-timing-display=tree\|list` | 1.1 | Presentación del report de MLIR |
| `--llvm-timing` | 1.1 | Tiempo por pass de LLVM; **fija 1 thread** |
| `--elaboration-stats` | 1.3 | `comptime for` y llamadas al intérprete comptime |
| `--parser-stats` | 1.3 | Tiempo del parser por declaración |
| `--timing-json` | 1.1/1.3 | Salida JSON a stderr; 1.3 incluye `elaboration` |
| `--timing-file=<ruta>` | 1.1/1.3 | Salida a fichero |
| `--max-expr-nesting-depth=<N>` | 1.3 | Límite de anidamiento de expresiones (default 1000) |

**Tip**: apunta `MODULAR_CACHE_DIR` a un directorio vacío para perfiles de pipeline completo (la caché caliente reporta poco). `--llvm-timing` mide el trabajo de LLVM, no el coste real de un build paralelo.

## Tooling de desarrollo (1.3)

### `mojo run`

`mojo run` maneja `--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators` (1.3). Útiles para verificar qué target se está usando sin pasar por `--help-hidden`.

### `mojo debug`

`mojo debug` reenvía `--target-cpu` y `--target-accelerator` al programa (1.3). Útil para depurar en una CPU/GPU distinta a la del host.

### Crashes y señales

Cuando un programa ejecutado con `mojo run` crashea, `mojo` termina con **la señal del programa** (SIGSEGV, SIGABRT, SIGBUS) en lugar de exit 1 (1.3). En macOS, el crash report se suprime por defecto; actívalo con `MODULAR_DEBUG=macos-crash-report`.

### Tests

`mojo test` **no existe** en Mojo 1.3. Los tests se ejecutan con `mojo run`:

```bash
mojo run test.mojo                     # todos los tests
mojo run test.mojo --only test_inc_one # aislar un test
```

Ejemplo de `test.mojo`:

```mojo
from std.testing import assert_equal, assert_raises, TestSuite

def test_increment() raises:
    assert_equal(inc(1), 2)

def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
```

`__functions_in_module()` (1.3) tiene un fix de crash intermitente en `discover_tests()`.

### Velocidad de compilación (1.2/1.3)

- **1.2**: `jemalloc` en el compilador (Linux); compilar kernels GPU grandes ~10-13% más rápido.
- **1.3**: compilación de seis modelos MAX 1.75x-7.34x más rápida en 128 vCPU; `mojo precompile` de stdlib ~1.21x con output idéntico. `@inline(.always)` con cadenas de alias comptime ya no es exponencial; lowering de llamadas directas y list literals ya no es cuadrático; uniones grandes (Optional anidados) compilan mucho más rápido.

## Anti-patrones (Mojo 1.3.0)

- ❌ **No uses `mojo package` para distribución pública**: produce `.mojoc` (desde 1.1; `.mojopkg` ya no existe). Usa `mojo precompile`.
- ❌ **No omitas `mojo precompile` en el build script**: necesario para distribuir árbol de fuentes; genera `.mojoc`, no `.mojopkg`.
- ❌ **No uses `-target mojoX.Y`**: no es una flag de Mojo. La versión se fija con `pixi add mojo=X.Y` / `pip install mojo==X.Y.Z`.
- ❌ **No uses `-Werror` ni `--release`**: Mojo no los expone; usa `-O3` para release y `--warn-on-unstable-apis` para avisos.
- ❌ **No uses `fn`**: eliminado en 1.1; `def` siempre.
- ❌ **No uses `alias`**: eliminado en 1.1; `comptime` en su lugar.
- ❌ **No uses `let`**: eliminado en 1.0; `var`.
- ❌ **No uses `@parameter if` / `@parameter for`**: eliminados en 1.1; `comptime if` / `comptime for`.
- ❌ **No uses `.mojopkg`**: eliminado en 1.1; `.mojoc`.
- ❌ **No uses `std.gpu`**: privado desde 1.1; `max.gpu`. `from std.gpu import ...` falla con nota.
- ❌ **No importes `parallelize` de `std.algorithm`**: `from max.algorithm import parallelize`.
- ❌ **No importes `std.runtime.asyncrt`**: privado desde 1.1; `initialize_runtime()` y `parallelism_level()` están en `std.runtime`.
- ❌ **No uses `has_*_gpu_accelerator()`**: eliminado en 1.2; `default_accelerator().is_*_gpu()` (1.3, `max.gpu.host`) o `CompilationTarget.is_*_gpu()` (1.2).
- ❌ **No uses `std.sys.default_accelerator()`**: eliminado en 1.3; `from max.gpu.host import default_accelerator`.
- ❌ **No uses `std.sys.intrinsics.ballot()`**: eliminado en 1.3; `max.gpu.primitives.warp.vote()`.
- ❌ **No uses `readfirstlane()`/`sendmsg()`/`implicitarg_ptr()` desde `std.sys.intrinsics`**: movidos a `max.gpu.intrinsics` (1.3).
- ❌ **No uses `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()`**: eliminados en 1.3.
- ❌ **No uses `std.builtin.simd`**: renombrado a `std.simd` (1.2).
- ❌ **No uses `std.hashlib`**: renombrado a `std.hash` (1.2).
- ❌ **No uses `std.builtin.enum_like` / `EnumLike` desde el prelude**: `from std.builtin._enum import EnumLike` (1.3).
- ❌ **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import**: `from std.memory import ...` (1.3).
- ❌ **No uses `enum`/`union` como identificadores**: keywords en 1.3; un método sí puede llamarse `enum`/`union` (`Set.union()`).
- ❌ **No uses `Optional.Some`/`.None`**: `.some`/`.none` (1.3, sin alias; breaking).
- ❌ **No uses `find()`/`rfind()` comparados con `-1` o `>= 0`**: `find()` devuelve `Optional[Int]` en 1.3; `s.find(x) == -1` es **siempre False**; `if s.find(x):` es True solo si se encuentra. Usa `in`, `not in`, o `if case .some(i) = s.find(x)`.
- ❌ **No uses `ord(text)` sin `raises`**: lanza si no es exactamente un codepoint (1.3).
- ❌ **No uses `String(from_utf8=)` sin `raises`**: lanza `UTF8Error` (1.3).
- ❌ **No uses `String.capacity()`/`reserve()`**: `capacity_bytes()`/`reserve_bytes()` (1.3).
- ❌ **No uses `String.isspace()`**: `is_ascii_whitespace()` (1.2).
- ❌ **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`**: `Int.max`/`UInt8.min`/`Float32.max_finite` (1.3).
- ❌ **No uses `TypeList.of`/`reflect[T].field`**: `TypeList.Of`/`reflect[T].Field` (1.3).
- ❌ **No uses `ParameterList.size`**: `ParameterList.length` (1.3).
- ❌ **No uses `IsTriviallyCopyable[T]`**: `is_trivially_copyable[T]` (1.3).
- ❌ **No uses `__del__is_trivial` etc.**: `__unsafe_is_trivially_*` (1.3).
- ❌ **No uses `@explicit_destroy("msg")`**: `not Deinitable else "msg"` o `Deinitable where cond else "msg"` (1.3).
- ❌ **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count`**: eliminados en 1.3. Usa `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`, `alloc(Layout[T](length=n))` o `List`, `Layout[T](length=n)`.
- ❌ **No uses `MaybeUninit` como `ImplicitlyCopyable`**: `Copyable`, `.copy()` (1.3).
- ❌ **No uses `Pointer(unsafe_from_address=0)`**: aborta en 1.3; `Optional[Pointer]`.
- ❌ **No uses `Atomic[DType.int64]`**: `Atomic[Int64]` (1.1).
- ❌ **No uses `s = "0" + s`**: error de aliasing en 1.3; variable temporal.
- ❌ **No retengas `Span`/puntero/referencia a un `List` a través de `append`**: interior origins (1.3), error de compilación.
- ❌ **No uses `ref i = opt.value(); opt = None; use(i)`**: error en 1.3; `guard case .some(x) = opt`.
- ❌ **No uses `guard` con `else` que cae**: debe salir (1.3).
- ❌ **No uses `match` sin `case _` sobre `EnumLike` abierto o literales**: warning (1.3).
- ❌ **No uses `async`/`await` sin prefijo**: warning en 1.2+; `__async`/`__await` son inestables. No los uses en APIs públicas.
- ❌ **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor (1.3).
- ❌ **No uses `SIMD.cast()` cuando el rango importa**: `try_cast()` lanza `TryCastSIMDError` (1.3).
- ❌ **No uses `pow(base, exp)` para modular**: `pow(base, exp, mod)` (1.3).
- ❌ **No uses `**` con exponente entero asumiendo truncado a 32 bits**: no trunca; `Int ** -1` aborta en runtime (1.3).
- ❌ **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`**: `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` (1.3).
- ❌ **No uses `!=` con NaN esperando False**: devuelve True; `Bool(NaN)` es True (1.3).
- ❌ **No uses `FileHandle` como `Defaultable` ni `f.close()` sin `^`**: `Optional[FileHandle]`, `f^.close()` (1.3).
- ❌ **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`**: `BorrowedFileDescriptor` (1.3).
- ❌ **No uses `IOError` sin `kind()`** si necesitas clasificar: `e.kind()` con `match` y `case _` (enum abierto, 1.3).
- ❌ **No uses `ConvertibleToPython` con constructores dedicados**: constructor único + `ConversionToPythonErrorType` (1.3).
- ❌ **No uses `Index(m, n)`/`IndexList` donde una tupla basta**: `(m, n)` (idiomatic-mojo §5).
- ❌ **No uses `Int(block_idx.x)`**: ya es `Int` (idiomatic-mojo §3).
- ❌ **No uses `List[Int](1, 2, 3)`**: literal `[1, 2, 3]` (idiomatic-mojo §10).
- ❌ **No uses `rebind` sin justificar**: elimina cada `rebind` que añadas (idiomatic-mojo §7).
- ❌ **No uses `Span[Byte, origin_of(list)]`**: `Span[Byte, _]` o `type_of(Span(list))` (1.3).
- ❌ **No uses `--mlir-timing` con `--num-threads > 1` esperando un timing paralelo**: `--llvm-timing` fija 1 thread.
- ❌ **No esperes timings con la caché caliente**: apunta `MODULAR_CACHE_DIR` a un directorio vacío.
- ❌ **No uses `--elaboration-stats` o `--parser-stats` sin `--help-hidden`**: están ocultos.

## Reglas prácticas

1. **Estructura `src/<nombre>/`**: `mojo precompile src` busca el paquete en esta ruta.
2. **Usa `mojo precompile` no `mojo package`**: para distribución pública, genera `.mojoc` (no `.mojopkg`, eliminado en 1.1).
3. **Verifica `mojo --version` antes de iniciar**: asegúrate de que el toolchain es 1.3.0; si usas `max.gpu`/`parallelize`, fija `max-core>=26.7.0`.
4. **Incluye `test.mojo` desde el inicio**: `mojo test` no existe; usa `mojo run` + `TestSuite.discover_tests`.
5. **Documenta la versión mínima de Mojo** en el README si usas características recientes (`enum`/`union`, `guard`, `match`/`case`, `comptime if/for`, `comptime match`, `comptime guard`).
6. **Fija la versión de `mojo` y `max-core` en `pixi`/`pip`**: `pixi add mojo=1.3 max-core>=26.7.0` o `pip install mojo==1.3.0 max-core>=26.7.0`.
7. **Usa `--namespace` en `mojo precompile`** (1.3) si el paquete se importa con namespace (`foo.bar.pkg`); coloca el `.mojoc` en `foo/bar/pkg.mojoc`.
8. **Añade `--warn-on-unstable-apis`** a `mojo precompile` (1.3) si quieres detectar uso de APIs inestables.
9. **Para release**: `mojo build -O3` (no `--release`). **Para perfilado**: `mojo build -g1 -O3` (line-tables sin coste de optimización). **No existe `mojo build --debug`**: usa `-g1`/`--debug-level`.
10. **Usa `--march=<cpu>` / `--mcpu=<cpu>`** (1.3: ahora sí fijan codegen) si el binario debe reflejar una CPU concreta; revisa que los benchmarks midan la CPU real.
11. **`--sanitize thread`** (1.3): no aborta antes de `main()`; TSan sin falsas carreras del runtime.
12. **`mojo run --print-effective-target`** (1.3) para verificar el target sin pasar por `--help-hidden`; `--print-supported-*` para listar targets/CPUs/aceleradores.
13. **`mojo debug --target-cpu`/`--target-accelerator`** (1.3): ahora se reenvían al programa; útil para depurar en hardware distinto al host.
14. **Crash de `mojo run`** (1.3): termina con la señal del programa; útil para `perf`/sanitizers y scripts de CI.
15. **Diagnóstico de compilación lenta** (1.1/1.3, oculto): `--mlir-timing`, `--llvm-timing`, `--elaboration-stats`, `--parser-stats`, `--timing-json`, `--timing-file`; `--help-hidden` para verlos.
16. **`--max-expr-nesting-depth=<N>`** (1.3): sube el límite de 1000 niveles de anidamiento de expresiones si un script de generación produce expresiones más profundas.
17. **`--interpreter-libs=<ruta>`** (1.3, oculto): carga shared libraries para `external_call` en comptime (hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido).
18. **`mojo doc --namespace`** (1.3): documenta un paquete que se importa a sí mismo con namespace; `mojo doc` en `.mojoc` también se ha corregido.
19. **`__functions_in_module()`** (1.3) fix de crash intermitente en `TestSuite.discover_tests()`; `assert_raises` ampliado (`[T]`, `error=...`, `check=...`); `assert_equal` con `Optional`.
20. **Compilación más rápida** (1.2/1.3): `jemalloc` en el compilador (1.2); 1.75x-7.34x en modelos MAX (1.3); `mojo precompile` de stdlib ~1.21x. Si la compilación es el cuello, verifica la versión.
21. **`.mojoc` con namespace** (1.3): el import path debe coincidir con el `--namespace` usado al precompilar; un `.mojoc` precompilado sin namespace no se puede importar con namespace y viceversa.
22. **`mojo precompile` honra `--warn-on-unstable-apis`** (1.3); antes se ignoraba.
23. **`mojo run` maneja `--print-*`** (1.3); `mojo debug` reenvía targets; `mojo precompile` honra `--warn-on-unstable-apis`. Las opciones CLI que antes se ignoraban ahora tienen efecto.
24. **`--emit` con targets GPU** (1.2): un fichero por kernel offload; Metal gana `air` (un fichero AIR por kernel).
25. **Fija `MODULAR_CACHE_DIR`** a un directorio vacío para perfiles de compilación con pipeline completo (caché caliente reporta poco); Mojo conserva cachés que otra instalación use (1.3, #7339).
26. **`--diagnostic-format json`**: salida parseable para CI; verifica con `mojo build --help` que `mojo build` lo acepte (documentado para `mojo precompile`).
27. **`std.gpu` es privado** (1.1+): `from max.gpu import ...`; `from std.gpu import ...` falla con nota.
28. **`parallelize` está en `max.algorithm`**, no `std.algorithm`; `initialize_runtime()` y `parallelism_level()` están en `std.runtime`, no `std.runtime.asyncrt` (privado desde 1.1).
29. **`default_accelerator()` está en `max.gpu.host`** (1.3); `has_*_gpu_accelerator()` eliminado en 1.2; `CompilationTarget.is_*_gpu()` (1.2) sigue funcionando.
30. **`enum` y `union` son keywords** (1.3): no los uses como identificadores; un método sí puede llamarse `enum`/`union`.
31. **`Optional.some`/`.none`** (1.3, sin alias): actualiza `match`/`if case`; `Optional(5)` sigue funcionando.
32. **`find()`/`rfind()` → `Optional[Int]`** (1.3): `== -1`, `!= -1`, `>= 0`, `if s.find(x):` son errores idiomáticos; `in`, `not in`, o `if case .some(i) = s.find(x)`.
33. **`ord(text)` y `String(from_utf8=)` lanzan** (1.3): `raises` obligatorio.
34. **`FileHandle`** (1.3): no `Defaultable`; `close()` consume (`f^.close()`); `Optional[FileHandle]` mismo tamaño; `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor`.
35. **`IOError`/`IOErrorKind`** (1.3): `e.kind()`; `IOErrorKind` es enum abierto (`case _`); múltiples `except` tipados + `except as e`.
36. **`EnumLike`** (1.3): fuera del prelude; `from std.builtin._enum import EnumLike`; solo para enums abiertos.
37. **`alloc`, `Layout`, `dealloc`, `OpaquePointer`** (1.3): fuera del prelude; `from std.memory import ...`.
38. **`Layout.count` → `length`** (1.3); `alloc[T](n)` → `alloc(Layout[T](length=n))` o `List`; `MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`).
39. **`ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`** (1.3): eliminados; `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
40. **`Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite`** (1.3); `AddressSpace.SHARED`/`Ordering.SEQUENTIAL` → `.shared`/`.sequential`; `TypeList.of`/`reflect[T].field` → `Of`/`Field`; `ParameterList.size` → `length`; `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]`; `__del__is_trivial` etc. → `__unsafe_is_trivially_*`.
41. **`@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
42. **`String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()`** (1.3); `String.isspace()` → `is_ascii_whitespace()` (1.2); `std.hashlib` → `std.hash` (1.2); `std.builtin.simd` → `std.simd` (1.2).
43. **`Atomic[Int64]`** (no `Atomic[DType.int64]`) (1.1).
44. **`SIMD.cast()` wrap; `try_cast()` lanza** (1.3); `pow(base, exp, mod)`; `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`; `!=` con NaN → True.
45. **`s = "0" + s`** error de aliasing (1.3); `ref i = opt.value(); opt = None` error → `guard case .some(x) = opt`; no retengas `Span`/puntero/referencia a un `List` a través de `append` (interior origins).
46. **`guard`** (1.3) con `else` que no cae; `guard case .some(x) = opt` para bindear y salir; `comptime guard` para comptime.
47. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3); un `case _` trailing sobre match cubierto avisa inalcanzable.
48. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
49. **`parallelize_over_rows` con tupla `(4, 2)`** (1.3); `Index(m, n)` donde una tupla basta → `(m, n)` (idiomatic-mojo §5).
50. **Legacy closures eliminadas** (1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor; función pasada como parámetro comptime debe ser `thin`.
51. **`ConvertibleToPython`** (1.3): constructor único; `ConversionToPythonErrorType` si la conversión lanza.
52. **`assert_raises` ampliado** (1.3): `[T]`, `error=...`, `check=...`; `assert_equal` con `Optional`.
53. **`abi(.c)` / `abi("C")`** (1.3) y `external_call()` en comptime con `--interpreter-libs` (hasta 6 args puntero/64-bit, retorno 64-bit o nada; cache por nombre+contenido).
54. **`get_function_name()`** (1.3): nombre original a través de tipos de función variádica `thin`.
55. **`__functions_in_module()`** fix (1.3): crash intermitente de `discover_tests` arreglado.
56. **`mojo debug` reenvía `--target-cpu`/`--target-accelerator`** (1.3); `mojo run` maneja `--print-*` (1.3); `mojo precompile` honra `--warn-on-unstable-apis` (1.3); `--march`/`--mcpu` fijan codegen (1.3).
57. **`--sanitize thread`** (1.3): no aborta antes de `main()`; TSan sin falsas carreras del runtime.
58. **Crash de `mojo run`** (1.3): señal del programa; en macOS crash report suprimido (`MODULAR_DEBUG=macos-crash-report` para recuperarlo).
59. **`--emit` con targets GPU** (1.2): un fichero por kernel offload; Metal gana `air`.
60. **Fork bajo `mojo run`** (1.3): el hijo ya no crashea (`SIGABRT` en macOS, #7545).
61. **`mojo doc --namespace`** (1.3): documenta paquetes que se importan a sí mismos con namespace; `mojo doc` en `.mojoc` se ha corregido (antes crasheaba con warnings en docstrings o reportaba redefinición espuria).

## Referencias

- [Mojo 1.3.0 release notes](https://mojolang.org/releases/v1.3.0/)
- [Mojo 1.2.0 release notes](https://mojolang.org/releases/v1.2.0/)
- [Mojo 1.1.0 release notes](https://mojolang.org/releases/v1.1.0/)
- [Mojo 1.0.0 release notes](https://mojolang.org/releases/v1.0.0/)
- [MCP tuxedort-mojo tools](run_mcp server_name="tuxedort-mojo")
- [pixi.sh](https://pixi.sh) — gestor de paquetes y entornos
- [uv](https://astral.sh/uv) — alternativa rápida a pip/pixi
- Skills de esta colección: `mojo-syntax`, `mojo-api-design`, `mojo-metaprogramming`, `mojo-parallelize`, `mojo-gpu-fundamentals`, `mojo-c-ffi`, `net.mojoworking`, `mojo-cpu-profiling`, `mojo-debug-flow`, `mojo-async-rt`, `mojo-max-runtime-tuning`, `mojo-idiomatic-review`
```

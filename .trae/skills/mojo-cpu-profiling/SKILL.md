---
name: mojo-cpu-profiling
description: Perfila código Mojo y MAX en CPU. Cubre std.benchmark (microbenchmarks en Mojo, incluido QuickBench.run con closure única en 1.3), perf/VTune con símbolos de depuración (-g1), profiling_range (spans Kineto en Mojo), max.profiler.cpu (métricas de CPU por PID en Python/MAX), las variables/flags de profiling de MAX, y las opciones de perfilado de compilación (--mlir-timing, --llvm-timing, --elaboration-stats, --parser-stats, --timing-json, --timing-file). Úsala siempre que el usuario pida medir, perfilar, encontrar cuellos de botella o comparar rendimiento de CPU en Mojo o MAX, antes de optimizar kernels o algoritmos, aunque no diga "profiling".
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
Capa de corrección para el conocimiento preentrenado sobre profiling de CPU en Mojo/MAX.
Cada línea cuesta contexto:
- Sé conciso. Tablas y código antes que prosa.
- No dupliques: lo que muestra un ejemplo no se explica además en un párrafo.
- Incluye solo lo que *difiera* de lo que generaría un modelo preentrenado.
- Compila cada ejemplo antes de añadirlo.
-->

# Profiling de CPU en Mojo 1.3 / MAX

Mojo (stdlib, `std.*`) y MAX (`max.*`, `profiling_range`) son documentaciones distintas. Mojo no trae un profiler propio: se mide con `std.benchmark`, se perfila con herramientas externas, los spans de MAX son opcionales, y el **tiempo de compilación** se perfila con flags del CLI (1.1/1.3).

## Qué usar

| Necesidad | Herramienta |
|-----------|-------------|
| Medir una función en Mojo (media, iteraciones, warmup) | `std.benchmark.run` |
| Medir un benchmark con argumentos (benchmark/black-box) | `QuickBench.run` (1.2/1.3) |
| Ver *dónde* se va el tiempo en runtime (hot spots) | `perf` / VTune sobre un binario con `-g1` |
| Spans con nombre en la traza de MAX | `profiling_range.Range` (Mojo) |
| CPU de un servidor MAX por PID | `max.profiler.cpu` (**Python**) |
| Perfil de un modelo MAX | flag `--profile` de `max generate` / `max benchmark` |
| Saber por qué tarda la **compilación** (MLIR/LLVM passes) | `--mlir-timing`, `--llvm-timing` (1.1) |
| Saber qué **comptime** hace lenta la compilación | `--elaboration-stats` (1.3, oculto) |
| Saber qué declaración hace lento el **parser** | `--parser-stats` (1.3, oculto) |
| Salida JSON o a fichero de los timings | `--timing-json`, `--timing-file` (1.1/1.3) |

## Microbenchmarks: `std.benchmark`

```mojo
from std.benchmark import run, Unit
from std.benchmark.compiler import keep

def work():
    var x = 0
    for i in range(1_000_000):
        x += i
    keep(x)  # evita que el compilador elimine el cálculo

def main():
    var report = run(work)
    report.print(Unit.ms)
```

- `run(fn)` hace warmup y lotes automáticamente; `report.mean()` devuelve segundos.
- Sin `keep()` / `black_box()` el compilador puede borrar el código medido.
- `std.time.time_function` mide una sola ejecución: no sirve para comparar.
- Los closures son **unified closures** (1.2): se pasan como argumento, no como parámetro comptime. Las formas `bench_function[fn]()` (parámetro comptime) se **eliminaron en 1.2**; `Bencher.iter_preproc()`, `Bencher.iter_custom()` y `Bench.bench_with_input()` toman su closure como argumento runtime. `Bench.bench_function()` acepta closures `raises` (1.2).
- **1.3: `QuickBench.run()`** ahora toma **un solo closure sin argumentos** en lugar de sus 11 overloads para funciones de 0 a 10 argumentos. Captura las entradas en lugar de pasarlas por separado:

```mojo
var x = 3.5
qb.run(lambda () {x} -> Float32: exp(x), bench_id=BenchId("exp"))
```

## Hot spots: `perf` / VTune

No existe `mojo build --debug`. El nivel de depuración es `--debug-level` (alias `-g`, `-g1`, `-g2`):

```bash
mojo build -g1 -o app app.mojo      # line-tables: símbolos sin coste de optimización
perf record -g ./app
perf report
```

| Flag | Nivel |
|------|-------|
| `-g0` | `none` (por defecto) |
| `-g1` | `line-tables` (suficiente para `perf`) |
| `-g` / `-g2` | `full` |

Mantén `-O3` (el valor por defecto) al perfilar: un build sin optimizar mide otra cosa.

**1.3 (señales y crashes):** al crashear, `mojo run` termina con la señal del programa (no exit 1), así el caller ve qué señal lo terminó. En macOS, un programa que crashea (build o run) ya no deja crash report en `~/Library/Logs/DiagnosticReports`; `MODULAR_DEBUG=macos-crash-report` para recuperarlo. Esto es útil si perfilas con `perf`/sanitizers y necesitas ver la causa del crash.

**1.3 (`--march` y `--mcpu`):** ahora sí fijan CPU y features para codegen (antes se ignoraban). Si perfiles con `--march=native` o similar, el binario ahora refleja la CPU real; revisa que el microbenchmark no esté midiendo código optimizado para una CPU diferente a la que ejecuta.

## Spans en Mojo: `profiling_range`

El paquete se llama **`profiling_range`** (no `max.profiler`) para no chocar con el `range()` builtin.

```mojo
from profiling_range import Range

def run_model():
    with Range("preprocess"):
        ...  # trabajo a medir
    with Range("matmul"):
        ...
```

- El nombre debe ser un literal (`StaticString`); aún no admite nombres construidos en tiempo de ejecución.
- Solo registra spans si el profiler de MAX está activo; si no, no hace nada.
- Los spans se ven en Nsight y en el visor de trazas basado en Kineto.

## `max.profiler.cpu` (solo Python)

Mide tiempo de CPU (usuario/sistema y utilización) de un conjunto de PIDs. Se usa como context manager:

```python
from max.profiler.cpu import CPUMetricsCollector, collect_pids_for_port

collector = CPUMetricsCollector(collect_pids_for_port(8000))
with collector:
    run_workload()
metrics = collector.get_stats()
```

- No tiene método `collect()`: es `with collector:` + `get_stats()`.
- `collect_pids_for_port` devuelve los PIDs (y sus hijos) que escuchan en un puerto.
- **1.3:** `BlockingSpinLock` es más rápido sin contención (adquirir el lock ya no asigna memoria y usa ordenaciones de memoria atómicas más débiles). Si tu servidor MAX o tu benchmark usa `BlockingSpinLock`, los tiempos cambian respecto a 1.2; tenlo en cuenta al comparar perfiles entre versiones.

## Habilitar el profiling de MAX

| Qué | Cómo |
|-----|------|
| Marcadores en el runtime | `MODULAR_ENABLE_PROFILING=on` (o `detailed`) |
| Captura desde la CLI | `max generate --profile` / `max benchmark --profile` |

Sin la variable, las llamadas de profiling son no-ops de coste mínimo.

## Perfilado de compilación (1.1/1.3)

Cuando "tarda la compilación" es el cuello de botella, Mojo tiene flags para ver dónde se va el tiempo. **Son opciones ocultas**: usa `--help-hidden` para listarlas.

### Tiempos de MLIR y LLVM (1.1)

```bash
mojo build --mlir-timing app.mojo            # cada pass/análisis de MLIR
mojo build --llvm-timing app.mojo            # cada pass de LLVM
mojo build --mlir-timing --mlir-timing-display=list app.mojo  # agregado por pass
```

- `--mlir-timing-display=tree` (por defecto): anida por estructura de pipeline. `list`: agrega por nombre de pass y ordena por tiempo total.
- `--llvm-timing` **fija el compile a un solo thread** y sobreescribe `--num-threads` (los timers de LLVM son globales al proceso y no thread-safe). Mide el trabajo de LLVM, no el coste de un build paralelo.
- Passes servidos de la caché de compilación **no se ejecutan**: una caché caliente reporta poco y un object cache hit deja el report de LLVM vacío. Apunta `MODULAR_CACHE_DIR` a un directorio vacío para medir un pipeline completo.

### Elaboración comptime (1.3)

```bash
mojo build --elaboration-stats app.mojo      # oculto
```

Lista cada `comptime for` con su conteo de iteraciones y las operaciones que produjeron sus iteraciones desenrolladas. También lista las llamadas que la evaluación comptime hizo al intérprete, sumadas por función y por call site, con sus cache hits y el CPU gastado interpretando. El report tiene una parte por pipeline que elaboró: host y cada target acelerador.

### Parser (1.3)

```bash
mojo build --parser-stats app.mojo           # oculto
```

Reporta el tiempo que el parser gasta resolviendo cada declaración. El tiempo de cada declaración excluye las resoluciones que causó, así que los tiempos suman el tiempo total de parse.

### Salida JSON y a fichero (1.1/1.3)

```bash
mojo build --mlir-timing --timing-json app.mojo          # JSON a stderr
mojo build --mlir-timing --timing-file=timing.txt app.mojo  # a fichero
```

- `--timing-json` y `--timing-file` son independientes: los reports de texto pueden ir a un fichero y el JSON a stderr.
- **1.3:** `--timing-json` también emite `--elaboration-stats` bajo una clave `elaboration`. `--timing-file` escribe la elaboración a fichero igual que los timings.
- El JSON es un objeto por comando: `{ "mlir": {...}, "llvm": {...}, "elaboration": {...} }` según lo que el comando pidió. Un comando que pide JSON sin timing escribe `{}`.

### Límite de anidamiento (1.3)

Expresiones profundamente anidadas (miles de paréntesis o una suma generada con miles de términos) ya no crashean el compilador o el LSP con stack overflow. El compilador reporta un error a partir de **1000 niveles** de anidamiento; `--max-expr-nesting-depth` cambia el límite.

### Velocidad de compilación (1.2/1.3) — referencia

Si el perfilado de compilación muestra que el problema es estructural:

- **1.2:** el compilador usa **jemalloc** como allocator en Linux; compilar kernels GPU grandes es ~10-13% más rápido. `nn` compila en ~61 s (antes ~98 s).
- **1.3:** compilación de seis modelos MAX 1.75x-7.34x más rápida en 128 vCPU; Kimi K2.5 de 461.2 s a 62.8 s. `mojo precompile` de stdlib ~1.21x. Compilación de `@inline(.always)` con cadenas de alias comptime ya no es exponencial. Lowering de llamadas directas y list literals ya no es cuadrático. Uniones grandes (Optional anidados) compilan mucho más rápido.

## `mojo run` y flags de soporte (1.3)

`mojo run` ahora maneja `--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators`. `mojo debug` reenvía `--target-cpu` y `--target-accelerator` al programa. `mojo precompile` honra `--warn-on-unstable-apis`. Útiles si perfilas en una CPU/GPU diferente a la del host.

## Anti-patrones

- **No uses `mojo build --debug`**: no existe; usa `-g1`.
- **No importes `max.profiler` para `Range` en Mojo**: el paquete Mojo es `profiling_range`.
- **No uses `max.profiler.cpu` desde Mojo puro**: es API de Python.
- **No uses `collector.collect()`**: la API es context manager + `get_stats()`.
- **No midas sin `keep()`/`black_box()`**: el código medido puede optimizarse fuera.
- **No perfiles un build sin optimizar** ni uno con `-g2` si el overhead importa: usa `-g1` con `-O3`.
- **No optimices sin medir antes.**
- **No uses un microbenchmark como sustituto del workload real**: perfila con la carga de producción.
- **No uses `QuickBench.run(x, y, z)`** (overloads de 0-10 args, 1.3): pasa un closure sin argumentos y captura las entradas.
- **No uses `bench_function[fn]()`** (forma comptime, eliminada en 1.2): pasa el closure como argumento.
- **No uses `@parameter`, `@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`** (eliminados en 1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- **No uses `fn`, `alias`, `let`, `@parameter if/for`** (eliminados en 1.1): `def`, `comptime`, `var`, `comptime if/for`.
- **No uses `--mlir-timing` con `--num-threads > 1` esperando un timing paralelo**: `--llvm-timing` lo fija a 1 thread; el report mide el trabajo de LLVM, no el coste real del build paralelo.
- **No esperes timings con la caché caliente**: los passes servidos de caché no se ejecutan; apunta `MODULAR_CACHE_DIR` a un directorio vacío.
- **No uses `--elaboration-stats` o `--parser-stats` sin `--help-hidden`**: están ocultos.
- **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`** (eliminados en 1.3): `unsafe_offset`, `unsafe_load`/`unsafe_store`.
- **No uses `UnsafePointer`** (eliminado en 1.3): `Pointer`.
- **No uses `Optional.Some`/`.None`** (eliminado en 1.3, sin alias): `.some`/`.none`.
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `String.capacity()`/`reserve()`** (eliminado en 1.3): `capacity_bytes()`/`reserve_bytes()`.
- **No uses `String.isspace()`** (renombrado en 1.2): `is_ascii_whitespace()`.
- **No uses `std.hashlib`** (renombrado en 1.2): `std.hash`.
- **No uses `std.builtin.simd`** (renombrado en 1.2): `std.simd`.
- **No uses `std.gpu`** (privado desde 1.1): `max.gpu`.
- **No uses `has_*_gpu_accelerator()`** (eliminado en 1.2): `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()`.
- **No uses `Atomic[DType.int64]`** (eliminado en 1.1): `Atomic[Int64]`.
- **No uses `alloc[T](n)`** (eliminado en 1.3): `alloc(Layout[T](length=n))` o `List`.
- **No uses `Layout(count=)` / `Layout.count()`** (eliminado en 1.3): `length`.
- **No uses `p.free()` / `memmove()`** (eliminados en 1.3): `dealloc(allocation^)`, `unsafe_memmove()`.
- **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3): `Optional[Pointer]`.
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3): `Int.max`/`UInt8.min`/`Float32.max_finite`.
- **No uses `TypeList.of`/`reflect[T].field`** (1.3): `TypeList.Of`/`reflect[T].Field`.
- **No uses `ParameterList.size`** (1.3): `ParameterList.length`.
- **No uses `IsTriviallyCopyable[T]`** (1.3): `is_trivially_copyable[T]`.
- **No uses `__del__is_trivial` etc.** (eliminado en 1.3): `__unsafe_is_trivially_*`.
- **No uses `@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- **No uses `FileHandle` como `Defaultable` ni `close()` sin `^`** (1.3): `Optional[FileHandle]`, `f^.close()`.
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3): `BorrowedFileDescriptor`.
- **No uses `IOError` sin `kind()`** si necesitas clasificar (1.3): `e.kind()` con `match` y `case _` (enum abierto).
- **No uses `EnumLike` desde el prelude** (1.3): `from std.builtin._enum import EnumLike`.
- **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import** (1.3): `from std.memory import ...`.
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3): `StringSpan`.
- **No uses `ImmutAnyOrigin`** (1.3): `ImmAnyOrigin`.
- **No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3): `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin` (los antiguos siguen).
- **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3): `Optional[Pointer[T, origin]]`.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3).
- **No uses `()` como tipo de tuple vacío** (1.2): `Tuple[]`.
- **No uses `if var x := ...`** (roto en 1.2): declarar `var` antes.
- **No uses `async`/`await` en producción** (warning en 1.2+): `__async`/`__await` (también inestables).
- **No uses `PropTest().test[properties](strategy)`** (1.3): `PropTest().test(strategy, properties)`.
- **No uses `take_while[pred](items)` / `drop_while[pred](items)` / `map[func](items)`** (1.3): `take_while(items, pred)` / `drop_while(items, pred)` / `map(items, func)`.
- **No uses `span.binary_search_by[comp]()`** (1.3): `span.binary_search_by(comp)`.
- **No uses `SIMD.cast()` cuando el rango importa** (1.3): `try_cast()` lanza `TryCastSIMDError`.
- **No uses `pow(base, exp)` para modular** (1.3): `pow(base, exp, mod)`.
- **No uses `**` con exponente entero asumiendo truncado a 32 bits** (1.3): no trunca; `Int ** -1` aborta en runtime.
- **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (1.3): `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
- **No uses `!=` con NaN esperando False** (1.3): devuelve True; `Bool(NaN)` es True.
- **No uses `s = "0" + s`** (error de aliasing en 1.3): variable temporal.
- **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3): `guard case .some(x) = opt`.
- **No uses `guard` con `else` que cae** (1.3): debe salir.
- **No uses `match` sin `case _` sobre `EnumLike` abierto o literales** (1.3: warning).
- **No retengas `Span`/puntero/referencia a un `List` a través de `append`** (interior origins, 1.3): error de compilación.
- **No uses `Index(m, n)`/`IndexList` donde una tupla basta** (idiomatic-mojo §5): `(m, n)`.
- **No uses `Int(block_idx.x)`** (idiomatic-mojo §3): ya es `Int`.
- **No uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10): literal `[1, 2, 3]`.
- **No uses `rebind` sin justificar** (idiomatic-mojo §7): elimina cada `rebind` que añadas.

## Reglas prácticas

1. **Usa `std.benchmark.run(fn)`** para microbenchmarks: warmup y lotes automáticos; `report.print(Unit.ms)`.
2. **Protege el código medido con `keep()` / `black_box()`**: sin eso, el compilador puede borrarlo.
3. **`QuickBench.run(lambda () {x} -> T: ...)`** (1.3) para benchmarks con entradas capturadas; ya no hay overloads de 0-10 args.
4. **Pasa closures como argumento** (1.2): `bench_function(fn)`, no `bench_function[fn]()`.
5. **`perf` / VTune con `-g1` y `-O3`**: line-tables sin coste de optimización; `-g2` añade overhead.
6. **No existe `mojo build --debug`**: `--debug-level` / `-g` / `-g1` / `-g2`.
7. **`profiling_range.Range`** (Mojo) para spans con nombre; nombre literal `StaticString`.
8. **`max.profiler.cpu`** (Python): `with CPUMetricsCollector(collect_pids_for_port(port)):` + `get_stats()`.
9. **Habilita el profiling de MAX** con `MODULAR_ENABLE_PROFILING=on` (o `detailed`); sin la variable los spans son no-ops.
10. **`--profile`** en `max generate` / `max benchmark` para perfilar modelos MAX.
11. **`--mlir-timing` / `--llvm-timing`** (1.1, ocultos) para ver dónde se va la compilación; `--mlir-timing-display=list` agrega por pass; `--llvm-timing` fija 1 thread.
12. **`--elaboration-stats`** (1.3, oculto) para ver qué `comptime for` / llamadas comptime hacen lenta la compilación.
13. **`--parser-stats`** (1.3, oculto) para ver qué declaraciones hacen lento el parser.
14. **`--timing-json` / `--timing-file`** (1.1/1.3) para salida JSON o a fichero; en 1.3 `--timing-json` incluye `elaboration`.
15. **Apunta `MODULAR_CACHE_DIR` a un directorio vacío** para perfiles de compilación con pipeline completo (caché caliente reporta poco).
16. **`--max-expr-nesting-depth`** (1.3) cambia el límite de 1000 niveles de anidamiento de expresiones.
17. **`--march` y `--mcpu`** (1.3) ahora sí fijan CPU/features para codegen; revisa que el benchmark no mida código para otra CPU.
18. **`mojo run` maneja `--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators`** (1.3).
19. **Al crashear, `mojo run` termina con la señal del programa** (1.3); en macOS el crash report se suprime por defecto (`MODULAR_DEBUG=macos-crash-report` para recuperarlo).
20. **`BlockingSpinLock` es más rápido sin contención** (1.3): los benchmarks con locks cambian respecto a 1.2.
21. **Compilación más rápida** (1.2/1.3): `jemalloc` en el compilador (1.2), 1.75x-7.34x en modelos MAX (1.3). Si el perfil muestra que el cuello es compilación, verifica la versión.
22. **`PropTest().test(strategy, properties)`** (1.3) en vez de `PropTest().test[properties](strategy)`.
23. **`take_while(items, pred)` / `drop_while(items, pred)` / `map(items, func)`** (1.3) en vez de las formas con parámetro comptime.
24. **`span.binary_search_by(cmp)`** (1.3) en vez de `span.binary_search_by[cmp]()`.
25. **No optimices sin medir antes**; perfila con la carga de producción, no solo con microbenchmarks.

## Notas de migración 1.2 → 1.3

| Cambio 1.3 | Impacto en profiling de CPU |
|------------|-----------------------------|
| `QuickBench.run()` toma un solo closure sin args | Reescribe `qb.run(x, y, z)` como `qb.run(lambda () {x, y, z} -> T: ...)` |
| `--elaboration-stats` (oculto) | Nuevo: perfila elaboración comptime; `--help-hidden` para verlo |
| `--parser-stats` (oculto) | Nuevo: perfila el parser por declaración |
| `--timing-json` incluye `elaboration` | El JSON ahora puede tener `mlir`, `llvm`, `elaboration` |
| `--max-expr-nesting-depth` | Cambia el límite de 1000 niveles de anidamiento |
| `--march` y `--mcpu` ahora sí fijan codegen | Los benchmarks con `--march` reflejan la CPU real |
| `mojo run` maneja `--print-*` | Útiles para perfilar en CPU/GPU distinta al host |
| `mojo debug` reenvía `--target-cpu`/`--target-accelerator` | Perfilado remoto más fácil |
| Señal del programa al crashear `mojo run` | `perf`/sanitizers ven la señal real |
| Crash reports de macOS suprimidos por defecto | `MODULAR_DEBUG=macos-crash-report` para recuperarlos |
| `BlockingSpinLock` más rápido sin contención | Benchmarks con locks cambian respecto a 1.2 |
| `jemalloc` en compilador (1.2) | Compilación de kernels GPU grandes ~10-13% más rápida |
| Compilación 1.75x-7.34x más rápida (1.3) | Kimi K2.5 de 461.2 s a 62.8 s; `mojo precompile` de stdlib ~1.21x |
| `@inline(.always)` con cadenas de alias comptime ya no es exponencial | Si tenías un cuello de compilación por esto, desaparece |
| Lowering de llamadas directas / list literals ya no es cuadrático | Compilación más lineal con tamaño |
| Uniones grandes (Optional anidados) compilan mucho más rápido | Menos coste de compilación con tipos `Optional` profundos |
| `PropTest().test(strategy, properties)` | Si perfilas property tests, forma nueva |
| `take_while`/`drop_while`/`map` toman closure | Si perfilas pipelines de iteradores, forma nueva |
| `span.binary_search_by(cmp)` | Si perfilas búsquedas, forma nueva |
| `std.benchmark.run` (base) sin cambios | El ejemplo `run(work)` sigue funcionando |
| `keep()` / `black_box()` sin cambios | Sigue siendo necesario para evitar dead-code elimination |
| `-g0`/`-g1`/`-g2` sin cambios | `-g1` sigue siendo el nivel recomendado para `perf` |
| `profiling_range.Range` sin cambios | Nombre literal `StaticString`; solo con profiler MAX activo |
| `max.profiler.cpu` sin cambios | Context manager + `get_stats()` |
| `MODULAR_ENABLE_PROFILING` sin cambios | `on` o `detailed` |
| `--profile` de `max generate`/`max benchmark` sin cambios | Sin cambios |
| `ptr[i]`, `p + i`, `p.load()`/`store()` eliminados | `unsafe_offset`, `unsafe_load`/`unsafe_store` |
| `UnsafePointer` eliminado | `Pointer` |
| `alloc[T](n)` eliminado | `alloc(Layout[T](length=n))` o `List` |
| `Layout.count` → `length` | `Layout[T](length=n)`, `len(layout)` |
| `p.free()`, `memmove()` eliminados | `dealloc(allocation^)`, `unsafe_memmove()` |
| `Optional.Some`/`.None` → `.some`/`.none` | Patrones actualizados |
| `s.find(x) == -1` roto | `in`, `not in`, o `if case .some(i) = s.find(x)` |
| `ord(text)` lanza | `raises` obligatorio; `Codepoint(text)` |
| `String(from_utf8=)` lanza `UTF8Error` | `raises` obligatorio |
| `String.capacity()`/`reserve()` → `capacity_bytes()`/`reserve_bytes()` | Renombres |
| `String.isspace()` → `is_ascii_whitespace()` (1.2) | Renombre |
| `std.hashlib` → `std.hash` (1.2) | Renombre |
| `std.builtin.simd` → `std.simd` (1.2) | Renombre |
| `std.gpu` privado (1.1) | `max.gpu` |
| `has_*_gpu_accelerator()` eliminado (1.2) | `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()` |
| `Atomic[DType.int64]` → `Atomic[Int64]` (1.1) | Renombre |
| `MaybeUninit` Copyable (no `ImplicitlyCopyable`) | `.copy()` explícito |
| `Pointer(unsafe_from_address=0)` aborta | `Optional[Pointer]` |
| `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite` | Renombres |
| `TypeList.of`/`reflect[T].field` → `Of`/`Field` | Renombres |
| `ParameterList.size` → `length` | Renombre |
| `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]` | Renombre |
| `__del__is_trivial` etc. → `__unsafe_is_trivially_*` | Renombres |
| `@explicit_destroy("msg")` deprecado | `not Deinitable else "msg"` o `Deinitable where cond else "msg"` |
| `FileHandle` no `Defaultable`, `close()` consume | `Optional[FileHandle]`, `f^.close()` |
| `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor` | `print(file=...)` acepta `FileHandle`/`FileDescriptor` |
| `IOError`/`IOErrorKind` | Errores de E/S con `kind()`; enum abierto (`case _`) |
| `EnumLike` fuera del prelude | `from std.builtin._enum import EnumLike` |
| `alloc`/`Layout`/`dealloc`/`OpaquePointer` fuera del prelude | `from std.memory import ...` |
| `StringSlice`/`ImmStringSpan`/`ImmStringSlice` → `StringSpan` | Renombres |
| `ImmutAnyOrigin` → `ImmAnyOrigin` | Renombre |
| `UntrackedOrigin` etc. → `UnsafeUntrackedOrigin` etc. | Renombres (antiguos siguen) |
| `OptionalPointer` etc. → `Optional[Pointer[...]]` | Renombres |
| `enum`/`union` keywords | No usar como identificadores |
| `()` como tipo → `Tuple[]` | Renombre |
| `if var x := ...` roto | Declarar `var` antes |
| `async`/`await` warning | `__async`/`__await` (inestables) |
| `SIMD.cast()` vs `try_cast()` | `try_cast()` lanza `TryCastSIMDError` |
| `pow(base, exp, mod)` | Disponible |
| `**` con exponente entero | No trunca; `Int ** -1` aborta |
| `divmod(x, 0.0)` | `(inf, nan)`/`(-inf, nan)`/`(nan, nan)` |
| `!=` con NaN | Devuelve True; `Bool(NaN)` es True |
| `s = "0" + s` | Error de aliasing; variable temporal |
| `ref i = opt.value(); opt = None` | Error; `guard case .some(x) = opt` |
| `guard` | Early exits con bindings en scope |
| `match` sin `case _` sobre `EnumLike` abierto | Warning |
| `Index(m, n)`/`IndexList` donde tupla basta | `(m, n)` |
| `Int(block_idx.x)` | Ya es `Int` |
| `List[Int](1, 2, 3)` | Literal `[1, 2, 3]` |
| `rebind` sin justificar | Eliminar |
| Legacy closures (`@__parameter`, etc.) | Lista de captura `{...}` y closure como valor |
| `@parameter if/for` eliminado | `comptime if/for` |
| `fn`/`alias`/`let` eliminados | `def`/`comptime`/`var` |
| `parallelize` con `raises` | Captura dentro del closure; `sync_parallelize` aborta |
| `parallelize_over_rows` con `Index` | Tupla `(4, 2)` |
| `Span[Byte, origin_of(list)]` | `Span[Byte, _]` o `type_of(Span(list))` |
```

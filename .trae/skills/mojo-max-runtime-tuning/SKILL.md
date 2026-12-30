---
name: mojo-max-runtime-tuning
description: Ajuste de rendimiento del runtime de MAX en Mojo 1.3.0 / MAX. Cubre M_newRuntimeConfig/M_setNumThreads para controlar hilos, TCMalloc NUMA, afinidad con MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS, profiling, límites del ThreadPoolWorkQueue, parallelism_level() de std.runtime, BlockingSpinLock más rápido (1.3), default_accelerator() en max.gpu.host (1.3), --march/--mcpu (1.3), y opciones de perfilado de compilación (--mlir-timing, --llvm-timing, --elaboration-stats, --parser-stats, --timing-json, --timing-file). No usa el API async eliminado en v1.1.0.
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
Este archivo se carga en la ventana de contexto de un agente como una capa de
corrección para el conocimiento preentrenado sobre el runtime de MAX.
Cada línea cuesta contexto. Al editar:
- Sé conciso. Usa tablas y código en línea antes que prosa cuando sea posible.
- Nunca dupliques información — si un concepto se muestra en un ejemplo de código, no
  lo expliques también en un párrafo.
- Incluye solo información que *difiera* de lo que generaría un modelo
  preentrenado. No documentes cosas que los modelos ya hacen bien.
- Prefiere un bloque de código consolidado antes que varios pequeños.
- Mantén los pares INCORRECTO/CORRECTO breves — lo justo para reconocer el patrón de la corrección.
- Si añades una nueva sección, pregúntate: "¿Se equivocaría un modelo en esto?" Si no, omítelo.
Estos mismos principios se aplican a cualquier archivo al que haga referencia esta habilidad.
-->

> **⚠️ ANTES DE ESCRIBIR CÓDIGO: CAMBIOS DE v1.0.0 → v1.3.0 QUE AFECTAN AL RUNTIME**
>
> - **v1.1.0**: se eliminó el **API público de tareas asíncronas** (`create_task`, `Task`, `TaskGroup`). Los primitivos que respaldan el runtime viven en el módulo privado `_asyncrt`, sin estabilidad. `std.runtime.asyncrt` es privado; `initialize_runtime()` y `parallelism_level()` se movieron a `std.runtime`.
> - **v1.1.0**: `fn` y `alias` desaparecieron; usa `def` y `comptime`. Los closures son unificados (argumentos de runtime). `Atomic[DType.int64]` → `Atomic[Int64]` (1.1).
> - **v1.2.0**: `async`/`await` se renombraron a **`__async`/`__await`**; no los uses para tuning.
> - **v1.3.0**: `BlockingSpinLock` es más rápido sin contención (adquirir el lock ya no asigna memoria y usa ordenaciones de memoria atómicas más débiles). Las **legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`) están **eliminadas**: el callback de `parallelize` usa lista de captura `{...}` y se pasa como valor. `std.sys.default_accelerator()` eliminado → `from max.gpu.host import default_accelerator`. `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()` eliminados. `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`, `Layout.count` eliminados. `--march` y `--mcpu` ahora sí fijan codegen. `mojo run` termina con la señal del programa al crashear. Compilación de seis modelos MAX 1.75x-7.34x más rápida; Kimi K2.5 de 461.2 s a 62.8 s.
>
> **Regla**: para ajustar el runtime de MAX, usa la **API C oficial** (`M_newRuntimeConfig`, `M_setNumThreads`) y las variables de entorno documentadas. Para consultar el número de workers desde Mojo, usa `parallelism_level()` de `std.runtime`. No intentes configurar hilos mediante APIs de Mojo que ya no son públicas.

El runtime de MAX organiza los recursos de CPU (hilos, memoria, afinidad NUMA) a través de `CPUDevice` y `ThreadPoolWorkQueue`. El ajuste consiste en controlar **cuántos hilos** se crean, **cómo se asignan** a los cores y **qué allocator** se usa. La API C de MAX expone un subconjunto estable de estas opciones.

## Configuración del número de hilos (API C)

La forma oficial de controlar el paralelismo es `M_RuntimeConfig` + `M_setNumThreads`.

```c
#include "max/c/context.h"

M_Status *status = M_newStatus();
M_RuntimeConfig *config = M_newRuntimeConfig();
// 0 = número de procesadores físicos en el primer socket (por defecto)
M_setNumThreads(config, 8);
M_RuntimeContext *context = M_newRuntimeContext(config, status);

// … usar el contexto …

M_freeRuntimeContext(context);
M_freeRuntimeConfig(config);
M_freeStatus(status);
```

| Aspecto | Detalle |
|---------|---------|
| **Valor por defecto** | `0`, interpretado como «número de procesadores físicos en el primer socket» |
| **Función de ajuste** | `M_setNumThreads(config, n)` |
| **Alcance** | Afecta al `ThreadPoolWorkQueue` del `CPUDevice` asociado al contexto |
| **Ciclo de vida** | Debes llamar a `M_freeRuntimeConfig()` cuando ya no lo necesites |

**INCORRECTO**: asumir que `numThreads=0` significa «todos los cores lógicos de la máquina». En sistemas multi-socket, el valor por defecto se limita al primer socket.
**CORRECTO**: si necesitas usar todos los sockets, pasa explícitamente el número total de cores físicos, o gestiona la afinidad con `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS`.

## Consultar el paralelismo desde Mojo

`std.runtime` expone `parallelism_level()`, que devuelve el número de **worker threads** disponibles en el runtime. Es útil para dimensionar `parallelize()` o para verificar que el tuning surtió efecto:

```mojo
from std.runtime import parallelism_level

def main() raises:
    var workers = parallelism_level()
    print("workers disponibles:", workers)
```

| Función | Módulo | Retorno | Notas |
|---------|--------|---------|-------|
| `parallelism_level()` | `std.runtime` | `Int` | Número de worker threads del runtime (1.1+) |
| `initialize_runtime()` | `std.runtime` | — | Solo necesario en bibliotecas compartidas sin `main()`; con `main()` el runtime se inicializa solo (1.1+) |

**1.1+ (breaking):** `std.runtime.asyncrt` es privado; `initialize_runtime()` y `parallelism_level()` se movieron a `std.runtime`. Si tu código hacía `from std.runtime.asyncrt import ...`, falla en 1.1+.

**1.3:** `BlockingSpinLock` (usado por el runtime para secciones críticas) es más rápido sin contención: adquirir el lock ya no asigna memoria y usa ordenaciones de memoria atómicas más débiles. API sin cambios.

## Afinidad y mapeo GPU→CPU

`MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS` permite especificar explícitamente qué cores de CPU se asignan a las tareas de un dispositivo (por ejemplo, una GPU). La implementación delega en `DeviceAffinity.cpp`, que también soporta **mapeo inferido por NUMA** y **round-robin** como fallback.

| Variable | Efecto |
|----------|--------|
| `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS` | Lista de IDs de CPU para tareas de dispositivo; sobrescribe la inferencia NUMA |
| `MODULAR_ENABLE_AFFINITY` | Habilita/deshabilita la afinidad de hilos a cores (si está disponible en el build) |

**Patrón práctico**: en sistemas con GPU y múltiples sockets, fija las tareas de la GPU al socket que tiene el bus PCIe más cercano mediante `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS`. Sin esta variable, el runtime infiere el mapeo por NUMA, lo que puede no ser óptimo en topologías irregulares.

**1.3 (vendor del target por defecto):** `default_accelerator()` se movió de `std.sys` a `max.gpu.host`:

```mojo
from max.gpu.host import default_accelerator

def main() raises:
    if default_accelerator().is_nvidia_gpu():
        print("NVIDIA GPU detectada")
    elif default_accelerator().is_amd_gpu():
        print("AMD GPU detectada")
    elif default_accelerator().is_apple_gpu():
        print("Apple GPU detectada")
```

`std.sys.default_accelerator()` está **eliminado** (1.3). `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()` también eliminados (1.3). `has_*_gpu_accelerator()` fue eliminado en 1.2 (ver `mojo-gpu-fundamentals`).

## Allocator: TCMalloc NUMA y límites

El runtime usa por defecto **TCMalloc consciente de NUMA** para las asignaciones internas (`TCMallocGlobals`). TCMalloc usa como máximo dos particiones y mapea nodos NUMA alternativamente a particiones (`N % 2`).

| `AllocatorType` (C++) | Uso | Notas |
|-----------------------|-----|-------|
| `kTCMalloc` | **Por defecto**; NUMA-aware | Adecuado para cargas de inferencia |
| `kMalloc` | Fallback estándar | Sin optimizaciones NUMA |
| `kLeakChecker` | Diagnóstico de fugas | No usar en producción |

**Regla**: TCMalloc está pensado para **buffers grandes** (tensores, activaciones). No lo uses para asignaciones pequeñas de grano fino; la indirección de vtable lo hace inadecuado.

**1.3 (allocator en el compilador):** el compilador de Mojo usa **jemalloc** en Linux (1.2+); compilar kernels GPU grandes es ~10-13% más rápido. No afecta al runtime de MAX en ejecución, pero sí al tiempo de compilación de modelos MAX.

## Límites del pool y tamaño de pila

| Parámetro | Valor por defecto | Cómo cambiarlo |
|-----------|-------------------|----------------|
| `kMaxWorkers` | **1024** hilos | No configurable desde la API pública; límite duro del `ThreadPoolWorkQueue` |
| Stack por worker | **8 MiB** | Variable de entorno `runtime.worker_stack_size_mb` |
| Slots por lista de tareas | **1024** | No configurable; límite interno (`kTaskListSlotsPerThread`) |
| Estados de shutdown | `kReady`, `kShuttingDown`, `kShutdown` | — |

Si una aplicación supera los 1024 workers solicitados, el runtime no creará más hilos; el exceso de trabajo se encola en la `overflowTaskList` (protegida por mutex) y se procesa cuando hay capacidad.

## Profiling y diagnóstico

| Variable / Opción | Efecto |
|-------------------|--------|
| `MODULAR_ASYNCRT_MAX_PROFILING_LEVEL` | Bitmask octal por categoría (AsyncRT, Mem, Mojo, Compiler). 0 = sin profiling |
| `--time-profile` | Activa profiling de tiempo; requiere que el build tenga `MODULAR_ASYNCRT_MAX_PROFILING_LEVEL > 0` |
| `MODULAR_ALLOC_LOGGING` | Logging de asignaciones (requiere build con `--//AsyncRT:alloc_logging=true`) |
| `MODULAR_ENABLE_PROFILING=on` (o `detailed`) | Marcadores en el runtime para spans Kineto |
| `max generate --profile` / `max benchmark --profile` | Captura de perfil de un modelo MAX |

### Perfilado de compilación (1.1/1.3)

Si el cuello está en **compilar** (no en ejecutar), Mojo tiene flags (todos ocultos; `--help-hidden` para verlos):

```bash
mojo build --mlir-timing app.mojo            # cada pass/análisis de MLIR (tree por defecto)
mojo build --mlir-timing --mlir-timing-display=list app.mojo  # agregado por pass
mojo build --llvm-timing app.mojo            # cada pass de LLVM; fija 1 thread
mojo build --elaboration-stats app.mojo      # 1.3: comptime for, llamadas al intérprete
mojo build --parser-stats app.mojo           # 1.3: tiempo del parser por declaración
mojo build --mlir-timing --timing-json app.mojo            # JSON a stderr (1.1+; 1.3 incluye elaboration)
mojo build --mlir-timing --timing-file=timing.txt app.mojo # a fichero
```

- `--llvm-timing` fija el compile a 1 thread (timers globales de LLVM no thread-safe); mide trabajo de LLVM, no coste real del build paralelo.
- Passes servidos de la caché **no se ejecutan**: apunta `MODULAR_CACHE_DIR` a un directorio vacío para perfiles de pipeline completo.
- `--max-expr-nesting-depth=<N>` (1.3) cambia el límite de 1000 niveles de anidamiento de expresiones (antes stack overflow).

### Flags de compilación que afectan al rendimiento (1.3)

| Flag | Efecto |
|------|--------|
| `--march=<cpu>` / `--mcpu=<cpu>` | Ahora **sí** fijan CPU y features para codegen (1.3; antes se ignoraban). Revisa que el binario mida la CPU real |
| `--print-effective-target` | `mojo run` lo maneja (1.3) |
| `--print-supported-targets` / `--print-supported-cpus` / `--print-supported-accelerators` | `mojo run` los maneja (1.3) |
| `--sanitize thread` | No aborta antes de `main()` (1.3); TSan sin falsas carreras del runtime |

`mojo debug` reenvía `--target-cpu` y `--target-accelerator` al programa (1.3). Útil para perfilar en una CPU/GPU distinta a la del host.

### Velocidad de compilación (1.2/1.3) — referencia

- **1.2**: `jemalloc` en el compilador (Linux); `nn` compila en ~61 s (antes ~98 s).
- **1.3**: compilación de seis modelos MAX 1.75x-7.34x más rápida en 128 vCPU; Kimi K2.5 de 461.2 s a 62.8 s. `mojo precompile` de stdlib ~1.21x con output idéntico. Compilación de `@inline(.always)` con cadenas de alias comptime ya no es exponencial. Lowering de llamadas directas y list literals ya no es cuadrático. Uniones grandes (Optional anidados) compilan mucho más rápido.

Si el perfilado de compilación muestra que el cuello es estructural, verifica la versión antes de optimizar el código fuente.

## Benchmarking con el runtime de MAX

Si mides el efecto del tuning (hilos, afinidad, allocator), usa `std.benchmark` para microbenchmarks y `parallelism_level()` para verificar el número de workers efectivo:

```mojo
from std.benchmark import run, Unit
from std.benchmark.compiler import keep
from std.runtime import parallelism_level

def work():
    var x = 0
    for i in range(1_000_000):
        x += i
    keep(x)

def main():
    print("workers:", parallelism_level())
    var report = run(work)
    report.print(Unit.ms)
```

**1.3 (unified closures):** las formas comptime `bench_function[fn]()` (parámetro) se eliminaron en 1.2; `Bench.bench_function`, `Bencher.iter_preproc`, `Bencher.iter_custom` y `Bench.bench_with_input` toman su closure como **argumento runtime**. `QuickBench.run()` (1.3) toma **un solo closure sin argumentos** en lugar de sus 11 overloads de 0-10 args:

```mojo
var x = 3.5
qb.run(lambda () {x} -> Float32: exp(x), bench_id=BenchId("exp"))
```

**1.3 (BlockingSpinLock):** los benchmarks que usan locks cambian respecto a 1.2: `BlockingSpinLock` es más rápido sin contención (no asigna memoria al adquirir; ordenaciones de memoria atómicas más débiles). Si comparas perfiles entre versiones con locks, tenlo en cuenta.

## Anti-patrones

- **No uses `async`/`await` para tuning**: son `__async`/`__await` e inestables; el tuning se hace con la API C y variables de entorno.
- **No configures hilos con APIs de Mojo eliminadas**: el API público de async (`create_task`, `TaskGroup`) se retiró en v1.1.0; usa `M_setNumThreads`.
- **No uses `std.sys.default_accelerator()`** (eliminado en 1.3): `from max.gpu.host import default_accelerator`.
- **No uses `CompilationTarget.default_accelerator()`, `.from()`, `.from_gpu_arch()`** (eliminados en 1.3).
- **No uses `has_*_gpu_accelerator()`** (eliminado en 1.2): `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()`.
- **No importes `std.gpu`** (privado desde 1.1): `max.gpu`.
- **No importes `std.runtime.asyncrt`** (privado desde 1.1): `initialize_runtime()` y `parallelism_level()` están en `std.runtime`.
- **No asumas que `numThreads=0` usa toda la máquina**: se limita al primer socket; sé explícito en sistemas multi-socket.
- **No uses TCMalloc para objetos pequeños**: solo buffers grandes.
- **No superes `kMaxWorkers=1024`**: el trabajo extra va a la cola de overflow y puede degradar la latencia.
- **No fijes `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS` sin conocer la topología NUMA**: un mapeo incorrecto puede empeorar el rendimiento más que el round-robin por defecto.
- **No uses `parallelism_level()` de `std.runtime` para configurar hilos**: solo lo consulta; la configuración se hace con `M_setNumThreads` o variables de entorno.
- **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminadas en 1.3): lista de captura `{imm}`/`{var x}`/`{mut x}` y closure como valor.
- **No uses `fn`, `alias`, `let`, `@parameter if/for`** (eliminados en 1.1): `def`, `comptime`, `var`, `comptime if/for`.
- **No uses `Atomic[DType.int64]`**: `Atomic[Int64]` (1.1).
- **No uses `Atomic[Int64]` como `Atomic[DType.int64]`**; igual para otros dtypes: `Atomic[Float32]`, etc.
- **No uses `ptr[i]`, `p + i`, `p += i`** (eliminados en 1.3): `unsafe_offset(i)[]`, `unsafe_offset(i)`.
- **No uses `p.load()`/`p.store(v)`** (eliminados en 1.3): `unsafe_load()`/`unsafe_store(v)`.
- **No uses `p.init_pointee_move(v)`/`init_pointee_copy(v)`** (eliminados en 1.3): `unsafe_write(v)`/`unsafe_write(copy=v)`.
- **No uses `p.free()`, `memmove()`, `UnsafePointer`** (eliminados en 1.3): `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
- **No uses `alloc[T](n)`** (eliminado en 1.3): `alloc(Layout[T](length=n))` o `List`.
- **No uses `Layout(count=)` / `Layout.count()`** (eliminado en 1.3): `length`.
- **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3): `Optional[Pointer]`.
- **No uses `Optional.Some`/`.None`** (eliminado en 1.3, sin alias): `.some`/`.none`.
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `ord(text)` sin `raises`** (lanza en 1.3); `String(from_utf8=)` sin `raises` (lanza `UTF8Error` en 1.3).
- **No uses `String.capacity()`/`reserve()`** (eliminado en 1.3): `capacity_bytes()`/`reserve_bytes()`.
- **No uses `String.isspace()`** (renombrado en 1.2): `is_ascii_whitespace()`.
- **No uses `std.hashlib`** (renombrado en 1.2): `std.hash`.
- **No uses `std.builtin.simd`** (renombrado en 1.2): `std.simd`.
- **No uses `FileHandle` como `Defaultable` ni `f.close()` sin `^`** (1.3): `Optional[FileHandle]`, `f^.close()`.
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3): `BorrowedFileDescriptor`.
- **No uses `IOError` sin `kind()`** si necesitas clasificar (1.3): `e.kind()` con `match` y `case _` (enum abierto).
- **No uses `EnumLike` desde el prelude** (1.3): `from std.builtin._enum import EnumLike`.
- **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import** (1.3): `from std.memory import ...`.
- **No uses `StringSlice`/`ImmStringSpan`/`ImmStringSlice`** (1.3): `StringSpan`.
- **No uses `ImmutAnyOrigin`** (1.3): `ImmAnyOrigin`.
- **No uses `UntrackedOrigin`/`ImmUntrackedOrigin`/`MutUntrackedOrigin`** (1.3): `UnsafeUntrackedOrigin`/`ImmUnsafeUntrackedOrigin`/`MutUnsafeUntrackedOrigin` (los antiguos siguen).
- **No uses `OptionalPointer`/`OptionalMutPointer`/`OptionalImmPointer`** (1.3): `Optional[Pointer[T, origin]]`.
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3): `Int.max`/`UInt8.min`/`Float32.max_finite`.
- **No uses `TypeList.of`/`reflect[T].field`** (1.3): `TypeList.Of`/`reflect[T].Field`.
- **No uses `ParameterList.size`** (1.3): `ParameterList.length`.
- **No uses `IsTriviallyCopyable[T]`** (1.3): `is_trivially_copyable[T]`.
- **No uses `__del__is_trivial` etc.** (eliminado en 1.3): `__unsafe_is_trivially_*`.
- **No uses `@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3).
- **No uses `()` como tipo de tuple vacío** (1.2): `Tuple[]`.
- **No uses `if var x := ...`** (roto en 1.2): declara `var` antes.
- **No uses `SIMD.cast()` cuando el rango importa** (1.3): `try_cast()` lanza `TryCastSIMDError`.
- **No uses `pow(base, exp)` para modular** (1.3): `pow(base, exp, mod)`.
- **No uses `**` con exponente entero asumiendo truncado a 32 bits** (1.3): no trunca; `Int ** -1` aborta en runtime.
- **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (1.3): `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
- **No uses `!=` con NaN esperando False** (1.3): devuelve True; `Bool(NaN)` es True.
- **No uses `s = "0" + s`** (error de aliasing en 1.3): variable temporal.
- **No retengas `Span`/puntero/referencia a un `List` a través de `append`** (interior origins, 1.3): error de compilación.
- **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3): `guard case .some(x) = opt`.
- **No uses `guard` con `else` que cae** (1.3): debe salir.
- **No uses `match` sin `case _` sobre `EnumLike` abierto o literales** (1.3: warning).
- **No uses `Index(m, n)`/`IndexList` donde una tupla basta** (idiomatic-mojo §5): `(m, n)`.
- **No uses `Int(block_idx.x)`** (idiomatic-mojo §3): ya es `Int`.
- **No uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10): literal `[1, 2, 3]`.
- **No uses `rebind` sin justificar** (idiomatic-mojo §7): elimina cada `rebind` que añadas.
- **No uses `parallelize` con closures `raises`**: captura dentro del closure; `sync_parallelize` aborta si el closure lanza (1.2).
- **No uses `parallelize_over_rows` con `Index(4, 2)`**: tupla `(4, 2)` (1.3).
- **No uses `Span[Byte, origin_of(list)]`**: `Span[Byte, _]` o `type_of(Span(list))` (1.3).
- **No uses `@parameter if/for`, `fn`, `alias`, `let`** (eliminados en 1.1): `comptime if/for`, `def`, `comptime`, `var`.
- **No uses `--mlir-timing` con `--num-threads > 1` esperando un timing paralelo**: `--llvm-timing` lo fija a 1 thread.
- **No esperes timings con la caché caliente**: apunta `MODULAR_CACHE_DIR` a un directorio vacío.
- **No uses `--elaboration-stats` o `--parser-stats` sin `--help-hidden`**: están ocultos.

## Reglas prácticas

1. **Empieza con `numThreads=0`** (primer socket) y mide; si la carga escala a más sockets, pasa el número total de cores físicos.
2. **En sistemas con GPU, fija `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS`** al socket más cercano a la GPU.
3. **Usa `runtime.worker_stack_size_mb` solo si las tareas necesitan más de 8 MiB**; stacks más grandes consumen memoria y pueden reducir el número de workers efectivos.
4. **Activa profiling solo en builds de diagnóstico**: `MODULAR_ASYNCRT_MAX_PROFILING_LEVEL=0` en producción para minimizar el overhead.
5. **Verifica el número de workers con `parallelism_level()`** de `std.runtime` (1.1+); si no coincide con lo esperado, revisa `M_setNumThreads` y `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS`.
6. **No intentes cambiar `kMaxWorkers` ni `kTaskListSlotsPerThread`**: son límites de compilación del runtime C++.
7. **`BlockingSpinLock` es más rápido sin contención** (1.3): si comparas perfiles entre 1.2 y 1.3 con locks, tenlo en cuenta.
8. **`default_accelerator()` está en `max.gpu.host`** (1.3); `std.sys.default_accelerator()` eliminado. `has_*_gpu_accelerator()` eliminado en 1.2. `CompilationTarget.is_*_gpu()` (1.2) sigue funcionando.
9. **`--march` y `--mcpu` ahora sí fijan codegen** (1.3): revisa que los benchmarks con esos flags midan la CPU real.
10. **`mojo run` termina con la señal del programa al crashear** (1.3): útil para `perf`/sanitizers y scripts de CI.
11. **`--sanitize thread` no aborta antes de `main()`** (1.3): TSan sin falsas carreras del runtime.
12. **Perfilado de compilación** (1.1/1.3): `--mlir-timing`, `--llvm-timing` (1.1, ocultos); `--elaboration-stats`, `--parser-stats` (1.3, ocultos); `--timing-json`, `--timing-file` (1.1/1.3; 1.3 incluye `elaboration`); `--max-expr-nesting-depth` (1.3); `--help-hidden` para verlos.
13. **Apunta `MODULAR_CACHE_DIR` a un directorio vacío** para perfiles de compilación con pipeline completo (caché caliente reporta poco).
14. **`--llvm-timing` fija 1 thread**: mide trabajo de LLVM, no coste real del build paralelo.
15. **Compilación más rápida** (1.2/1.3): `jemalloc` en el compilador (1.2); 1.75x-7.34x en modelos MAX (1.3); `mojo precompile` de stdlib ~1.21x.
16. **`mojo run` maneja `--print-effective-target`, `--print-supported-targets`, `--print-supported-cpus`, `--print-supported-accelerators`** (1.3). `mojo debug` reenvía `--target-cpu`/`--target-accelerator` (1.3).
17. **`QuickBench.run()`** (1.3): un closure sin argumentos, no los overloads de 0-10 args.
18. **Unified closures** (1.2/1.3): `bench_function(fn)`, no `bench_function[fn]()`; legacy closures eliminadas (1.3): lista de captura `{...}` y closure como valor.
19. **`Atomic[Int64]`** (no `Atomic[DType.int64]`) (1.1).
20. **Si usas `parallelize`** (ver `mojo-parallelize`): `from max.algorithm import parallelize`; closures con captura `{...}`; sin `raises`; `parallelize_over_rows` con tupla `(4, 2)` (1.3).
21. **`initialize_runtime()` desde `std.runtime`** (1.1+), no `std.runtime.asyncrt` (privado).
22. **`max.profiler.cpu` (Python)** para métricas de CPU por PID; `with CPUMetricsCollector(collect_pids_for_port(port)):` + `get_stats()`.
23. **`MODULAR_ENABLE_PROFILING=on`** (o `detailed`) para spans Kineto; `--profile` en `max generate`/`max benchmark`.
24. **`--march`/`--mcpu` y `--sanitize thread`** son las únicas flags de compilación que afectan al codegen de forma relevante para el runtime; el resto son de perfilado.
25. **No uses `ptr[i]`, `p + i`, `p.load()`/`store()`, `p.free()`, `memmove()`, `UnsafePointer`, `alloc[T](n)`** (eliminados en 1.3): `unsafe_offset`, `unsafe_load`/`unsafe_store`, `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`, `alloc(Layout[T](length=n))`.
26. **`MaybeUninit` es `Copyable` (no `ImplicitlyCopyable`)** (1.3): `.copy()` explícito; `Pointer(unsafe_from_address=0)` aborta → `Optional[Pointer]`.
27. **`Layout` usa `length`** (no `count`) (1.3); `alloc`/`Layout`/`dealloc` fuera del prelude: `from std.memory import ...`.
28. **`Optional.some`/`.none`** (1.3, sin alias); `find()`/`rfind()` → `Optional[Int]` (1.3); `s.find(x) == -1` roto silenciosamente.
29. **`ord(text)` y `String(from_utf8=)` lanzan** (1.3): `raises` obligatorio.
30. **`FileHandle` no `Defaultable`** (1.3): `Optional[FileHandle]`; `close()` consume (`f^.close()`); `stdin`/`stdout`/`stderr` → `BorrowedFileDescriptor`.
31. **`IOError`/`IOErrorKind`** (1.3): `e.kind()`; `IOErrorKind` es enum abierto (`case _`); múltiples `except` tipados + `except as e`.
32. **`EnumLike` fuera del prelude** (1.3): `from std.builtin._enum import EnumLike`; `enum`/`union` son keywords (1.3).
33. **`Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE` → `.max`/`.min`/`.max_finite`** (1.3); `AddressSpace.SHARED`/`Ordering.SEQUENTIAL` → `.shared`/`.sequential`; `TypeList.of`/`reflect[T].field` → `Of`/`Field`; `ParameterList.size` → `length`; `IsTriviallyCopyable[T]` → `is_trivially_copyable[T]`; `__del__is_trivial` etc. → `__unsafe_is_trivially_*`.
34. **`@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
35. **`SIMD.cast()` vs `try_cast()`** (1.3): `try_cast()` lanza `TryCastSIMDError`; `pow(base, exp, mod)` disponible; `**` con exponente entero no trunca; `Int ** -1` aborta; `divmod(x, 0.0)` → `(inf, nan)`; `!=` con NaN → True.
36. **`s = "0" + s` error de aliasing** (1.3): variable temporal; `ref i = opt.value(); opt = None` error → `guard case .some(x) = opt`.
37. **`guard`** (1.3) con `else` que no cae; `guard case .some(x) = opt` para bindear y salir; `comptime guard` para comptime.
38. **`match` sin `case _`** sobre `EnumLike` abierto o literales emite warning (1.3).
39. **`or_else` evalúa eager**: si el default es costoso o lanza, usa branch.
40. **`parallelize_over_rows` con tupla** `(4, 2)` (1.3); `Index(m, n)` donde una tupla basta → `(m, n)` (idiomatic-mojo §5).
41. **`Int(block_idx.x)` cast redundante** (idiomatic-mojo §3); `List[Int](1, 2, 3)` → `[1, 2, 3]` (idiomatic-mojo §10); `rebind` sin justificar → eliminar (idiomatic-mojo §7).
42. **Interior origins** (1.3): no retengas `Span`/puntero/referencia a un `List` a través de `append`; `Span[Byte, origin_of(list)]` → `Span[Byte, _]` o `type_of(Span(list))`.
43. **`ConvertibleToPython`** (1.3): constructor único; `ConversionToPythonErrorType` si la conversión lanza.
44. **`assert_raises` ampliado** (1.3): `[T]`, `error=...`, `check=...`.
45. **`__functions_in_module()`** fix de crash intermitente (1.3); `TestSuite.discover_tests()` puede usarlo.
46. **`get_function_name()`** (1.3): nombre original a través de tipos de función variádica `thin`.
47. **`abi(.c)` / `abi("C")`** (1.3) y `external_call()` en comptime con `--interpreter-libs` (hasta 6 args puntero/64-bit, retorno 64-bit o nada).
```
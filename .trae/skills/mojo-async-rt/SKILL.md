---
name: mojo-async-rt
description: Conocimiento de M::AsyncRT (runtime C++ privado de Mojo/MAX) para trabajo cooperativo no bloqueante. Cubre WorkQueue, AsyncValue, CPUDevice y el estado de inestabilidad del API público de async (eliminado en v1.1.0, renombrado a __async/__await en v1.2.0). Actualizado a Mojo 1.3.0. Úsala solo para código de bajo nivel o para entender los mecanismos internos que respaldan parallelize() y MAX.
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
Este archivo se carga en la ventana de contexto de un agente como una capa de
corrección para el conocimiento preentrenado sobre AsyncRT. Cada línea cuesta
contexto. Al editar:
- Sé conciso. Usa tablas y código en línea antes que prosa cuando sea posible.
- Nunca dupliques información — si un concepto se muestra en un ejemplo de código, no
  lo expliques también en un párrafo.
- Incluye solo información que *difiera* de lo que generaría un modelo
  preentrenado. No documentes cosas que los modelos ya hacen bien.
- Prefiere un bloque de código consolidado antes que varios pequeños.
- Mantén los pares INCORRECTO/CORRECTO breves — lo justo para reconocer el patrón de la corrección.
Estos mismos principios se aplican a cualquier archivo al que haga referencia esta habilidad.
-->

> **⚠️ ADVERTENCIA CRÍTICA DE ESTABILIDAD — LEER PRIMERO**

> **AsyncRT no es una API pública estable de programación asíncrona**. Es el runtime C++ que vive en `AsyncRT/` del repositorio `modular/modular` y que respalda internamente `parallelize()` y MAX.

> - **v1.1.0 (17 sep 2026)**: se eliminó el **API público de tareas asíncronas** (`create_task`, `create_raising_task`, `Task`, `RaisingTask`, `TaskGroup`, etc.) y `std.runtime.asyncrt` pasó a ser privado. `initialize_runtime()` y `parallelism_level()` se movieron a `std.runtime`.

> - **v1.2.0 (22 oct 2026)**: `async` y `await` fueron renombrados a **`__async`** y **`__await`** para marcar el soporte async como **inestable**. Las formas sin prefijo siguen funcionando pero emiten un warning con fix-it.

> - **v1.3.0 (17 dic 2026)**: sin cambios de API de async. Los tipos de async siguen privados; `__async`/`__await` siguen inestables. `BlockingSpinLock` es más rápido sin contención (adquirir el lock ya no asigna memoria y usa ordenaciones de memoria atómicas más débiles). Las legacy closures (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`) fueron eliminadas: el callback de un `WorkQueue` o de `parallelize` usa lista de captura `{...}` y se pasa como valor.

> - La documentación oficial de MAX lo dice explícitamente: el módulo `asyncrt` «provides Mojo access to the runtime that schedules and instruments kernels», pero **«Despite the asyncrt name, nothing here is an async programming interface: there is no coroutine, task-spawning, or future API»**.

> **Por tanto, NO escribas código de producción que dependa directamente de `runtime.asyncrt` ni de `_asyncrt`**. Usa `parallelize()` u otras abstracciones de alto nivel. Esta skill existe para entender los mecanismos internos, no para invocar el API directamente.

> **Regla operativa**: no escribas código de producción contra `runtime.asyncrt` ni `_asyncrt`. Esta skill existe para **entender los mecanismos internos** que hacen posible `parallelize()`, no para invocarlos directamente. Para paralelismo de CPU, usa `parallelize()` (ver skill `mojo-parallelize`).

M::AsyncRT es una tecnología de concurrencia de bajo nivel, de propósito general, basada en bibliotecas (*library-based design*), que proporciona abstracciones para lograr escalabilidad paralela. Se compone de dos capas:

| Capa | Contenido | Dependencias |
|------|-----------|--------------|
| `AsyncRT/Support` | Primitivas concurrentes sin dependencias: `RCRef<>`, `Chain`, `Semaphore`, `LockFreeRingBuffer`, `ConcurrentMPMCQueue`, `Location`, `Diagnostic` | Solo C++ estándar |
| `AsyncRT/Runtime` | Runtime con «opinión»: `WorkQueue`, `AsyncValue`, `Allocator`, `CPUDevice`, `Algorithms` | Support + TCMalloc |

El diseño asume trabajo **cooperativo** (no bloqueante) y se enfoca en el rendimiento evitando el bloqueo. A diferencia de Intel TBB o Apple GCD, **no hay un thread pool global implícito**; múltiples instancias de AsyncRT pueden coexistir en el mismo proceso.

## Superficie Mojo actual (v1.3.0)

El módulo `max.runtime.asyncrt` que expone Mojo es **deliberadamente mínimo** y no permite crear tareas ni futuros. Solo proporciona dos funciones:

| Función | Propósito | Import |
|---------|-----------|--------|
| `parallelism_level()` | Obtiene el nivel de paralelismo del `DeviceContext` (número de workers). | `std.runtime` (1.1+) |
| `task_id_for_device(device_id)` | Mapea un ID de dispositivo a un `desired_worker_id` de AsyncRT para afinidad de CPU; devuelve `-1` si no hay preferencia. | `max.runtime.asyncrt` |

> **NOTA**: `std.runtime.asyncrt` es **privado** desde 1.1.0; `initialize_runtime()` y `parallelism_level()` se movieron a `std.runtime`. En 1.3.0 no hay funciones nuevas; el módulo `async_value` sigue ofreciendo solo un **handle limitado** (`AnyAsyncValueRef`) al tipo `AsyncValue` de AsyncRT, no una API de creación de futuros.

El módulo `async_value` ofrece un **handle limitado** al tipo `AsyncValue` de AsyncRT, pero no una API de creación de futuros. Cualquier código que necesite paralelismo debe usar `parallelize()` (ver skill `mojo-parallelize`), que internamente se apoya en `TaskGroup` y `parallelism_level` del runtime.

### WorkQueue

`M::AsyncRT::WorkQueue` es una interfaz abstracta deliberadamente mínima para presentar trabajo y esperar a que un conjunto de `AsyncValue` se compute. Los work items **nunca deben bloquear**.

#### Interfaz (C++)

```cpp
virtual void addTask(WorkItem &&work, int taskId = kDefaultTaskId) = 0; // nunca ejecuta inmediatamente
virtual void addLocalTask(WorkItem &&workItem) = 0; // difiere a la cola local del hilo actual
virtual void await(ArrayRef<AnyAsyncValueRef> values) = 0; // puede dormir o donar el hilo
virtual size_t getParallelismLevel() const = 0;
virtual void shutdown() = 0; // obligatorio antes de destruir
```

`kDefaultTaskId = -1` indica que la tarea debe ir a la cola **Global**. Un `taskId >= 0` la enruta a la cola de afinidad del worker correspondiente; en la práctica, solo `async_parallelize` de Mojo genera `taskId` no negativos.

### Jerarquía de colas (implementación real)

La documentación oficial habla de **tres Work Types**: *local*, *affinity-bound* y *global*. La implementación de `ThreadPoolWorkQueue` mantiene **cuatro listas** para gestionar la prioridad y el backpressure:

| Lista | Sincronización | Uso | Prioridad |
|-------|----------------|-----|-----------|
| `localTaskList` | Por worker, sin sync | `addLocalTask()` (continuaciones cortas) | 1ª |
| `affinityTaskList` | Ring buffer lock-free por worker | `addTask` con `taskId >= 0` | 2ª |
| `taskList` | MPMC lock-free global | `taskId == kDefaultTaskId` | 3ª |
| `overflowTaskList` | Mutex | Cuando la cola global está llena; se vacía antes de dormir | 4ª |

Cada worker procesa en orden **local → affinity → global → overflow**.

### Tipos de hilo

| Tipo | `workerID` | Puede `await` | Se dona a sí mismo | Notas |
|------|------------|---------------|---------------------|-------|
| Worker | `0..N-1` | Sí | Sí | Hilo del pool |
| Main (`mainWillDonate=true`) | `0` | Sí | Sí | Creado como worker 0; **debe** llamar a `shutdown()` |
| Foreign | — | Sí | No | Puede `addTask`/`await` pero no dona su ejecución |

### Derivación del número de hilos (`numThreads=0`)

1. Sistemas con P-cores/E-cores → número de **P-cores**.
2. Afinidad habilitada → número de **cores físicos**.
3. Sin afinidad → número de **cores lógicos** (incluye hyperthreading).
4. En contenedores (cgroup) → se limita a `millicores / 1000`.

Variables de entorno relevantes: `MODULAR_ENABLE_AFFINITY`, `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS`, `runtime.worker_stack_size_mb`.

### Comportamiento en reposo (busy wait + semáforo)

Un worker sin tareas:

1. Hace **busy waiting con backoff exponencial** (por defecto `busyWaitTime = 1 ms`), comprobando nuevas tareas.
2. Vacía la `overflowTaskList`.
3. Se marca como suspendido en un `SuspendedThreadsBitvec` (un `uint64_t`; cada bit puede representar un grupo de workers para escalar más allá de 64 cores) y espera su semáforo per-worker.
4. `addTask` publica el semáforo correspondiente para despertarlo.

### Límites y configuración

| Parámetro | Valor |
|-----------|-------|
| `kMaxWorkers` | **1024** hilos |
| Stack por worker | **8 MiB** por defecto, configurable |
| `kTaskListSlotsPerThread` | **1024** ranuras por lista de tareas |
| Estados de shutdown | `kReady`, `kShuttingDown`, `kShutdown` |

Variables de entorno relevantes: `MODULAR_ENABLE_AFFINITY`, `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS`, `runtime.worker_stack_size_mb`.

### Semántica de `await` (importante)

`await` **no bloquea**: el hilo llamante (worker, main o foreign) se **dona** para ejecutar work items mientras espera. Sin embargo, el retorno de `await` **no garantiza que todo el trabajo disparado por los valores esperados haya alcanzado el reposo**. La única garantía de que todas las computaciones en vuelo han terminado la proporciona `shutdown()`.

### AsyncValue

`AsyncValue` proporciona valores computados asíncronamente **sin operación bloqueante `get()`**. Los consumidores encolan un closure que se ejecuta con `andThenSync` cuando el valor está listo (Continuation-Passing Style).

#### Estados

- **Unconstructed**: el valor se está preparando; los closures se encolan.
- **Unconstructed (con inline waiter)**: el primer closure se almacena en línea para ahorrar una allocation.
- **Value Available (`kAvailable`)**: valor listo; se notifican todos los closures.
- **Error (`kError`)**: la computación falló; se propaga `EncodedDiagnostic` con ubicación y mensaje.

#### Type-erasing y acceso

`AsyncValue` es type-erased. `AnyAsyncValueRef` es un handle owning y reference-counted a un `AsyncValue` de C++. Usa `get<T>()` / `emplace<T>()` para acceder al tipo subyacente. `AsyncValueRef<T>` es la vista fuertemente tipada.

> **En Mojo, `max.runtime.async_value.AnyAsyncValueRef` es el único tipo expuesto**; no hay una API para crear un `AsyncValue` desde Mojo. Se usa solo como storage handle para memoria de dispositivo.

#### Paso de continuación

```cpp
void printWhenReady(AnyAsyncValueRef input) {
  input.andThenSync([]() { printf("listo!"); });
}

// Forma con parámetro para reducir el capture list
void addToTableWhenReady(AsyncValueRef<int32_t> input,
                         RCRef<TableOfValues> tablePtr) {
  input.andThenSync([tablePtr = std::move(tablePtr)]
                (const AsyncValueRef<int32_t> &input) {
    tablePtr->addValue(input.get());
  });
}
```

### Valores indirectos

Cuando el tipo no se conoce hasta después de la computación, usa `AsyncValue::createIndirect` y resuélvelo con `resolveIndirect`. Añade un nivel de indirección.

### `Chain` y dependencias de control

`Chain` es un tipo marcador de **tamaño cero** que convierte dependencias de control (orden de efectos secundarios) en dependencias de datos. `parallelForEachNChain` devuelve `AsyncValueRef<Chain>`; los consumidores se encadenan con `andThenSync` para serializar fases posteriores.

### CPUDevice

`CPUDevice` es el «god object» de nivel superior que organiza el thread pool (`ThreadPoolWorkQueue`), el `Allocator` y las políticas de afinidad NUMA.

#### `CPUDeviceOptions`

| Campo | Valores | Notas |
|-------|---------|-------|
| `AllocatorType` | `kMalloc`, `kTCMalloc`, `kLeakChecker`, `kProfiler`, `kUseAfterFree` | Por defecto `kTCMalloc` |
| `WorkQueueType` | `kSingleThread`, `kThreadPool` | `kSingleThread` para contextos sin concurrencia |
| `numThreads` / `maxThreads` | 0 = derivar | Ver reglas de derivación |
| `mainWillDonate` | `true`/`false` | El hilo main se convierte en worker 0 |
| `profileFilename` | ruta | Para profiling |

#### Allocator

El heap se abstrae con `Allocator`, que proporciona `malloc`/`free` con alineación y un `size_hint` en `dealloc`. La implementación por defecto usa **TCMalloc consciente de NUMA**: TCMalloc usa como máximo dos particiones, mapeando nodos NUMA alternativamente a particiones (`N % 2`).

Beneficios: profundidad de rastreo y estadísticas de fugas, uso NUMA-aware, y **huge pages** para reducir fallos de TLB.

> **Regla crítica**: no uses `Allocator` para asignaciones pequeñas. La indirección de vtable lo hace inadecuado como allocator de grano fino (no lo metas en cada `std::string` o nodo de lista).

Logging opcional: `MODULAR_ALLOC_LOGGING` + nivel `DEBUG` + build con `--//AsyncRT:alloc_logging=true`.

#### Afinidad y acceso thread-local

`AsyncRT::Globals::getCurrentCPUDeviceInTLS()` devuelve el `CompactCPUDevicePtr` del `CPUDevice` actual mediante TLS. Es fundamental para la afinidad de tareas y evita pasar manualmente un puntero global de dispositivo. Cada `AsyncValue` recuerda qué `CPUDevice` lo creó; `asyncVal->getRuntime()` devuelve su `CompactCPUDevicePtr`.

Al habilitar afinidad (`MODULAR_ENABLE_AFFINITY`), cada worker llama a `setThreadAffinity(cpuID)` al arrancar y fija la política de memoria para asignar preferentemente en el nodo NUMA de ese core. `task_id_for_device` delega en `DeviceAffinity.cpp`, que maneja `MODULAR_RUNTIME_DEVICE_TASK_CPU_IDS`, el mapeo NUMA inferido GPU→CPU y el fallback round-robin.

### Relación con `parallelize`

`parallelize` es la **superficie pública y estable** que se asienta sobre AsyncRT. Cuando llamas a `parallelize(func, n)`, el runtime:

1. Crea `n` work items y los encola en el `ThreadPoolWorkQueue` (lista global o de afinidad según el caso).
2. Cada worker ejecuta `func(i)` en su `runItems` loop.
3. `parallelize` **bloquea** (o dona el hilo, si es `main`) hasta que todos los work items terminan.

> **No necesitas conocer los detalles de `ThreadPoolWorkQueue` para usar `parallelize`; esta sección existe solo para explicar **por qué** el runtime se comporta como lo hace (por ejemplo, por qué `parallelize` no debe contener bloqueos).**

> **Para producción en Mojo, usa siempre `parallelize()` en lugar de escribir código contra `runtime.asyncrt` directamente.**

### Anti-patrones

- **Nunca bloquees work items**: si necesitas un bloqueo, envía el trabajo fuera del `WorkQueue` (a un thread pool externo) y vuelve a encolar un callback al completar.
- **Evita `printf` dentro de work items**: puede bloquear si la salida está redirigida a archivo; usa `AsyncValue` para retrasar las salidas.
- **No uses `std::mutex` para secciones críticas grandes**: mantén las secciones pequeñas, usa proximidad NUMA o mempool.
- **No escribas código de producción contra `runtime.asyncrt` / `_asyncrt`**: el API no es estable; usa `parallelize()` u otras abstracciones de alto nivel.
- **No asumas que `await` implica reposo global**: solo `shutdown()` garantiza que todo el trabajo en vuelo ha terminado.
- **No asignes objetos pequeños a través de `Allocator`**: solo para buffers grandes (vectores, tensores).
- **No uses `async`/`await` sin prefijo `__async`/`__await` en producción**: son inestables y emiten warnings (1.2+).
- **No uses legacy closures** (`@__parameter`, `@__copy_capture`, `@__move_capture`, efecto `capturing`; eliminadas en 1.3): el callback de un `WorkQueue` o de `parallelize` usa lista de captura `{...}` y se pasa como valor runtime.
- **No uses `fn`, `alias`, `let`, `@parameter if/for`** (eliminados en 1.1): `def`, `comptime`, `var`, `comptime if/for`.
- **No uses `ptr[i]`, `p + i`, `p += i`, `p.load()`/`store()`** (eliminados en 1.3): `ptr.unsafe_offset(i)[]`, `p.unsafe_offset(i)`, `p.unsafe_load()`/`unsafe_store()`.
- **No uses `p.free()`, `memmove()`, `UnsafePointer`** (eliminados en 1.3): `dealloc(allocation^)`, `unsafe_memmove()`, `Pointer`.
- **No uses `alloc[T](n)`** (eliminado en 1.3): `alloc(Layout[T](length=n))` o `List`.
- **No uses `Layout(count=)` / `Layout.count()`** (eliminado en 1.3): `length`.
- **No uses `Atomic[DType.int64]`** (eliminado en 1.1): `Atomic[Int64]`.
- **No uses `String.capacity()`/`reserve()`** (eliminado en 1.3): `capacity_bytes()`/`reserve_bytes()`.
- **No uses `s.find(x) == -1`, `!= -1`, `>= 0`, `if s.find(x):`** (semántica rota en 1.3): `in`, `not in`, o `if case .some(i) = s.find(x)`.
- **No uses `Optional.Some`/`.None`** (eliminado en 1.3, sin alias): `.some`/`.none`.
- **No uses `Int.MAX`/`UInt8.MIN`/`Float32.MAX_FINITE`** (1.3): `Int.max`/`UInt8.min`/`Float32.max_finite`.
- **No uses `std.gpu`** (privado desde 1.1): `max.gpu`.
- **No uses `has_*_gpu_accelerator()`** (eliminado en 1.2): `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()`.
- **No uses `__del__is_trivial` etc.** (eliminado en 1.3): `__unsafe_is_trivially_*`.
- **No uses `@explicit_destroy("msg")`** (deprecado en 1.3): `not Deinitable else "msg"` o `Deinitable where cond else "msg"`.
- **No uses `MaybeUninit` como `ImplicitlyCopyable`** (1.3: `Copyable`, `.copy()`).
- **No uses `Pointer(unsafe_from_address=0)`** (aborta en 1.3): `Optional[Pointer]`.
- **No retengas `Span`/puntero/referencia a un `List` a través de `append`** (interior origins, 1.3): error de compilación.
- **No uses `enum`/`union` como identificadores** (keywords en 1.3).
- **No uses `()` como tipo de tuple vacío** (1.2): `Tuple[]`.
- **No uses `if var x := ...`** (roto en 1.2): declara `var` antes.
- **No uses `FileHandle` como `Defaultable` ni `close()` sin `^`** (1.3): `Optional[FileHandle]`, `f^.close()`.
- **No uses `stdin`/`stdout`/`stderr` como `RawFileDescriptor`** (1.3: `BorrowedFileDescriptor`).
- **No uses `IOError` sin `kind()`** si necesitas clasificar (1.3): `e.kind()` con `match` y `case _` (enum abierto).
- **No uses `EnumLike` desde el prelude** (1.3): `from std.builtin._enum import EnumLike`.
- **No uses `alloc`, `Layout`, `dealloc`, `OpaquePointer` sin import** (1.3): `from std.memory import ...`.
- **No uses `std.builtin.simd`** (eliminado en 1.2): `std.simd`.
- **No uses `std.hashlib`** (eliminado en 1.2): `std.hash`.
- **No uses `TypeList.of`, `reflect[T].field`, `AddressSpace.SHARED`, `Ordering.SEQUENTIAL`, `ParameterList.size`, `IsTriviallyCopyable[T]`** (1.3): `Of`, `Field`, `.shared`, `.sequential`, `length`, `is_trivially_copyable[T]`.
- **No uses `StringSlice`, `ImmStringSpan`, `ImmStringSlice`, `ImmutAnyOrigin`, `OptionalPointer` etc.** (1.3): `StringSpan`, `ImmAnyOrigin`, `Optional[Pointer[...]]`.
- **No uses `convertir a Python` con constructores dedicados** (1.3): `ConvertibleToPython` con constructor único y `ConversionToPythonErrorType`.
- **No uses `char`/`c_pid_t` como `Int`** (1.3): `c_char` refleja signitud del target; `c_pid_t` es `c_int`.
- **No uses `String(from_utf8=...)` sin `raises`** (lanza `UTF8Error` en 1.3).
- **No uses `ord(text)` sin `raises`** si `text` puede no ser un codepoint (lanza en 1.3).
- **No uses `SIMD.cast()` cuando el rango importa** (1.3): `try_cast()` lanza `TryCastSIMDError`.
- **No uses `pow(base, exp)` para modular** (1.3): `pow(base, exp, mod)`.
- **No uses `**` con exponente entero asumiendo truncado a 32 bits** (1.3): no trunca; `Int ** -1` aborta en runtime.
- **No uses `divmod(x, 0.0)` esperando `(0.0, 0.0)`** (1.3): `(inf, nan)`/`(-inf, nan)`/`(nan, nan)`.
- **No uses `!=` con NaN esperando False** (1.3): devuelve True; `Bool(NaN)` es True.
- **No uses `s = "0" + s`** (error de aliasing en 1.3): variable temporal.
- **No uses `ref i = opt.value(); opt = None; use(i)`** (error en 1.3): `guard case .some(x) = opt`.
- **No uses `guard` con `else` que cae** (1.3): debe salir (`return`/`raise`/`break`/`continue`).
- **No uses `match` sin `case _` sobre `EnumLike` abierto o literales** (1.3: warning).
- **No uses `or_else` con default costoso o que lanza** (evalúa eager): usa branch.
- **No uses `parallelize` con closures `raises`**: captura dentro del closure; `sync_parallelize` aborta si el closure lanza.
- **No uses `parallelize_over_rows` con `Index(4, 2)`** (idioma 1.3: tupla `(4, 2)`).
- **No uses `IndexList` donde una tupla basta** (idiomatic-mojo §5): `(m, n)`, `coord[1, 5]`.
- **No uses `rebind` sin justificar** (idiomatic-mojo §7): elimina cada `rebind` que añadas.
- **No uses `Index(m, n)`** (idiomatic-mojo §5): `(m, n)`.
- **No uses `Int(block_idx.x)`** (idiomatic-mojo §3): ya es `Int`.
- **No uses `List[Int](1, 2, 3)`** (idiomatic-mojo §10): literal `[1, 2, 3]`.
- **No uses `Span[Byte, origin_of(list)]`** (interior origins, 1.3): `Span[Byte, _]` o `type_of(Span(list))`.
- **No uses `async`/`await` en producción** (inestables): `__async`/`__await` (también inestables); `parallelize` para CPU.

### Reglas prácticas

1. **Mantén los work items pequeños** (menos de 10 µs).
2. **Separa CPU y memoria** con `CPUDevice` y `Allocator`; fija ambos al mismo socket NUMA.
3. **Sé consciente de la afinidad**: `addLocalTask` para continuaciones cortas; `addTask` con `taskId` solo si sabes lo que haces.
4. **Usa `WorkQueue` como una biblioteca**: no hay hilos globales ocultos; múltiples instancias coexisten.
5. **No bloquees nunca dentro de work items**; si necesitas bloqueo, delega fuera y reencola.
6. **Aprovecha la donación de hilo**: `await` dona el hilo llamante; `mainWillDonate` convierte al main en worker 0.
7. **Recuerda los límites**: 1024 workers, 8 MiB de stack por defecto, 1024 slots por lista de tareas.
8. **Para producción en Mojo, usa `parallelize()`**: el módulo `max.runtime.asyncrt` actual solo expone `parallelism_level` y `task_id_for_device`, no una API de tareas. `std.runtime.asyncrt` es privado desde 1.1.0; `initialize_runtime()` y `parallelism_level()` se importan de `std.runtime`.
9. **`parallelism_level()` es útil para dimensionar bucles**: úsalo para consultar cuántos workers tiene el contexto antes de particionar trabajo.
10. **Si no hay un `main()` de Mojo** (por ejemplo, en una biblioteca compartida `--emit shared-lib` invocada desde C/C++ o Python), llama a `initialize_runtime()` al inicio. `initialize_runtime()` se importa de `std.runtime`, no de `std.runtime.asyncrt`.
11. **`BlockingSpinLock` (1.3) es más rápido sin contención**: adquirir el lock ya no asigna memoria y usa ordenaciones de memoria atómicas más débiles. API sin cambios.
12. **En 1.3, los callbacks de `WorkQueue`/`parallelize` usan lista de captura `{...}`** (legacy closures eliminadas). Un closure con captura por valor `{var^}` es `Copyable` si todas sus capturas lo son.
13. **No uses `Atomic[DType.int64]`**: `Atomic[Int64]` (1.1).
14. **`ptr[i]`, `p + i`, `p.load()`/`store()`**: eliminados en 1.3; `unsafe_offset`, `unsafe_load`/`unsafe_store`.
15. **`alloc[T](n)` eliminado en 1.3**: `alloc(Layout[T](length=n))` o `List` (idiomatic-mojo §16).
16. **`Layout` usa `length` (no `count`)**; `len(layout)`; `Layout[T, alignment=.of_bytes[64]()](length=n)` para alineación comptime.
17. **`UnsafePointer` eliminado en 1.3**: `Pointer`, `MutPointer`/`ImmPointer`.
18. **`memmove()` eliminado en 1.3**: `unsafe_memmove()`.
19. **`p.free()` eliminado en 1.3**: `dealloc(allocation^)`; `allocation.unsafe_leak()` para tomar posesión.
20. **`std.gpu` privado desde 1.1**: `max.gpu`; `has_*_gpu_accelerator()` eliminado en 1.2: `default_accelerator().is_*_gpu()` o `CompilationTarget.is_*_gpu()`.

### Resumen

- `WorkQueue` abstrae colas de trabajo sin bloqueo con tres Work Types (local, affinity, global) y cuatro listas internas (incluye overflow).
- `AsyncValue` representa resultados asíncronos sin `get()` bloqueante, mediante CPS con `andThenSync`/`emplace`.
- `CPUDevice` organiza el pool, el `Allocator` (TCMalloc NUMA) y la afinidad.
- El diseño fomenta workloads cooperativos y sin bloqueo; `await` dona el hilo y solo `shutdown()` garantiza reposo.
- **AsyncRT es un runtime C++ privado e inestable**: el API público de async se eliminó en v1.1.0 y las keywords se renombraron a `__async`/`__await` en v1.2.0. El módulo Mojo actual (`max.runtime.asyncrt`) solo expone `parallelism_level` (en `std.runtime` desde 1.1) y `task_id_for_device`; `std.runtime.asyncrt` es privado desde 1.1.0.
- Solo asigna buffers grandes a través de `AsyncRT Allocator`.
- **En 1.3**: `BlockingSpinLock` es más rápido sin contención; las legacy closures están eliminadas; `ptr[i]`/`p + i`/`p.load()`/`store()`/`p.free()`/`memmove()`/`alloc[T](n)`/`Layout.count`/`UnsafePointer` están eliminados; `Atomic[Int64]` es la forma correcta; interior origins en `List.unsafe_ptr()`, `Span(list)`, `String` (ver skill `mojo-syntax` y `idiomatic-mojo.md`).

**Para más detalles, lee [AsyncRTRuntime.md](AsyncRTRuntime.md), [AsyncValue.md](AsyncValue.md) y [WorkQueueNonblocking.md](WorkQueueNonblocking.md) en `AsyncRT/docs/`.**
```

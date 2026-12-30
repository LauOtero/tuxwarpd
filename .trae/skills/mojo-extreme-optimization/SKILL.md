---
name: mojo-extreme-optimization
description: Protocolo universal de ingeniería de rendimiento extremo para Mojo 1.3 (CPU). Úsala SIEMPRE que el usuario pida optimizar, acelerar, perfilar, vectorizar, paralelizar, reducir latencia p99, subir throughput, reducir memoria, escribir kernels SIMD, portar código a Mojo con foco en rendimiento, o "llevar algo al límite del hardware", aunque no diga "optimización extrema". Cubre medición contra el techo teórico (roofline), perfilado top-down, comptime y global_constant, Pointer/interior origins, SIMD (vectorize con evl, map_reduce, masked_load/store, intrínsecos LLVM), multicore, atómicos, testing diferencial y de propiedades, benchmarking estadístico y anti-técnicas. Incluye tabla de APIs eliminadas/renombradas en 1.3 y qué está verificado en la documentación oficial.
metadata:
  author: Tuxedo Team
---

<!-- PAUTAS EDITORIALES
- Dominio-agnóstica: sirve para algoritmos numéricos, parsers, codecs, bases de datos, motores físicos, redes, firmware.
- Cada afirmación de API lleva estado: ✅ verificado en docs oficiales 1.3 (vía MCP de Modular) / ⚠️ no documentado o dudoso: confirmar con el compilador.
- Detalle largo en references/. Este fichero es el protocolo.
-->

# Protocolo de Optimización Extrema en Mojo 1.3

Objetivo: acercar cualquier algoritmo en **Mojo 1.3 puro** al límite físico de la máquina (ancho de banda de memoria, puertos de ejecución, registros vectoriales, núcleos), **demostrándolo con números**.

**Regla de honestidad:** "alcanzar el límite teórico en cada ejecución" no es garantizable por código; sí lo es *medirlo* y declarar el porcentaje del techo conseguido. Esta skill exige ese porcentaje (Fase 1) y no da una optimización por buena sin él.

Leer antes de tocar código: `references/api-1.3-verificada.md` (tabla de APIs, renombres y eliminaciones; evita escribir Mojo pre-1.3).

---

## Fase 0 — Contrato de trabajo (antes de editar)

1. **Definir el objetivo medible (SLO):** métrica (GB/s, elementos/s, FLOP/s, ns/op, p99), tamaños de entrada representativos (pequeño/L1, medio/L2-L3, grande/RAM) y plataforma objetivo (`--target-cpu`, `--target-features`; ver `mojo build --help`).
2. **Congelar la referencia:** una implementación escalar simple, obviamente correcta. Todo lo demás se valida contra ella.
3. **Registrar el entorno:** CPU modelo, frecuencia, núcleos físicos/lógicos (`num_physical_cores()`, `num_performance_cores()` ✅), tamaños L1/L2/L3, versión de Mojo (`mojo --version`), flags de compilación.
4. **Un cambio por iteración.** Una hipótesis, una medición, una decisión (conservar/revertir).

## Fase 1 — Techo teórico y clasificación (Roofline)

Calcula el techo ANTES de optimizar; sin techo no hay "límite".

| Techo | Fórmula | Fuente de datos |
|---|---|---|
| Cómputo pico | núcleos × GHz × puertos FMA × lanes SIMD × 2 (FLOP/FMA) | `lscpu`, manual del fabricante |
| Ancho de banda DRAM | canales × MT/s × 8 B (referencia: microbenchmark STREAM-like propio) | medir, no fiarse del papel |
| Ancho de banda L1/L2 | bytes/ciclo por nivel × GHz | manual de microarquitectura |
| Intensidad aritmética | FLOP del kernel / bytes movidos | contar a mano |

- Intensidad < (cómputo pico / BW) ⇒ **memory-bound**: el techo es el ancho de banda; optimiza layout, bloqueo, streaming, prefetch del hardware.
- Si no ⇒ **compute-bound**: el techo son los puertos; optimiza ILP, FMA, anchura SIMD, instrucciones dedicadas.
- Si IPC alto pero throughput bajo ⇒ demasiadas instrucciones (**instruction-bound**): reduce trabajo.
- Si muchos `branch-misses` ⇒ **frontend/branch-bound**: ramas a `comptime`, aritmética sin ramas, máscaras.
- Si el build es lento ⇒ **compile-time bound**: `mojo build --elaboration-stats` y `--parser-stats` (opciones ocultas, ver `--help-hidden`; vacía `MODULAR_CACHE_DIR` o apúntala a un directorio vacío, si no el resultado sale de caché y no hay informe; `--timing-json` / `--timing-file` para salida estructurada) ✅.

**Criterio de "cerca del límite":** reporta `% del techo = medido / techo`. Referencia orientativa de aceptación: memory-bound ≥ 80–90 % del BW STREAM propio; compute-bound ≥ 70–85 % del pico FMA en kernels densos. Por debajo, documenta el cuello restante.

## Fase 2 — Medición con rigor estadístico

**Ejecución reproducible**
- Fija frecuencia/gobernador (`performance`), fija afinidad (`taskset`/`numactl`), cierra procesos ruidosos, desactiva turbo si buscas estabilidad.
- Calentamiento (warm-up) descartado; ≥ 30 repeticiones; reporta **mediana, p95/p99, mín y CV** (coeficiente de variación). Si CV > 2–3 %, el entorno es ruidoso: no compares.
- Compara A/B intercalado (A,B,A,B…) y con intervalo de confianza (bootstrap) cuando la diferencia sea < 5 %.

**Herramientas Mojo (✅ módulos verificados en `std.benchmark`, `std.time`)**
- `Bench` / `Bencher` / `BenchId` / `ThroughputMeasure` / `BenchMetric` para suites con throughput (bytes/s, FLOP/s).
- `QuickBench.run(...)`: en 1.3 toma **un único closure sin argumentos**; captura las entradas (`qb.run(lambda () {x} -> Float32: exp(x), bench_id=BenchId("exp"))`).
- `keep(...)`, `black_box(...)`, `clobber_memory()` para impedir que LLVM elimine o hoiste el cálculo medido. Sin esto, un benchmark puede medir "nada".
- `time_function`, `perf_counter_ns`, `monotonic` para temporización manual; `parallelism_level()` (de `std.runtime`) para saber cuántos workers hay.

**Contadores hardware (`perf stat`)**: instrucciones retiradas, ciclos, IPC, `L1-dcache-load-misses`, `LLC-load-misses`, `branch-misses`, `stalled-cycles-frontend/backend`. Para latencia de cola, histograma de latencias por operación (no solo media). Memoria: RSS pico (`VmHWM`).

**Inspección del código generado:** `compile_info` (`std.compile`) ✅ para ensamblador/IR; confirma que el bucle caliente tiene el `vfmadd`/`vpaddd`/`vmovdqu` esperado y sin `call` ni comprobaciones de límites.

## Fase 3 — Bucle de optimización (una hipótesis por ciclo)

```
medir → localizar cuello (Fase 1) → elegir UNA técnica (Fases 4-8) → implementar
      → test de corrección (Fase 9) → re-medir (Fase 2)
      → ¿mejora estadísticamente significativa y sin regresión de p99/RSS? sí: conservar; no: revertir
```
Descarta un cambio si sube `Ir` (instrucciones) o empeora p99 sin ganancia neta, o si la ganancia solo aparece en un tamaño de entrada.

---

## Fase 4 — Compilador y `comptime`

- **Ramas de configuración al compilador:** `comptime if`, `comptime match`, `comptime guard`, `comptime for`. En 1.3 un tipo condicional `A if c else B` se **refina solo** dentro de `comptime if c:`/su `else`/tras `comptime assert c`/`comptime guard`: **no uses `rebind`** para eso ✅.
- **Selección por capacidad real** (✅ `CompilationTarget`): usa funciones, no constantes inventadas:
  ```mojo
  comptime if CompilationTarget.has_avx512f():
      return _kernel_avx512(data)
  elif CompilationTarget.has_avx2():
      return _kernel_avx2(data)
  elif CompilationTarget.has_neon():
      return _kernel_neon(data)
  else:
      return _kernel_scalar(data)
  ```
  Disponibles: `is_x86()`, `is_arm()`, `is_riscv()`, `has_sse4()`, `has_avx()`, `has_avx2()`, `has_avx512f()`, `has_fma()`, `has_vnni()`, `has_intel_amx()`, `has_neon()`, `has_neon_int8_dotprod()`, `has_neon_int8_matmul()`, `has_riscv_extension["v"]()`, `is_apple_m1()…is_apple_m6()`, `is_neoverse_n1()`. ⚠️ **No existe `is_neoverse()` genérico** (solo `is_neoverse_n1()`). `is_x86()` es chequeo de arquitectura, no de extensión.
- **Tablas en rodata:** materializar un `comptime` grande en una variable local lo copia al stack en cada llamada. Usa `global_constant[TABLA]()` ✅ (`from std.builtin.globals import global_constant`; devuelve `ref[ImmStaticOrigin] T`; exige `T` con copia y destrucción triviales: `Int`, `SIMD`, `Array` de elementos triviales; **no** `List`/`Dict`/`String`):
  ```mojo
  comptime LUT: Array[UInt16, 256] = _build_lut()
  ref lut = global_constant[LUT]()
  var y = lut[Int(x)]
  ```
  Si el compilador rechaza la materialización, el propio mensaje de error de 1.3 sugiere `global_constant()`.
- **Desenrollado en compilación:** `comptime for` (revisa `--elaboration-stats` para no explotar el tamaño de elaboración).
- **Precomputar pesado:** compila el generador a librería compartida y llámalo en `comptime` con `external_call()` + `--interpreter-libs` (experimental; máx. 6 argumentos puntero/entero de 64 bits, devuelve entero de 64 bits o nada; cachea por nombre+contenido de la librería: versiona el nombre) ✅.
- **Endianness:** `Endian.native()` comparado con `.little`/`.big` ✅; `is_little_endian()`/`is_big_endian()`/`is_triple()` libres fueron eliminadas (usa `CompilationTarget.is_triple[...]()`).
- **Hints de ramas** (`std.sys.intrinsics` ✅): `likely()`, `unlikely()`, `expect()`, `assume()`. Úsalos solo con perfil que respalde la probabilidad; `assume` falso es comportamiento indefinido.
- **Estados sin excepciones** en caminos calientes: `enum` y `union` nativos de 1.3 con `match` exhaustivo y `guard` para salidas tempranas ✅; evita `raises` en el bucle interno. Ojo: el desazucarado de `enum`/`union` es inestable según el changelog; no dependas de su layout. En 1.3 un `match` sobre `EnumLike` abierto sin `case _` da aviso.
- **Closures:** los cierres legacy (`@parameter`, `@__copy_capture`, `capturing`) están **eliminados**; usa listas de captura `{var x}`, `{mut acc}`, `{x}` ✅. Un closure que captura por valor es `Copyable` si sus capturas lo son. Una función pasada como *parámetro* comptime debe ser `thin`.

## Fase 5 — Memoria, punteros e *interior origins*

| Necesidad | API 1.3 (✅ salvo nota) | Efecto |
|---|---|---|
| Acceso sin bounds-check | `ptr = span.unsafe_ptr()` luego `ptr.unsafe_offset(i)[]`; o `span.unsafe_get(i)` | Quita comparación y salto por acceso |
| Subvista sin comprobación | `span.unsafe_subspan(offset=, length=)` | Sin comprobación de rango |
| Carga/almacén SIMD | `ptr.unsafe_load[width=w](i)` / `ptr.unsafe_store(i, v)` | Un `vmovdqu` |
| Carga no alineada | `unsafe_load[width=w, alignment=1]()` (el defecto es `align_of[dtype]()`) | Evita asumir alineación |
| Carga no temporal | `non_temporal=True` en `unsafe_load/unsafe_store` | Streaming sin contaminar caché |
| Lectura invariante | `invariant=True` en `unsafe_load` | Permite hoisting/CSE |
| Reinterpretar | `ptr.unsafe_bitcast[UInt64]()` | Un solo `mov` |
| Gather/scatter/strided | `unsafe_gather`, `unsafe_scatter`, `unsafe_strided_load/store` | Solo si el patrón no es contiguo |
| Sin alias | `ptr.unsafe_as_noalias()` | Informa al optimizador de que no hay alias local (UB si es falso) |
| Reserva alineada | `alloc(Layout[T, alignment=.of_bytes[64]()](length=N))` + `dealloc(a^)` (de `std.memory`) | Evita *cache-line splits* |
| Buffer sin inicializar | `List[T](unsafe_uninit_length=N)` / `Array[T, N](uninitialized=True)` ⚠️ confirmar firma | Evita `memset` previo |
| Init in-place | `Span[MaybeUninit[T]]`: `unsafe_init_with`, `unsafe_init_copy_from`, `unsafe_init_move_from`, `unsafe_assume_init` | Construye en destino sin copias |
| Stack | `unsafe_stack_allocation` (`std.memory.stack_allocation`) | Sin heap para buffers pequeños de tamaño fijo |

**Reglas críticas**
1. **Interior origins:** `List.unsafe_ptr()`, `Span(list)`, `String.unsafe_ptr()`, iteradores de `String`, `Optional.value()`, etc. quedan invalidados al mutar el contenedor (`append`, reasignar): es **error de compilación**. Iza `unsafe_ptr()` fuera del bucle y no mutes el contenedor mientras el puntero viva ✅. Una `Span[T, origin_of(lista)]` ya no compila: deja el origen sin ligar (`Span[Byte, _]`) o recibe un `Span` como argumento.
2. **Evita `UnsafeAnyOrigin` / `ImmAnyOrigin` / `MutAnyOrigin`** (destruyen el seguimiento de alias; un closure que captura uno da aviso). `ImmutAnyOrigin` está deprecado → `ImmAnyOrigin`. Los orígenes sin seguimiento ahora se llaman `UnsafeUntrackedOrigin` (y `Imm…`/`Mut…`) ✅.
3. **APIs eliminadas:** `UnsafePointer`, `ptr.load()/store()/bitcast()/free()…` (usa `Pointer` y los `unsafe_*`), `memmove()` → `unsafe_memmove()`, `alloc[T](n)` → `alloc(Layout[T](length=n))` o `unsafe_alloc[T](n)`. La aritmética `ptr + i` y `ptr[i]` siguen deprecadas: usa `unsafe_offset(i)`. ⚠️ Algunos ejemplos de la propia documentación (p. ej. `vectorize`) aún muestran `.store[width=…]`/`ptr + i`: el changelog 1.3 manda; si el compilador avisa, migra.
4. **Nulos:** `Pointer(unsafe_from_address=0)` **aborta** en CPU en cualquier modo. Modela nulos con `Optional[Pointer[T, o]]`; la documentación de `Pointer` dice que comparte layout (el 0 es el nicho). Para `List`, `Span`, `String`, `StringSpan`, `OwnedPointer`, `ArcPointer`, `Layout`, `Allocation`… el changelog afirma que `Optional[T]` tiene el tamaño de `T`, pero **advierte de no depender de ello** (usa patrones de bits que podrían cambiar). Si el tamaño importa, comprueba con `size_of` en un test, no lo asumas.
5. **Sin `Pointer` colgante implícito:** `Span.unsafe_ptr()` de un span vacío devuelve un puntero *dangling*; usa siempre `len()`.

## Fase 6 — Vectorización SIMD y aritmética

**Anchura:** `simd_width_of[DType.xxx]()` (✅ `std.sys.info`); recuerda `simd_byte_width()`/`simd_bit_width()`. Parametriza; no cablees 4/8/16.

**`vectorize` (✅ `std.algorithm.functional`)** tiene tres formas:
- `vectorize[simd_width](size, closure)`: el resto `size % w` se ejecuta en iteraciones escalares (`width=1`).
- `vectorize[simd_width](size, closure)` con closure `(idx, evl)`: **cola predicada**: el ancho se mantiene y `evl` indica los lanes activos de la última pasada; el closure debe respetar `evl` (p. ej. `masked_store`) para no salirse del buffer. Es la opción sin código de cola escalar.
- `vectorize[simd_width, size=N](closure)` con `size` en compilación: el resto puede desenrollarse.
- `unroll_factor=k` desenrolla el bucle principal (coste: tamaño de binario).
```mojo
def kernel[width: Int](i: Int) {mut}:   # lista de captura moderna
    ...
vectorize[simd_width_of[DType.float32](), unroll_factor=4](n, kernel)
```

**Primitivas de stdlib (✅)**
- Reducciones contiguas: `Span[Scalar].map_reduce(map_fn, reduce_fn, accum_fn, start=)` y `Span.count(pred_simd)`, `Span.apply(f)`.
- `std.math`: `fma`, `iota`, `clamp`, `align_up/align_down`, `ceildiv`, `rsqrt`, `recip`, `exp_approx_f32` (aproximación rápida), `std.math.fast` (aproximaciones), `FastMathFlag`.
- **`mulhi`:** sobrecargas escalares de 32 y 64 bits, con y sin signo (`UInt32/Int32/UInt64/Int64`). **`mulwide` documentado solo para `UInt32`**: para reducción de Barrett de 64 bits usa `mulhi(UInt64, UInt64)`.
- División entera: `//` con **divisor constante no potencia de 2** compila a secuencia multiplicar-alto (documentado para enteros con signo); para divisor *de ejecución* repetido usa `FastDiv` (`std.utils.fast_div`) o `ufloordiv/udivmod` (`std.math.uutils`) para evitar el control de cero/signo.
- Bits (`std.bit`): `pop_count`, `count_leading_zeros`, `count_trailing_zeros`, `rotate_bits_left/right`, `byte_swap`, `bit_reverse`, `next_power_of_two`; máscaras en `std.bit.mask`.
- Enmascarado y compactación (`std.sys.intrinsics`): `masked_load`, `masked_store`, `compressed_store`, `gather`, `scatter`.
- Permutaciones: `v.shuffle[3, 2, 1, 0]()` (lanes como parámetros) o máscara comptime `Array[SIMDLength, N]`; `IndexList` ya no sirve como máscara ✅.
- Endian de vectores/enteros: `x.to_endian[.big]()` / `from_endian[.little](x)` (✅ existen en `SIMD`).
- `pow(base, exp, mod)` modular para enteros de hasta 64 bits sin desbordar (1.3) ✅.
- Conversión: `.cast[T]()` envuelve (wrapping) sin ramas. **`.try_cast[T]()` lanza `TryCastSIMDError` si hay un elemento fuera de rango**: úsalo en validación de entradas, nunca en el bucle caliente ✅.
- Subnormales: `FlushDenormals` (`std.utils.numerics`) en contexto `with` para evitar penalizaciones de denormales en FP; `get_accum_type[dtype]()` para el tipo de acumulación recomendado.
- **Intrínsecos LLVM** (✅ `llvm_intrinsic[intrin, ReturnType, *Ts, has_side_effect=True](*args)`): para ISA que el stdlib no expone (`llvm.x86.pclmulqdq`, `llvm.aarch64.neon.pmull64`, `psadbw`, CRC32…). Aíslalo tras `comptime if CompilationTarget.…`. **Pon `has_side_effect=False` en intrínsecos puros**: con el valor por defecto (`True`) LLVM no puede hacer CSE ni sacarlos del bucle.

**ILP y desenrollado:** una sola cadena de dependencia serializa la latencia de la FPU/ALU. Acumuladores independientes: nº ≈ latencia × puertos (típicamente 4–8 con FMA). Fusiona al final con `reduce_add()`/`reduce_max()`.

**Colas (tail):** (a) padding en destino (`cap >= len + w`) para escribir vectores completos; (b) `vectorize` con `evl`; (c) bloque solapado hacia atrás (`offset = len - w`) cuando la operación es idempotente; (d) `masked_load/store`.

## Fase 7 — Datos, caché y cero asignaciones

- **SoA frente a AoS** para campos calientes; separa calientes de fríos para que cada línea de 64 B sea 100 % útil.
- **Bloqueo (tiling):** ajusta el bloque a L1 (kernel de registros) y L2 (bloque de panel); utilidades `tile`, `tile_and_unswitch` y `unswitch` en `std.algorithm.backend` ✅ para especializar bordes sin ramas por elemento.
- **Tablas de búsqueda:** primaria ≤ ~16 KiB (cabe en L1d con margen) + secundarias; evita *cache thrashing*. Recorrido contiguo `idx = r * cols + c`.
- **Alineación:** estructuras a 64 B con `Layout[..., alignment=…]`; `@align` sobre structs ✅ (1.3 corrige pérdida de sobre-alineación en variables locales).
- **Branchless/SWAR:** `cond.select(a, b)`, máscaras, aritmética de saturación; en `comptime` el desplazamiento debe cumplir `0 <= n < bitwidth` (error explícito en 1.3); en runtime, enmascara `n & (bits-1)`.
- **Software pipelining:** calcula índices/hashes de `i+1` mientras procesas `i`; pospón comparaciones costosas tras filtros baratos.
- **Prefetch manual (`prefetch` con `PrefetchOptions`, ✅ existe):** solo para patrones que el prefetcher hardware no detecta (indirección, listas, hashing); en recorridos lineales suele **añadir** instrucciones sin ganancia.
- **Cero asignaciones en estado estacionario:** preasigna arenas/ring buffers en `__init__`, reutiliza con `.clear()`, `List.shrink()` aborta con longitud negativa. Mide con contador de asignaciones (envuelve `alloc`) en el test de humo.
- **Hash:** `Dict`/`Set` toman ahora un `HasherBuilder`; el defecto es `DefaultHashBuilder[DefaultHasher]` (tamaño cero). `hash_bytes(ImmSpan[Byte])` sustituye al `hash` de puntero+longitud ✅. Para claves pequeñas considera tabla abierta propia con `BitSet`/`StaticTuple`/`Array`.
- **Cadenas:** en 1.3 la comparación de `String`/`StringSpan` de 7–31 B y `unsafe_memset` ≤ ~1 KB son más rápidas; `find()`/`rfind()` devuelven `Optional[Int]` (`== -1` ahora es siempre `False`: **bug silencioso**: busca y migra esos patrones) ✅.

## Fase 8 — Multicore y concurrencia (OPCIONAL — preguntar antes)

> **Opcional y explícita.** No paralelices por defecto. **Pregunta al usuario antes de introducir multihilo** (¿lo necesita? ¿acepta hilos del SO, *oversubscripción* y no determinismo?). Si no lo pide o no lo confirma, quédate en SIMD monohilo (Fase 6): muchas aceleraciones no necesitan paralelismo y este añade riesgo (carreras, *false sharing*, no determinismo, menor portabilidad).

**Dónde vive la API (verificado vía MCP de Modular, índice de mojolang.org):**
- `parallelize`, `sync_parallelize`, `parallelize_over_rows` pertenecen al paquete **Modular MAX**, no a la stdlib → `from max.algorithm import parallelize, sync_parallelize`. **`from std.algorithm import parallelize` no compila.**
- El MCP indexa solo `std`: `docs_check_imports` marca `max.algorithm` como **`out_of_scope`** ("otra superficie de documentación de Modular"), **no** `not_found` → confirma que es un módulo de MAX fuera del corpus std, no un símbolo inexistente.
- Verificados en el corpus: `std.algorithm`, `std.runtime` (`parallelism_level()`, `initialize_runtime()` ✅), `std.atomic` ✅, `std.sys` (`num_physical_cores()` ✅).
- La firma exacta depende de la versión de `max-core`; confírmala en tu toolchain (`mojo build` de un fichero mínimo) antes de fiarte.

1. **Grano grueso:** paraleliza el bucle más externo; cada tarea ≥ decenas de µs de trabajo útil. Regla de escala: speedup esperado = min(núcleos físicos, BW_total / BW_por_hilo) en memory-bound.
2. **Particionado estático** por `worker_id` sobre `MutSpan` de rangos disjuntos; acumuladores por hilo alineados a 64 B (padding) → **sin false sharing**; reduce al final.
3. **Sin locks en la ruta caliente.** `BlockingSpinLock` (`std.utils.lock`) es ahora mucho más rápido (sin asignación, ordenamientos más débiles) pero sigue siendo espera activa; `Mutex`/`LockGuard` son **experimentales** (`std.experimental.sync`).
4. **Atómicos (✅ `std.atomic`):** `Atomic[T]` y métodos estáticos sobre `Pointer`: `Atomic.fetch_add[ordering=Ordering.relaxed](ptr, 1)`, `Atomic.load[ordering=…]`, `store`, `compare_exchange[success_ordering=, failure_ordering=, weak=True]` (solo `weak` dentro de bucle de reintento), `max`, `min`. Miembros de `Ordering`: `not_atomic, unordered, relaxed, acquire, release, acquire_release, sequential` (los MAYÚSCULAS están deprecados). **El orden por defecto de `fetch_add`/`compare_exchange` es el del plugin** (documentado como secuencialmente consistente): especifica `relaxed`/`acquire`/`release` **explícitamente** donde sea válido.
5. **Afinidad y NUMA:** fija hilos; reparte la memoria con *first-touch* por el hilo que la usará.

## Fase 9 — Testing y validación de optimizaciones

Mínimo exigible por cada cambio de rendimiento (`std.testing` ✅):
1. **Diferencial bit a bit** contra la referencia congelada (`assert_equal`; para FP `assert_almost_equal` con tolerancia en ULP justificada; ojo: reordenar sumas cambia el resultado).
2. **Propiedades** con `PropTest` (`std.testing.prop`; estrategias `list_strategy`, `simd_strategy`, `string_strategy`; en 1.3 `PropTest().test(strategy, properties)` recibe la propiedad como **argumento**, no como parámetro).
3. **Casos de borde de tamaño:** 0, 1, `w-1`, `w`, `w+1`, `4w-1`, `4w`, `4w+1`, potencias de 2 ± 1, tamaños mayores que L2/L3, y **offsets no alineados** (0..63) en entrada y salida.
4. **Abortos esperados:** `assert_aborts`, `assert_raises[T]()`, `assert_raises(error=…)`, `assert_raises(check=…)` ✅ para rutas de error (p. ej. `ord()` de runtime ahora lanza).
5. **Equivalencia entre builds:** mismos resultados en `-O0` (con asserts) y en `-O3`; en todos los `comptime if` ramas (fuerza cada rama en CI, incluida la escalar).
6. **Datos adversariales:** todo ceros, todo `0xFF`, patrones periódicos con periodo = `w`, NaN/inf/denormales en FP.
7. **Estabilidad bajo carga multihilo:** repetir N veces, comparar con ejecución secuencial; detectar condiciones de carrera por resultados no deterministas.
8. **Memoria:** sin fugas (conteo de `alloc`/`dealloc`), sin uso de punteros invalidados (el compilador lo detecta en 1.3 para interior origins), sin lecturas fuera de rango en la cola (probar con búfer rodeado de bytes centinela).
9. **Regresión de rendimiento en CI:** umbral por métrica (p. ej. fallar si la mediana empeora > 5 % o p99 > 10 %).

Lanzar con `TestSuite` (`discover_tests()`); en 1.3 corrige un crash intermitente de `__functions_in_module()`.

## Fase 10 — Estándares de calidad (puerta de aceptación)

Un cambio se acepta solo si cumple TODO:
- [ ] **Evidencia:** mediana, p99, CV, `perf stat` (Ir/IPC/fallos/branch-misses) antes y después, en ≥ 3 tamaños.
- [ ] **% del techo teórico** declarado y cuello restante identificado (Fase 1).
- [ ] **Corrección:** Fase 9 completa en verde.
- [ ] **Compile-time:** ramas de configuración en `comptime`, sin `rebind` innecesario, LUTs en `global_constant`, `--elaboration-stats` sin explosión.
- [ ] **Memoria:** sin bounds-checks en el bucle caliente (con comentario `# SAFETY:` que justifique cada `unsafe_*`), alineación, orígenes explícitos, sin `AnyOrigin`.
- [ ] **SIMD:** ancho parametrizado, acumuladores independientes, cola resuelta, sin `try_cast` en caliente, intrínsecos puros con `has_side_effect=False`.
- [ ] **Cero asignaciones** en estado estacionario (si aplica).
- [ ] **Multicore (solo si el usuario lo pidió y confirmó):** grano grueso, sin locks en ruta caliente, sin false sharing, ordenamientos atómicos explícitos.
- [ ] **Portabilidad:** rama escalar de respaldo y tests en al menos x86 y ARM si hay dispatch por arquitectura.
- [ ] **Documentación:** una línea por optimización con hipótesis, medición y decisión.

---

## Anti-técnicas documentadas (qué NO hacer)

| Patrón | Por qué falla | Alternativa |
|---|---|---|
| Optimizar sin techo ni baseline | No sabes cuándo parar ni si mejoras | Fase 1 y 2 |
| Benchmark sin `keep`/`black_box`/`clobber_memory` | LLVM elimina el trabajo medido | Usar las tres según el caso |
| `prefetch` indiscriminado | Sube instrucciones (+5–10 %) y compite con el prefetcher HW | Layout contiguo y bloqueo L1/L2 |
| Fusionar a mano variables de inducción | LLVM re-canonicaliza; suele emitir más `lea` | Índices claros + `perf stat` |
| `rebind` tras `comptime if` | Innecesario desde 1.3 | Refinamiento automático |
| Variable local desde LUT `comptime` | Copia la tabla al stack por llamada | `global_constant[LUT]()` |
| `.try_cast()` en bucle vectorial | Ramas de validación y camino de excepción | `.cast[]()` con rango garantizado |
| `llvm_intrinsic` puro con `has_side_effect=True` | Impide hoisting/CSE | `has_side_effect=False` |
| Paralelizar bucles internos pequeños | Overhead de fork/join > cómputo | SIMD interno, paralelo externo |
| Mutar `List`/`String` con punteros vivos | Error de compilación (interior origin) | Izar el puntero y no mutar |
| `s.find(x) == -1` en 1.3 | Siempre `False` (devuelve `Optional`) | `if case .some(i) = s.find(x)` o `x in s` |
| Dependiente de `Optional[T]` con el mismo tamaño que `T` | El changelog lo desaconseja | Comprobar con `size_of` en test |
| Escribir Mojo pre-1.3 (`UnsafePointer`, `@parameter`, `capturing`) | Eliminado | Ver `references/api-1.3-verificada.md` |
| Fiarse del compilador para "alcanzar el límite" | No garantiza el techo | Medir y declarar % del techo |

## Cómo usar esta skill (flujo para el asistente)

1. Lee la petición; si falta tamaño de datos, plataforma o métrica objetivo, pregunta **una** vez lo mínimo. **No paralelices (Fase 8) sin pedirlo y confirmarlo con el usuario.**
2. Si vas a escribir código con APIs que no estén en la tabla verificada, **consulta el MCP de Modular** (`docs_search`, `docs_get_api`, `docs_check_imports`, `docs_changelog`) antes de escribirlas; no inventes rutas ni firmas.
3. Entrega: código + test diferencial + benchmark + informe corto (baseline, techo, % del techo, decisión). Marca con ⚠️ lo no verificado.
4. Si no puedes ejecutar `mojo` en el entorno, dilo claramente: las cifras de rendimiento deben medirse en la máquina objetivo; no inventes resultados.
---
name: mojo-simd-extreme
description: Optimización extrema SIMD y aceleración hardware en Mojo 1.3 para Linux (x86-64, ARM64) y Apple silicon (CPU y GPU Metal), además de GPU NVIDIA/AMD y compilación cruzada RISC-V. Úsala siempre que se escriba, revise o acelere código .mojo con bucles sobre datos, SIMD, vectorize, intrínsecos, multinúcleo, GPU o benchmarks, aunque el usuario solo diga "hazlo más rápido".
metadata:
  author: Tuxedo Team
---

# Mojo 1.3: SIMD y aceleración hardware

Meta: el código correcto más rápido **medido** en cada objetivo. Sin medición no hay optimización.

## 0. Consultar antes de escribir (MCP Modular)
Mojo cambia en cada versión; no escribas APIs de memoria.

| Necesidad | Herramienta MCP |
|---|---|
| Localizar un tema | `docs_search` (1-2 palabras) |
| Firma exacta | `docs_get_api` |
| Ejemplos | `docs_examples` |
| Cambios y eliminaciones | `docs_changelog` |
| Validar imports antes de entregar | `docs_check_imports` |

- El MCP cubre mojolang.org. Los paquetes `max.*` (multinúcleo, GPU) están en max.modular.com: consulta allí o compila para confirmar; un `out_of_scope` no significa que no existan.
- Confirma `mojo --version` = 1.3.x (con MAX, 26.8). Si difiere, revisa `docs_changelog`.
- La documentación puede ir por detrás: el compilador manda.
- Si el MCP no está conectado, avisa y usa `assets/mcp.json`.

## 1. Protocolo
1. **Objetivo.** Ejecuta `mojo run scripts/hw_probe.mojo`. Pregunta solo si falta saber en qué máquinas se desplegará.
2. **Línea base.** Versión escalar correcta, que queda como oráculo, y benchmark (§4).
3. **Diagnóstico.** ¿Limita cómputo (FLOP/byte alto), memoria (ancho de banda), latencia (dependencias, saltos, accesos aleatorios) o E/S? Aplica solo lo que ataque ese límite.
4. **Optimizar en orden**, midiendo cada paso:
   1. Algoritmo y disposición de datos (SoA, contiguo, sin reservas en el bucle).
   2. SIMD (§2).
   3. Varios acumuladores, unroll, FMA.
   4. Caché: bloques, prefetch, no temporal.
   5. Intrínsecos por ISA (`references/plataformas.md`).
   6. Multinúcleo (`assets/parallel_dot.mojo`).
   7. GPU (`assets/gpu_saxpy.mojo`), solo si el trabajo amortiza lanzamiento y transferencia.
5. **Verificar** contra el oráculo con n = 0 … 8·W+1, punteros desalineados y valores extremos.
6. **Informar**: hardware, flags, antes/después, qué no mejoró y qué no se pudo probar.

## 2. Reglas SIMD
- Anchura: `comptime W = simd_width_of[dtype]()`. Nunca fijes 4/8/16 en código portable.
- Bucle: `vectorize[W, unroll_factor=4](n, body)`; la clausura declara capturas: `def body[width: Int](i: Int) {imm a, imm p}:`.
- Cola: la variante `body[width](i, evl)` usa `masked_load`/`masked_store` y evita el resto escalar.
- Memoria: `p.unsafe_load[width=W](i)`, `p.unsafe_store(i, v)`, `p.unsafe_offset(i)`.
- Reducciones: acumula en vectores y llama a `reduce_*` una sola vez, al final. `vectorize` deja un solo acumulador: para reducciones escribe el bucle con 4 (`dot` en `assets/kernels.mojo`).
- Sin ramas: `mask = a.gt(b)`, `mask.select(x, y)`, `mask.reduce_bit_count()`.
- Comparaciones por carril: `eq/ne/lt/le/gt/ge`. Los operadores `==` y `!=` devuelven un solo `Bool`.
- Tipos estrechos (f16/bf16, i8) duplican o cuadruplican carriles; ensancha solo donde haga falta y vigila desbordes (`cast` trunca, `try_cast` lanza).
- FP: `fma()` y `--fp-mode contract=fast` (por defecto) cambian el redondeo. Compara con tolerancia relativa; si se exige reproducibilidad bit a bit usa `contract=off`. Reordenar sumas también cambia el resultado.
- `@inline(.always)` solo en funciones pequeñas y calientes.

## 3. Errores típicos en 1.3
| Obsoleto o incorrecto | Correcto |
|---|---|
| `UnsafePointer`, `.load()`, `.store()` | `Pointer`, `unsafe_load`, `unsafe_store` |
| `@parameter`, `capturing` | lista de capturas `{imm x, mut y}` |
| `@always_inline` | `@inline(.always)` |
| `from std.algorithm import parallelize` | `from max.algorithm import parallelize` / `sync_parallelize` |
| `from std.gpu...` (host) | `from max.gpu.host import DeviceContext` |
| `Int` como argumento de kernel | `Int32` / `Int64` |
| `Float32.MAX_FINITE` | `Float32.max_finite` |
| `v.shuffle(IndexList)` | `v.shuffle[3, 2, 1, 0]()` |

Algunos ejemplos oficiales aún muestran `.store[width=]`; usa la forma `unsafe_`.

## 4. Medición
- `mojo build` (O3 por defecto); nunca midas con `-g` ni sanitizers.
- `black_box()` en entradas y `keep()` en salidas (`std.benchmark`), o el compilador borra el trabajo.
- Al menos 7 repeticiones; informa mínimo y mediana. Tamaños que caigan en L1, L2, LLC y RAM.
- En Linux fija núcleos (`taskset`) y usa `perf stat`; en macOS usa Instruments.
- Acepta un cambio solo si supera el ruido (orientativo: >5 %). Si no, revierte.
- Comprueba el ensamblador: `mojo build --emit asm`; busca `zmm/ymm` (x86), `.4s/.16b` (ARM), `v*` (RISC-V).

## 5. Entrega (puerta de calidad)
- [ ] Coincide con el oráculo en todos los tamaños.
- [ ] `mojo build --sanitize address` y ejecutar el binario sin errores (`thread` si hay paralelismo). Con `mojo run` falla al enlazar.
- [ ] Sin avisos de deprecación (`--Werror` en el código propio).
- [ ] Ruta portable para cada intrínseco, compilada para cada objetivo.
- [ ] Cada `unsafe_` con su invariante de límites y alineación comentado.
- [ ] Tabla de rendimiento. Distingue "medido" de "solo compilado" y nunca inventes cifras.

## Recursos (leer solo cuando haga falta)
- `references/plataformas.md`: objetivos, flags, intrínsecos, caché, hilos y GPU.
- `assets/kernels.mojo`, `bench_kernels.mojo`: patrones base y arnés.
- `assets/intrinsics.mojo`, `parallel_dot.mojo`, `gpu_saxpy.mojo`.

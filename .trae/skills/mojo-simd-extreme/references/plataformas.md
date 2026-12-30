# Plataformas (Mojo 1.3)

## Anfitriones soportados
| Sistema | CPU mínima | Vector |
|---|---|---|
| Linux x86-64 (glibc 2.34+) | x86-64-v3 (Haswell) | AVX2 256 b; AVX-512 si existe |
| Linux ARM64 | Neoverse N1 | NEON 128 b |
| macOS 15+ | Apple silicon | NEON 128 b + GPU Metal |

Mac Intel no está soportado; Windows solo vía WSL. RISC-V tiene predicados (`has_riscv_extension["v"]()`) y compila en cruzado, pero no figura como anfitrión oficial: márcalo "solo compilado". No asumas soporte de SVE: comprueba el ensamblador generado.

## Multiobjetivo
Mojo selecciona en compilación (`comptime if`), no hay despacho automático en ejecución. Distribuye un binario por nivel y elige al instalar o lanzar:

    mojo build --target-cpu haswell        app.mojo   # base AVX2
    mojo build --target-cpu x86-64-v4      app.mojo   # AVX-512
    mojo build --target-cpu neoverse-n1    --target-triple aarch64-unknown-linux-gnu --emit asm app.mojo
    mojo build --target-cpu apple-m1       --target-triple arm64-apple-macosx15.0   --emit asm app.mojo
    mojo build --target-cpu sifive-x280    --target-triple riscv64-unknown-linux-gnu --emit asm app.mojo

Sin `--target-cpu` se optimiza para la máquina que compila y el binario puede fallar en otra. Útiles: `--print-effective-target`, `--print-supported-cpus`, `--print-supported-accelerators`.

## Predicados (`CompilationTarget`)
`is_x86/is_arm/is_riscv`, `is_linux/is_macos`, `has_sse4/has_avx/has_avx2/has_fma/has_avx512f/has_vnni/has_intel_amx`, `has_neon/has_neon_int8_dotprod/has_neon_int8_matmul`, `is_apple_silicon`, `is_apple_m1…m6`, `is_neoverse_n1`. Para anchuras: `simd_width_of`, `simd_bit_width`.

## Intrínsecos
Orden de preferencia: operación SIMD portable → `std.sys.intrinsics` (`masked_*`, `gather`, `scatter`, `compressed_store`, `strided_*`, `prefetch`) → `llvm_intrinsic["llvm.…"]` con guarda `comptime if` y ruta portable. Ejemplos verificados en `assets/intrinsics.mojo`: `pshufb`/`tbl`, `vpdpbusd`/`usdot`, escritura no temporal. Los nombres LLVM no son API estable: recompílalos en cada actualización.

## Memoria y caché
- Alinea a 64 B (128 B de línea en Apple silicon; separa ahí los datos por hilo para evitar falso compartido).
- `alignment=` en load/store solo si la dirección lo garantiza.
- Prefetch y `non_temporal=True`: activar solo si el benchmark lo confirma.
- Bloquea (tiling) cuando el conjunto de trabajo supere L1/L2.
- Tablas constantes: `comptime` + `global_constant`.

## Multinúcleo
`max.algorithm.sync_parallelize(tarea, n)` o `parallelize`. Hay coste fijo por lanzamiento: fija un grano mínimo midiendo. Usa `num_performance_cores()` en CPUs híbridas. Si limita el ancho de banda, más hilos no ayudan.

## GPU
Requiere `max` y hardware compatible (consulta la matriz de compatibilidad de MAX).
| Fabricante | `--target-accelerator` (ejemplo) |
|---|---|
| Apple M1–M6 (Metal) | `metal:4`, `apple-m5`, `apple-m6` |
| NVIDIA (CUDA) | `sm_90` |
| AMD (HIP) | `gfx942` |

- Guarda con `comptime if not has_accelerator()` y conserva la ruta CPU.
- En macOS hace falta Xcode 16+; si falta Metal: `xcodebuild -downloadComponent MetalToolchain`.
- Minimiza transferencias; en memoria unificada de Apple evita copias innecesarias.
- No compartas un `DeviceContext` entre hilos en Metal (hay un fallo reportado en 1.2, issue modular#7544).
- Apple GPU no sirve para cargas f64; usa f32/f16.
- El ANE (Neural Engine) y Apple AMX no tienen API pública en la stdlib: no los prometas.

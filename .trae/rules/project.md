---
description: Reglas maestras de arquitectura, verificación, skills obligatorios y estándares de código para tuxwarpd sobre el framework tux-framework (Mojo 1.3.0 + MAX 26.8).
alwaysApply: true
---
# Reglas del Proyecto: tuxwarpd + tux-framework

**Proyecto:** `tuxwarpd` (sistema/daemon de tiempo real) construido sobre **tux-framework**, la capa de abstracción de hardware heterogéneo (`tux-framework 0.1.0`, ABI de plugins `1`) para Mojo 1.3 + MAX 26.8.
**Stack:** Mojo 1.3 · MAX 26.8 · Pixi · Python 3.14+ (tooling) · C23 (solo ABI de plugins y shims del framework).
**Referencias vinculantes:**
- `.trae/rules/arquitectura-tuxwarpd.md` — mapa de arquitectura del proyecto (módulos de `src/tuxwarpd/`, funcionalidades, checklist de máximo aprovechamiento, pruebas y compuertas). **Consultar antes de tocar código y mantenerlo actualizado en el mismo cambio.**
- `.trae/rules/arquitectura-tux-framework.md` — mapa rápido de arquitectura del framework enlazado (`tux-framework`, `tux_framework_common`, `tux_framework_gpu`) y checklist §3. Actualizar en el repositorio canónico `tux-framework/` cuando el cambio sea del framework.
- `.trae/rules/karpathy-guidelines.md` — simplicidad radical y cambios quirúrgicos.
- `.trae/rules/reestructuracion-segura.md` — protocolo de backup/reversión al mover o reorganizar archivos.

---

## Idioma y Comunicación

- **Idioma obligatorio:** responde SIEMPRE en español en explicaciones, análisis, diagnósticos, advertencias, docstrings y comentarios del código fuente.
- Los mensajes de error del framework (`HalError`) y las salidas de diagnóstico (`Runtime.diagnose()`) se escriben en español.
- Todo cambio de API pública o de comportamiento debe reflejarse en el mismo cambio en la regla/mapa de arquitectura y en la documentación afectada.

## Integración de tux-framework en este workspace

tux-framework es un framework universal reutilizable por cualquier proyecto: `tuxwarpd` es **consumidor**, no dueño de sus fuentes.

| Ruta en `tuxwarpd` | Contenido | Origen |
|---|---|---|
| `src/tux_framework/` | HAL Mojo nativo (`-I src`): `core`, `sys`, `memory`, `exec`, `dispatch`, `plugin`, `backend`, `crc`, `crypto`, `ipc`, `rt`, `wire`, `gpu`, `api` | symlink → `../tux-framework/src/tux_framework` |
| `src/tux_framework_common/` | Común runtime-agnóstico (`-I src/tux_framework_common`): `contracts`, `memory`, `integrity` | symlink → `../tux-framework/src/tux_framework_common` |
| `src/tux_framework_gpu/` | MAX/GPU/inferencia (`-I src/tux_framework_gpu`): `runtime`, `kernels`, `operators`, `inference`, `facade` | symlink → `../tux-framework/src/tux_framework_gpu` |
| `src/tuxwarpd/` | Código propio del consumidor `tuxwarpd` (`core`, `hardware`, `platform`, `protocols`, `transport`, `integration`, `daemon`, `main.mojo`) | local |
| `tux-framework/` | Repositorio canónico del framework: `src/`, `tests/`, `tools/ci/`, `scripts/`, `docs/`, `examples/`, `plugins/`, `sdk/`, `rules/`, `skills/` | symlink → `../lib_mojo/tux-framework` |
| `.trae/rules/arquitectura-tux-framework.md` y `.trae/skills/mojo-tux-framework-*` | Mapa y skills del framework enlazados al repositorio canónico | symlinks gestionados por `tools/fetch_deps.py` |

Reglas de integración:

- Los enlaces de `src/` y `.trae/` los mantiene `tools/fetch_deps.py` (idempotente). **Prohibido copiar** las fuentes del framework dentro de `tuxwarpd`: fuente única de verdad.
- Los cambios en el framework se realizan en `tux-framework/` (repositorio canónico) y quedan visibles por los enlaces; no sustituir un symlink por una copia local.
- Include paths oficiales: `-I src/tux_framework_common -I src/tux_framework_gpu -I src` (más `-I .` si se importan `plugins.*` o `examples`). Modo Mojo-only (sin MAX): `-I src/tux_framework_common -I src`.
- Grafo acíclico: `tux-framework → tux_framework_common`; `tux_framework_gpu → max.* + tux_framework_common`; `tux_framework_gpu` **nunca** importa `tux-framework`; `tux-framework`/`tux_framework_common` **nunca** importan `max.*`.
- **Cero acoplamiento al consumidor en el framework:** prohibido nombrar `tuxwarpd`, `EtherTux`, `EtherCAT`, `tuxwarp_*`, `TUXWARP*`, `TUXWARPD_*`, `ET_FEC_*` en `src/` y `tests/` del framework; las referencias de procedencia histórica solo se permiten en `docs/`. Lo específico del producto vive en `src/tuxwarpd/`.
- **Compatibilidad por valores:** si `tuxwarpd` depende de un ABI o de constantes numéricas (p. ej. modos FEC 0/1/2), el framework conserva valores y layout exactos y usa nombres neutros.
- **CRC del protocolo:** la PDU EtherTux usa **CRC-32C/Castagnoli** (los MCUs objetivo con PHY W5500/W6100/W6300 tienen CRC-32C por hardware y memoria/CPU limitadas); el camino caliente usa `CrcPlan.from_caps` (instrucción CRC32 en SSE4.2/ARM). EtherCAT delega el FCS en la NIC/PHY y su WKC no es un CRC; no se calcula CRC software para EtherCAT.
- **Núcleo aislado (TuxCoreRT v0.4):** `DaemonConfig` añade `ISOLATED_CORE=auto|<N>` y `ISOLATED_CORE_ALL_THREADS=auto|yes|no`. La integración vive en el framework (`tux_framework/ipc/corert` y `tux_framework/rt/corert`, clase `CorertSession`): si el socket `TUXCORERT_SOCKET` (por defecto `/run/tuxcorertd.sock` con descubrimiento `/var/run` y `/tmp`) está disponible, adquiere el lease (`ACQUIRE`), consulta `COREINFO` cuando el núcleo es explícito y fija afinidad a todos los hilos reales del núcleo físico con `pin_to_cpus` (o solo al principal si se desactiva), reutilizando `rt.policy`; `main.mojo` solo invoca `acquire`/`bind_rt`/`close` pasando `"tuxwarpd"` como app name. Sin broker se degrada al plan local de tux-framework y al parar se libera el lease (`RELEASE`).

## Estructura del port Mojo de `tuxwarpd` (`src/tuxwarpd/`)

Port Mojo 1.3 portable Linux/macOS × todas las ISA de tux-framework del daemon de tiempo real. Lo genérico se promueve a tux-framework (`tux_framework/net/raw_l2`, `tux_framework/rt/tdma`, `tux_framework/storage/resilience`, `tux_framework/ipc/corert` y `tux_framework/rt/corert`); EtherTux/EtherCAT y lo propio del producto viven aquí. El mapa detallado de módulos y símbolos está en `.trae/rules/arquitectura-tuxwarpd.md`.

| Carpeta | Contenido |
|---|---|
| `core/` | `types`, `clock`, `protocol_select`, `kernel_features`, `resilience` |
| `hardware/` | `hwaccel` (CRC-32C/Castagnoli de la PDU EtherTux con plan hardware `CrcPlan.from_caps` vía `hardware_crc_plan`/`crc32c_plan`; GF/FEC/crypto sobre tux-framework; clasificación de placa), `power` |
| `platform/` | `net_backend`, `net_probe` (el protocolo/cliente TuxCoreRT y la sesión de núcleo aislado se consumen de tux-framework: `tux_framework/ipc/corert` y `tux_framework/rt/corert`) |
| `protocols/ethertux/` | `types`, `frame` (PDU con CRC-32C), `fec`, `qos`, `sched`, `esm`, `sync`, `topology`, `mbx`, `flowagg`, `frm`, `aalid` (candidato por CRC-32C), `master`, `slave` |
| `protocols/ethercat/` | `types`, `frame`, `dc`, `mailbox`, `master`, `ec_master` (el FCS Ethernet lo calcula la NIC/PHY; el WKC no es CRC) |
| `transport/` | `transport` (trait `Transport`, `LoadBalanceAlgo`, `MultiNicRouter`), `multi_transport` (pool multi-NIC/multi-protocolo con balanceo y failover), `transport_ethertux`, `transport_ethercat` |
| `integration/` | `bridge` |
| `daemon/` | `config`, `shm_region`, `control` (UDS + `SCM_RIGHTS`), `signals` (`StopWatcher` self-pipe), `heartbeat`, `topology` |
| `main.mojo` | ejecutable del daemon (`--check`, `--once`, `--version`, `--help`, config INI; lease de núcleo aislado con TuxCoreRT y afinidad SMT con `pin_to_cpus`, RT/energía y parada limpia) |
| `tests/unit/` | `test_tuxwarpd_core`, `test_tuxwarpd_protocols`, `test_tuxwarpd_transport` |
| `tests/integration/` | `test_daemon_privileged.py` (E2E del daemon como root) |
| `tests/` | `run_privileged_tests.py` (ejecuta como root todas las suites `test_*.mojo` y pruebas `test_*.py`) y `privileged.py` (configuración común: `ROOT_PASSWORD` desde `tests/root_password.env`, `sudo -S` por stdin) |
| `bench/` | `bench_tuxwarpd.mojo` (PDU EtherTux, datagrama EtherCAT, CRC HW/CLMUL, FEC RS, router multi-NIC) |

## Mapa de Arquitectura (Consulta Obligatoria)

Antes de modificar cualquier archivo bajo `src/`, `tests/`, `bench/` o `docs/`:

1. **Consultar** `.trae/rules/arquitectura-tuxwarpd.md`: mapa del proyecto (componentes, raíces, include paths, funcionalidades y símbolos por carpeta de `src/tuxwarpd/`, checklist obligatorio de máximo aprovechamiento §3, flujo de decisión, pruebas y compuertas).
2. **Consultar** `.trae/rules/arquitectura-tux-framework.md`: mapa de componentes y capas del framework (`tux-framework`, `tux_framework_common`, `tux_framework_gpu`), funcionalidades y símbolos por módulo, modos de uso y checklist §3.
3. **Mantener ambos mapas actualizados en el mismo cambio**: `arquitectura-tuxwarpd.md` ante cualquier alta/baja/movimiento/renombrado de módulo, símbolo público, carpeta, suite, comando o configuración de `tuxwarpd`; `arquitectura-tux-framework.md` (en el repositorio canónico `tux-framework/`) ante cambios del framework. Un cambio que modifica la arquitectura sin actualizar su mapa se considera incompleto.
4. **Cumplir el checklist de máximo aprovechamiento** de `arquitectura-tuxwarpd.md` §3 y `arquitectura-tux-framework.md` §3: portabilidad Linux/macOS × todas las arquitecturas soportadas, máximo rendimiento, resiliencia absoluta, tiempo real determinista cuando se requiera, reutilización total y verificación/documentación en el mismo cambio.
5. Si el cambio afecta a funcionalidades o API, actualizar también manuales, especificación, `MODULARIZACION-TUX-FRAMEWORK.md` y guías en `tux-framework/docs/` (cuando sea del framework) y el mapa/proyecto (cuando sea de `tuxwarpd`).

## Protocolo Obligatorio Antes de Implementar

Antes de escribir código para cualquier funcionalidad nueva:

1. **Inventariar:** buscar en las tres raíces (`src/tux_framework`, `src/tux_framework_common`, `src/tux_framework_gpu`) si la capacidad ya existe (funciones, tablas, catálogos, constantes, ABI). Herramientas: `Grep`, `Glob` y lectura de los `BUILD.toml`/`__init__.mojo` de cada capa.
2. **Reutilizar:** si existe, usarla tal cual; no se crea una segunda versión.
3. **Adaptar/ampliar:** si existe parcialmente, extender la implementación existente (parámetro, método, variante en el catálogo) manteniendo compatibilidad.
4. **Crear solo si falta:** si no existe, crear en la capa que corresponda; nunca duplicar en otra raíz ni en `src/tuxwarpd/`.
5. **Verificar ausencia de duplicados:** si aparece una copia previa, eliminarla y consolidar en la canónica.
6. **Preparar la capacidad al máximo:** aplicar el checklist de `arquitectura-tux-framework.md` §3 (portabilidad total, máximo rendimiento, resiliencia absoluta, RT determinista cuando aplique, reutilización total).

Capacidades que **no** deben reimplementarse (ya existen en tux-framework):
- CRC: 112 variantes en `tux_framework/crc` (incluye CRC-32C y CRC-32/IEEE).
- Criptografía: `tux_framework/crypto` (AES-NI/VAES/AES-soft, GHASH, SHA, DRBG).
- Relleno/copia SIMD: `Buffer.fill` / `Buffer.copy_from`.
- Anillo SPSC y ABI SHM: `tux_framework/ipc/shm_channel`; servidor UDS/credenciales `ipc/uds_server`; página SHM por fichero `ipc/shm_page`; cliente UDS/`SCM_RIGHTS` `ipc/uds_client`.
- Reloj calibrado, histograma y watchdog: `tux_framework/rt/fastclock`.
- FEC GF(2⁸)/Reed-Solomon: `tux_framework_common/integrity/fec`.
- Planificador asíncrono determinista y reactores: `tux_framework/exec/{reactor,executor,coro_ops}` (no crear bucles de eventos ni anillos paralelos).
- Despacho/coste/especialización/fusión SIMD: `tux_framework/dispatch/{table,cost,specialization,fusion,registry}`.
- Detección y capacidades: `tux_framework/sys/{cpuid,devicetree,hwcaps,topology,power,fs,datapath,tuning}` y `core/runtime`; ajuste de kernel (cgroup/IRQ/governor/C-states/THP/RT) en `sys/tuning`.
- Señales de parada y logging: `tux_framework/sys/{signals,log}` (`StopWatcher`/`Logger`).
- Memoria de alto rendimiento: `tux_framework/memory/{pool,zerocopy}` + `tux_framework_common/memory/{buffer,arena}`.
- Concurrencia sin bloqueo: `tux_framework/exec/queue` (`MpmcQueue`/`SeqLock`/`SnapshotAB`), `Event` atómico, `Atomic`.
- Política/tiempo real: `tux_framework/rt/{policy,sched,fastclock}` y `tux_framework/exec/executor`.
- Códec de tramas y CRC combinado: `tux_framework/wire/pdu_codec`.
- Sockets L2 crudos portables (Linux `AF_PACKET` / macOS BPF): `tux_framework/net/raw_l2`.
- Primitivas TDMA (`TokenBucket`, `TdmaCycle`): `tux_framework/rt/tdma`.
- Almacenamiento resiliente (WAL, golden image): `tux_framework/storage/resilience`.
- Broker de núcleos TuxCoreRT v0.4: `tux_framework/ipc/corert` (POD de 704 B + `CorertClient` UDS) y `tux_framework/rt/corert` (`CorertSession`: lease de núcleo aislado, `COREINFO` SMT, `pin_to_cpus` y `bind_rt`).

## Restricciones Innegociables

| Categoría | Prohibido | Obligatorio / Alternativa |
|---|---|---|
| **Sintaxis base** | `fn`, `let`, `alias` (sin `comptime`), `enum`/`union` como nombres de variable | `def`, `var`, `comptime` |
| **Modismos 1.3** | `StringSlice`, `.Some`/`.None`, `@parameter`, `@__copy_capture`, `@__move_capture`, `capturing` | `StringSpan` inmutable, `.some`/`.none`, listas de captura `{var x}`, `thin` |
| **Memoria y punteros** | `AnyOrigin`, `UnsafeAnyOrigin`, `.as_unsafe_any_origin()`, `rebind` | Seguimiento de origen explícito (*interior origins*), `unsafe_bitcast` / `cast` |
| **Texto prestado** | Poseer `String` cuando basta prestar | `StringSpan` en fronteras; `String` solo donde haya que poseerlo |
| **Asignación dinámica** | `malloc`/`free` y asignaciones implícitas en `discover()`/`resolve()`/ejecución | `Array[T, N]` de tamaño fijo, `ArenaAllocator`, `BufferPool` |
| **C en runtime** | `malloc`, `calloc`, `realloc`, `free`, `aligned_alloc`, `posix_memalign` en drivers/hooks/templates | CI lo verifica con `tools/ci/check_no_malloc.py` |
| **Advertencias C** | Dejar warnings sin resolver | Todo `.c`/`.h` compila limpio con `-std=c23 -Wall -Wextra -Werror -Wpedantic` |
| **Errores** | `abort` fuera de invariante rota | `HalError`/`HalErrorKind` tipado; adaptadores degradan devolviendo `False` o lanzando `HalError` |
| **Dispatch** | `DispatchTable` sin `freeze()`, añadir slots fuera de `_build_table()`, dispatch por variable de entorno | Tabla congelada en `discover()`; resolución sin consultas al sistema ni ramas de ISA en caliente |
| **Estados** | Constantes `comptime` o enteros mágicos para dominios cerrados | `enum`/`union` en `tux_framework_common/contracts` o en la capa que corresponda |
| **FFI / C** | Lógica de protocolo en C o saltarse los shims | FFI aislado vía `external_call`; el resto, Mojo nativo |

- **Determinismo, alineación y WCET explícitos:** todo cambio debe indicar si afecta al determinismo, a la alineación de caché (objetivo: 64 B en descriptores/buffers; 128 B en Apple Silicon) o al peor tiempo de ejecución. `DispatchSlot.resolve` debe mantenerse ≤ 5 µs/op (medido ~8 ns/op), sin asignaciones.
- **Compilación selectiva y `-O3`:** toda compilación fija `-O3` explícito. Mojo 1.3 elabora en programa completo y solo emite lo alcanzable desde `main`; no introducir efectos de importación que arrastren subsistemas no usados (`tools/ci/check_selective_compile.py`).
- **Frontera de corrutinas:** `__async`/`__await`/`Coroutine` (y los futuros `async`/`await`) solo pueden existir en código de `src/tux_framework/exec/coro_ops.mojo` (marcado `[FRONTERA DE MIGRACIÓN]`) y en el consumo/documentación de `exec/executor.mojo`. Las fachadas estables son `HalExecutor`, `Executor`, `Event`, `Task[T]`, `Stream`, `CommandGraph`, `await_event`/`await_join`/`await_race` y `run_await_*`.

## Alcance Multiplataforma y Multiarquitectura (Obligatorio)

**Toda funcionalidad nueva o modificada de tux-framework debe ser para Linux y macOS y usar todas las arquitecturas soportadas por el framework.**

- **Sistemas operativos:** Linux y macOS. Las rutas específicas se aíslan con `CompilationTarget.is_linux()`/`is_macos()` (o `io_os_*`) y un fallback portable equivalente (`io_uring`→`epoll`→`busy`, `kqueue`→`busy`, `pin_to_cpu`/`pin_to_cpus`/`mlock_all`/QoS en macOS).
- **Arquitecturas:** `x86_64`, `ARM64` (Linux y Apple Silicon), `RISC-V 64` y `LoongArch64`; GPU MAX `nvidia`/`amd`/`apple`. Los intrínsecos dependientes de ISA se seleccionan en tiempo de compilación (`comptime if CompilationTarget.is_*()`), nunca con ramas de ISA en caliente.
- **Degradación segura:** si un intrínseco o syscall no existe, la ruta genérica produce el mismo resultado lógico sin `abort`.
- **Verificación:** pruebas con guardas `comptime if CompilationTarget.is_macos()`/`is_linux()`/`is_x86()`/`is_arm()`/`is_riscv()` y comprobación de emisión de IR cruzada con `mojo build --emit llvm --target-triple {aarch64-unknown-linux-gnu,arm64-apple-macos14,riscv64-unknown-linux-gnu}`.

## Tiempo Real Duro y Blando (`tux_framework/rt`)

Todo el soporte de tiempo real vive en `src/tux_framework/rt/` y separa **política** (`policy.mojo`) de **mecanismo** (`sched.mojo`, `fastclock.mojo`, `sys/power.mojo`).

- **Tiempo real duro (`RtMode.hard`):** solo en Linux con kernel RT (`PREEMPT_RT` o nivel pleno) y plan con núcleos RT reservados. Exige `SCHED_FIFO`, afinidad al núcleo RT y `mlockall`; si cualquiera falla, `bind_current`/`bind_rt` degradan a `RtMode.soft` con `degraded=True`. Nunca declarar `hard` sin soporte real del kernel.
- **Tiempo real blando (`RtMode.soft`):** disponible en Linux estándar y macOS (QoS `USER_INTERACTIVE`, sin afinidad ni `mlockall`). Medición con `TscClock`, `LatencyHistogram` y `Watchdog`.
- **Política de núcleos y prioridades:** `plan_cores` reserva núcleos RT si N ≥ 3 y un núcleo dedicado al ciclo de control si N ≥ 5; respeta `isolcpus`; nunca asigna CPU 0 a RT. `RtClass` asigna prioridades POSIX 1..99.
- **Reutilización obligatoria:** usar `sys.power`, `sys.fs`, `sys/tuning`, `rt.sched`, `rt.fastclock`, `rt.policy` y `rt/corert`; no duplicar parsers de versión/CPU ni wrappers FFI. El broker de núcleos TuxCoreRT v0.4 es genérico y vive en `tux_framework/{ipc,rt}/corert`; solo los brokers específicos del producto pertenecen a `tuxwarpd` (pueden usar `ipc/uds_client`/`ipc/uds_server`).
- **Sin asignación dinámica** en la ruta de política (`CpuList`/`CorePlan` con `Array[UInt32, MAX_CPU_IDS]` fijos; `bind_*` nunca lanza).

## Activación Obligatoria de Skills

Al crear, editar, depurar o revisar código `.mojo`, carga y aplica la skill correspondiente antes de escribir la primera línea:

| Tarea | Skill obligatoria |
|---|---|
| Cualquier archivo `.mojo`, sintaxis o revisión | `mojo-syntax` |
| Migración o sintaxis heredada (<=1.1) | `mojo-1-3-migration-and-idioms` |
| Diseño de structs/traits/APIs públicas | `mojo-api-design` |
| Pruebas con `std.testing` / `TestSuite` | `mojo-testing` |
| Antes de cerrar un cambio en `.mojo` | `mojo-idiomatic-review` |
| Rendimiento, SIMD, benchmarks, WCET | `mojo-extreme-optimization` y `mojo-simd-extreme` |
| GPU / MAX / kernels | `mojo-gpu-fundamentals` |
| Interoperabilidad o ABI C desde Mojo | `mojo-c-ffi` |
| Depuración de errores de compilación/tests/runtime | `mojo-debug-flow` |

Skills propias de tux-framework (en `.trae/skills/mojo-tux-framework-*/SKILL.md`, copiadas del repositorio canónico; activación prioritaria para su dominio):

| Tarea | Skill tux-framework |
|---|---|
| Arquitectura, ubicación de código, modos y reglas | `mojo-tux-framework-overview` |
| API pública, `Config`, `HalError` y degradación | `mojo-tux-framework-api` |
| Capacidades, sondas, SoC y fixtures | `mojo-tux-framework-capabilities` |
| Portabilidad Linux/macOS y arquitecturas soportadas | `mojo-tux-framework-multiarch` |
| Dispatch, `CostModel`, KSC y fusión | `mojo-tux-framework-dispatch` |
| Memoria, arenas, `BufferPool` y zero-copy | `mojo-tux-framework-memory` |
| Motor asíncrono, reactor, `HalExecutor` y corrutinas | `mojo-tux-framework-async` |
| GPU MAX, inferencia y GPU nativa | `mojo-tux-framework-gpu-max` |
| Plugins (`plugin.toml`, hooks, loader, bridge) | `mojo-tux-framework-plugins` |
| ABI C23 de plugins y versionado | `mojo-tux-framework-c23-abi` |
| Pruebas, KAT, `constant_time`, modos y CI | `mojo-tux-framework-testing` |
| Benchmarks, WCET, tiempo real y calibración | `mojo-tux-framework-performance` |
| Pixi, scripts, MCP, SDK y trazabilidad | `mojo-tux-framework-tooling` |
| Diagnóstico y errores frecuentes | `mojo-tux-framework-debugging` |

## Toolchain y Comandos Permitidos

El proyecto se ejecuta con el entorno Pixi del workspace (nunca dependas de `mojo` global):

```bash
# tuxwarpd (raíz del workspace)
pixi run fetch-deps            # tools/fetch_deps.py: enlaza tux-framework, regla y skills en src/ y .trae/
pixi run build                 # mojo build -O3 del daemon -> build/tuxwarpd
pixi run test                  # tools/run_tests.py: 54 suites del framework + 3 suites propias (tests/)
pixi run test-privileged       # ejecuta TODAS las pruebas de tests/ como root con tests/root_password.env
pixi run bench                 # bench/bench_tuxwarpd.mojo: rutas críticas (ns/op y MB/s)
pixi run format                # mojo format de las rutas del proyecto
pixi run doc-gate              # mojo doc --diagnose-missing-doc-strings

# Ejecución directa con los include paths de tux-framework
pixi run mojo run -O3 -I src/tux_framework_common -I src/tux_framework_gpu -I src archivo.mojo
pixi run mojo build -O3 -I src/tux_framework_common -I src/tux_framework_gpu -I src -o build/app archivo.mojo

# Compuertas del framework (desde tux-framework/)
cd tux-framework
pixi run check                 # check_no_malloc, check_abi_versions, check_traceability, check_selective_compile (-O3)
pixi run test                  # 54 suites TestSuite (25 unit + 6 kat + 12 integration + 5 arch + 4 constant_time + 1 conformance + 1 performance)
pixi run test-modes            # Mojo-only / MAX-only / combinado (3 modos)
pixi run build                 # ejemplos + driver C23 del plugin
pixi run sdk                   # empaqueta sdk/ (requiere build)
pixi run bench                 # matriz de benchmarks
```

- **No existe** `mojo test`, `mojo check` ni `mojo fmt` en Mojo 1.3. Los tests se ejecutan con `mojo run` sobre `TestSuite`; el formateador es `mojo format`.
- Nunca uses rutas absolutas de máquina en imports ni en código del framework.

## Servidores MCP (`.trae/mcp.json`)

**Obligatorio:** usa los servidores MCP declarados en `.trae/mcp.json` para toolchain, documentación oficial y catálogo de tins. No sustituyas una herramienta MCP disponible por un comando de shell equivalente.

| Servidor | Transporte | Uso obligatorio / herramientas |
|---|---|---|
| `project.mojo` | stdio (`start_mojo_mcp.sh` → `.trae/mcp/mojo_server.py`, perfil `tuxwarpd + tux-framework`) | Toolchain y calidad del workspace: `workspace_info`, `env_check`, `mojo_version`, `pixi_tasks`, `run_task`, `run_command`, `mojo_run`, `mojo_build`, `mojo_fmt`, `run_tests` (categorías del framework + `tuxwarpd`/`all`), `run_checks`, `doc_gate`, `read_file`, `write_file`, `list_dir`, `search_text`. Acepta rutas del workspace y del framework enlazado (sigue los symlinks). Timeouts fijados en `mcp.json`: `MOJO_MCP_TIMEOUT=900`, `MOJO_MCP_LONG_TIMEOUT=3600`, `RUN_MCP_TIMEOUT_MS=900000`, `START_MCP_TIMEOUT_MS=300000`. |
| `Modular MCP` | HTTP (`https://mojo-mcp.modular.com/mcp/`) | Verificación de APIs y sintaxis oficial de Mojo 1.3 / MAX: `docs_search`, `docs_list`, `docs_get`, `docs_get_api`, `docs_xrefs`, `docs_check_imports`, `docs_examples`, `docs_changelog`, `docs_meta`. Consultarla antes de introducir símbolos nuevos o dudar de un idiom. |
| `Mojo shelf` | HTTP (`https://mojoshelf.org/mcp`) | Evaluación de tins (bibliotecas Mojo) externos: `search_tins`, `tin_info`, `usage_example`. Preferir siempre `tux-framework` y `std.*`; proponer un tin solo si no existe la capacidad y justificarlo. |

- Flujo esperado: `project.mojo` para compilar, ejecutar suites/compuertas/bench, tareas Pixi y operaciones de archivos; `Modular MCP` para contrastar API/sintaxis oficial; `Mojo shelf` solo para valorar dependencias externas.
- Para tareas privilegiadas (`test-privileged`) y benchmarks, usar `project.mojo` (`run_task`/`run_tests`) o `pixi run` según disponibilidad del entorno.

## Pruebas y Validación

- Toda suite Mojo usa `std.testing.TestSuite` con `TestSuite.discover_tests[__functions_in_module()]().run()` y funciones `test_*` marcadas `raises`.
- Categorías obligatorias: `tests/unit`, `tests/kat`, `tests/integration`, `tests/constant_time`, `tests/conformance`, `tests/arch`; benchmarks en `tests/benchmark`.
- **KAT obligatorio** por operación o backend nuevo; si añades aceleración, añade comparativa contra la referencia CPU.
- **Tiempo constante:** toda operación criptográfica/CRC debe tener prueba en `tests/constant_time/` (criterio estricto `p99 − p50 < 1 %` en entorno aislado; en host compartido, independencia del contenido por mínimo/mediana).
- **Pruebas con privilegios de root:** toda la configuración vive en `tests/privileged.py` (variable `ROOT_PASSWORD` en `tests/root_password.env`, `chmod 600` e ignorado en `.gitignore`; override con `TUXWARPD_ROOT_PASSWORD_FILE`; contraseña solo por stdin con `sudo -S`). `pixi run test-privileged` ejecuta `tests/run_privileged_tests.py`, que eleva automáticamente **todos los tests propios**: compila las suites Mojo `tests/**/test_*.mojo` AOT como usuario (para no escribir `build/` como root), las ejecuta como root y ejecuta las pruebas Python `tests/**/test_*.py` (que usan el mismo config, p. ej. `test_daemon_privileged.py` con `build/tuxwarpd --check`/`--once`, `TUXWARPD_PRIV_CONFIG` para NICs reales y `TUXWARPD_REBUILD=1` para forzar compilación). Cualquier test nuevo bajo `tests/` queda cubierto automáticamente. No forma parte de `pixi run test` para no requerir contraseña en CI.
- **Compuertas obligatorias antes de cerrar un cambio en el framework** (desde `tux-framework/`):
  ```bash
  pixi run check          # check_no_malloc, check_abi_versions, check_traceability, check_selective_compile
  pixi run test           # 54 suites Mojo (25 unit, 6 kat, 12 integration, 5 arch, 4 constant_time, 1 conformance, 1 performance)
  pixi run test-modes     # 3 modos de consumo (Mojo puro / común / MAX)
  pixi run build && pixi run sdk   # si tocas C, ABI o ejemplos
  ```
- Para pruebas de sondas usa fixtures en `tests/fixtures/`; no dependas de hardware concreto salvo guardas `comptime if` o condicionales de disponibilidad.
- No debilites ni marques como omitidos tests para hacerlos pasar; corrige el contrato o el código.
- Si `format`, `test` o cualquier compuerta fallan, detente y activa `mojo-debug-flow`.

## Trampas Conocidas de Mojo 1.3 (evitarlas en cambios)

| Error / síntoma | Regla práctica |
|---|---|
| `cannot be implicitly copied, ... ImplicitlyCopyable` | Transferir con `^` o `.copy()`; no añadir `ImplicitlyCopyable` si el struct tiene `Array`/`String` |
| `cannot materialize comptime value of type 'Array[...]'` | Recorrer tablas `comptime` con `comptime for` (ver `DT_RULES`) |
| `register passible value ... can not be captured by 'mut'` | Capturar punteros como `imm` en closures |
| `unqualified access to struct parameter 'T'` | Usar `Self.T` en campos y firmas |
| `trait method with a return type must not use 'pass'` | Usar `...` en métodos requeridos de traits |
| `cannot call function that may raise ...` | Añadir `raises` o `try/except` (incluye `Int(String)` y `assert_*`) |
| `Int and UInt do not conform to DevicePassable` | En kernels MAX usar `Int32`/`Uint32`/`Float32` |
| `List[T]` sin `.sort()` | Usar `Array` fijo u ordenación manual |
| Variable llamada `ref` | Renombrar (`expected`, `resultado`) |

## Documentación y Trazabilidad

- `.trae/rules/arquitectura-tuxwarpd.md`: mapa vivo de arquitectura y funcionalidades de `tuxwarpd`; **consultar antes de tocar código y actualizar en el mismo cambio**.
- `.trae/rules/arquitectura-tux-framework.md`: mapa vivo del framework enlazado (repositorio canónico `tux-framework/`); actualizar allí cuando el cambio sea del framework.
- `tux-framework/docs/ESPECIFICACION-FRAMEWORK-TUX-HETEROGENEO.md`: fuente de requisitos (Anexos A–D).
- `tux-framework/docs/MANUAL-DESARROLLO-TUX-FRAMEWORK.md`: manual de programación; actualizar con toda API pública nueva o cambio de flujo.
- `tux-framework/docs/MANUAL-FUNCIONALIDADES-TUX-FRAMEWORK.md`, `tux-framework/docs/MODULARIZACION-TUX-FRAMEWORK.md`: catálogo funcional y separación en componentes.
- `tux-framework/docs/guides/{multiarch,accelerators,plugins,crypto}.md`: guías operativas por dominio.
- `tux-framework/docs/diagrams/*.mmd`: fuentes Mermaid; no incrustar diagramas sin su `.mmd`.
- `tux-framework/tools/ci/check_traceability.py` exige rutas, imports resueltos y ausencia de sintaxis obsoleta (`fn`, `UnsafePointer`, `@always_inline`, `@noinline`, `@parameter`, `__del__`, `InlineArray`).
- Los cambios de `src/tuxwarpd/` siguen `.trae/rules/karpathy-guidelines.md` (cambios quirúrgicos, sin sobreingeniería).

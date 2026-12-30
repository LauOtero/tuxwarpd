# Mapa de Arquitectura de tuxwarpd (consulta rápida)

> **Integración en este workspace (`tuxwarpd`)**
>
> - `tuxwarpd` es **consumidor** del framework universal `tux-framework`; sus fuentes propias viven en `src/tuxwarpd/` y las del framework están enlazadas en `src/tux_framework`, `src/tux_framework_common` y `src/tux_framework_gpu` → `../tux-framework/src/*` (gestionado por `tools/fetch_deps.py`). No duplicar ni copiar fuentes del framework.
> - El repositorio canónico del framework es `tux-framework/` (enlace a `../lib_mojo/tux-framework`): allí viven `tests/`, `tools/ci/`, `scripts/`, `docs/`, `examples/`, `plugins/` y `sdk/`. Su mapa de arquitectura es `.trae/rules/arquitectura-tux-framework.md` (enlace al del framework) y las reglas del workspace están en `.trae/rules/project.md`.
> - Include paths oficiales: `-I src/tux_framework_common -I src/tux_framework_gpu -I src` (más `-I .` si se importan `plugins.*` o `examples`). Modo Mojo-only (sin MAX): `-I src/tux_framework_common -I src`. Toda compilación fija `-O3`.
> - Comandos del workspace: `pixi run fetch-deps|build|format|test|test-privileged|bench|doc-gate` (ver §5). Las compuertas del framework se ejecutan desde `tux-framework/`.

**Propósito:** referencia única y de lectura rápida de la arquitectura y de las funcionalidades por carpeta/módulo de `tuxwarpd` (capa de aplicación sobre `tux-framework`). Consúltala **antes de cualquier modificación en `src/tuxwarpd/`, `tests/`, `bench/` o `tools/`**, aplica el **checklist obligatorio de máximo aprovechamiento (§3)** y **mantenla actualizada** en el mismo cambio (ver `.trae/rules/project.md`).

Versión `0.1.0` · ABI de plugins `1` · Mojo 1.3 · MAX 26.8 · Linux/macOS · `x86_64` · ARM64 (Linux y Apple Silicon) · RISC-V 64 · LoongArch64 · 3 suites propias Mojo + 1 E2E privilegiada · 54 suites del framework.

---

## 1. Componentes, raíces e include paths

| Componente | Carpeta física | `-I` | Paquetes importables | Dependencias |
|---|---|---|---|---|
| Común del framework (runtime-agnóstico) | `src/tux_framework_common/` | `-I src/tux_framework_common` | `contracts`, `memory`, `integrity` | solo `std.*` |
| HAL Mojo nativo del framework | `src/tux_framework/` | `-I src` | `core`, `sys`, `memory`, `exec`, `dispatch`, `plugin`, `backend`, `crc`, `crypto`, `ipc`, `rt`, `wire`, `net`, `storage`, `gpu`, `api` | `tux_framework_common` |
| MAX/GPU/inferencia del framework | `src/tux_framework_gpu/` | `-I src/tux_framework_gpu` | `runtime`, `kernels`, `operators`, `inference`, `facade` | `max.*`, `tux_framework_common` |
| Código propio de `tuxwarpd` | `src/tuxwarpd/` | (incluido por `-I src`) | `tuxwarpd` | framework enlazado; **nunca** `max.*` directo salvo ruta GPU |
| Contratos/implementación de protocolos propios | `src/tuxwarpd/protocols/{ethertux,ethercat}/` | (incluido por `-I src`) | `tuxwarpd.protocols.*` | framework (`crc`, `crypto`, `rt.tdma`, `net.raw_l2`, `integrity.fec`) |
| Pruebas propias | `tests/{unit,integration}/` | — | — | `tuxwarpd` + framework |
| Benchmark propio | `bench/bench_tuxwarpd.mojo` | — | — | `tuxwarpd` + framework |
| Herramientas del workspace | `tools/{fetch_deps.py,run_tests.py}` | — | — | Python 3.14+ |

Grafo acíclico obligatorio del framework: `tux-framework → tux_framework_common`; `tux_framework_gpu → max.* + tux_framework_common`; `tux_framework_gpu` **nunca** importa `tux-framework`; `tux-framework`/`tux_framework_common` **nunca** importan `max.*`. `tuxwarpd` consume el framework y **no introduce acoplamiento del framework a nombres del producto**.

Reglas de enlace: los symlinks de `src/` y `.trae/` los mantiene `tools/fetch_deps.py` (idempotente). Los cambios del framework se realizan en el repositorio canónico `tux-framework/`, nunca en una copia local.

Compilación selectiva: Mojo 1.3 elabora en programa completo y solo emite lo alcanzable desde `main`; las tablas `comptime` no usadas no se materializan. Toda compilación fija `-O3` (verificado en el framework por `tux-framework/tools/ci/check_selective_compile.py`).

---

## 2. Funcionalidades de `tuxwarpd` por carpeta

### 2.1 `src/tuxwarpd/core/` (dominio y arranque)

| Módulo | Responsabilidad / símbolos clave |
|---|---|
| `core/types.mojo` | Constantes y tipos de dominio: `VERSION=0.1.0`, `VERSION_MAJOR/MINOR/PATCH`, `ABI_VERSION`, `CACHE_LINE_BYTES`, `LATENCY_TARGET_NS`, `MAX_CPUS`, `MAX_EVENTS`, `MAX_NICS`, `EVENT_PAYLOAD_BYTES`; enums `BenchmarkMode`, `Platform`, `ProtocolKind`, `ProtocolSpec` (`auto`/`ethertux`/`ethercat`/`hybrid`), `TopologyMode`; structs `EventRecord`, `Metrics`, `empty_event_record`, `empty_metrics`, `i64_to_u64`, `u64_to_i64` |
| `core/clock.mojo` | `FastClock` (reloj monotónico calibrado sobre `tux_framework.rt.fastclock.TscClock`; `init_calibrated`, `now_ns`) y `timestamp_ns`; sin coma flotante en caliente |
| `core/kernel_features.mojo` | `KernelFeatures` (`probe`, `summary`): detecta RT del kernel y capacidades relevantes para el daemon sobre `sys.power`/`rt.policy`/`rt.sched` |
| `core/protocol_select.mojo` | `ETHERTYPE_ETUX`, `ETHERTYPE_ECAT`, `ProtocolPort`, `protocol_default`, `protocol_from_string`, `protocol_from_env`, `protocol_name`, `demux_ethertype` |
| `core/resilience.mojo` | `Snapshot` / `SNAPSHOT_RETRIES` / `snapshot_header_bytes` sobre `tux_framework.exec.queue.SnapshotAB` y re-export de WAL/golden de `tux_framework.storage.resilience` |

### 2.2 `src/tuxwarpd/hardware/` (aceleración y energía)

| Módulo | Responsabilidad / símbolos clave |
|---|---|
| `hardware/hwaccel.mojo` | `HwCaps.probe()`, `classify_board`, `detect_sbc`; **CRC-32C/Castagnoli** de la PDU EtherTux con plan hardware `CrcPlan.from_caps`: `hardware_crc_plan`, `crc32c_plan`, `crc32c_two_segments`, `crc32c` (referencia), `crc32_ieee`, `crc32_ieee_plan`; GF/FEC y self-test cripto sobre `tux-framework` (`gf8_mul`, `gf8_inv`, `fec_encode`, `fec_decode`, `fec_mode_dims`, `fec_overhead_percent`, `crypto_self_test_post`) |
| `hardware/power.mojo` | Política de energía y bloqueo de C-states: `DmaLatencyHandle` (`acquire`, `release`, `armed`; `/dev/cpu_dma_latency`), `governor`, `set_governor`, `disable_turbo`, `turbo_is_disabled`, `rt_throttling_active`, `max_safe_rt_threads` |

> **CRC del protocolo:** la PDU EtherTux usa **CRC-32C** (`CrcAlgorithm.crc_32_iscsi`) porque los MCUs objetivo (STM32 + PHY W5500/W6100/W6300) disponen de CRC-32C por hardware y memoria/CPU limitadas. EtherCAT no calcula CRC en software: el FCS Ethernet lo pone la NIC/PHY y el WKC es un contador de trabajo.

### 2.3 `src/tuxwarpd/platform/` (red y backend)

| Módulo | Responsabilidad / símbolos clave |
|---|---|
| `platform/net_backend.mojo` | `NetBackend` (enum), `NetBackends`, `backend_name`, `is_supported`, `select`, `degrade`, `supported_mask`, `probe as probe_net_backend`; detección de sockets/disponibilidad por SO sin abortar |
| `platform/net_probe.mojo` | `DriverType`, `NetCapabilities`, `driver_caps`, `probe_interface`, `classify_nic`, `probe_nic_type` (clasificación EtherCAT/EtherTux por driver y capacidades) |

> El protocolo POD v0.4 del broker de núcleos TuxCoreRT (`CorertMsg`, `CorertClient`, `corert_*`) y la sesión de núcleo aislado (`CorertSession`) **se consumen de `tux-framework`** (`ipc/corert` y `rt/corert`); no se duplican en `platform/`.

### 2.4 `src/tuxwarpd/protocols/ethertux/` (EtherTux, EtherType `0x88B5`)

| Módulo | Responsabilidad / símbolos clave |
|---|---|
| `types.mojo` | Constantes (cabecera 26 B, máximos de payload/flujos/nodos/slots, prioridades/ventanas, flags), enums `EtType`, `EtPriority`, `EtState`, `EtFecMode`, `EtSyncStatus`, `EtMbxState`, `EtAalidResult`, `EtTxMode`; structs `EtHeader`, `EtSlot`, `EtNodeInfo`, `empty_et_header`, `empty_mac`, `empty_et_node` |
| `frame.mojo` | Codec PDU: `header_build`, `et_crc` (CRC-32C sobre cabecera con CRC a cero), `pdu_build_plan`/`pdu_parse_plan` (plan `CrcPlan` hardware), `pdu_build`, `pdu_build_header`, `pdu_parse`, `ParsedPdu`, `wire_frame_bytes`, `wire_pps`, `payload_for_pps`, `tx_time_ns`, `write_eth_header`, `is_ethtype_ethertux` |
| `fec.mojo` | `mode_dims`, `mode_overhead_percent`, `encode`, `decode` (RS(10,8)/RS(16,8) sobre `integrity.fec` del framework) |
| `qos.mojo` | `Qos`, `QosConfig`, `QosStats`, `QosAdmission`, `default_qos_config`, `empty_qos_stats`; P0..P5, LAPM y backpressure con `rt.tdma` |
| `sched.mojo` | `EtScheduler` y ventanas `ET_WINDOW_*` sobre `rt.tdma.TdmaCycle` |
| `esm.mojo` | Máquina de estados `EtEsm`: `can_transition`, `allows_traffic`, `state_from_wire`, `build_state_change`, `parse_state_change` |
| `sync.mojo` | `EtSync`, `SyncConfig`, `SyncNode`, `SyncStats`, `build_calibrated`/`parse_calibrated`, `build_report`/`parse_report` (cargas de 8 B) |
| `topology.mojo` | `EtTopology`, `TopologyConfig`, `DiscoveryReply`, `build_reply`, `parse_reply` (descubrimiento / Hot Connect) |
| `mbx.mojo` | `EtMailbox`, `MbxConfig`, `MbxChannelStatus`, `SegmentInfo`, `MbxAck`, `MbxData`, `MbxAckResult`, `build_ack`/`parse_ack`, `build_data`/`parse_data` |
| `flowagg.mojo` | `build_entry`, `parse`, `saved_bytes` (`[FlowID 1][len 2 LE][datos]`) |
| `frm.mojo` | `EtFrm`, `FrmStats`, `should_duplicate`, `alternate_flow` |
| `aalid.mojo` | `EtAalid`, `AalidConfig`, `AalidStats`, `AalidAdmission`, `candidate`/`candidate_mul` (ID por CRC-32C plegado), `mac_for_id`/`id_from_mac`, `backoff_slots`, `default_aalid_config` |
| `master.mojo` | `EtMaster`, `EtPeer`, `EtMasterStats`: ciclo de vida, envío/recepción con `pdu_*_plan` y `crc_plan` hardware, nodos, estadísticas |
| `slave.mojo` | `EtSlave`, `EtSlaveStats`: ESM, filtro de destino, envío/recepción |

### 2.5 `src/tuxwarpd/protocols/ethercat/` (EtherCAT, EtherType `0x88A4`)

| Módulo | Responsabilidad / símbolos clave |
|---|---|
| `types.mojo` | `EcCmd`, `EcState`, `EcDatagram`, `EcSlave`, `empty_datagram`, `empty_slave`; registros/constantes (`EC_REG_*`, `EC_MBX_*`, `EC_MAX_*`, `EC_ETHERTYPE`) |
| `frame.mojo` | `frame_header`, `frame_header_length`, `frame_header_type`, `write_eth_header`, `datagram_build`/`datagram_parse`, `count_datagrams`; el FCS lo calcula la NIC/PHY |
| `dc.mojo` | Relojes distribuidos DC: `cycle_register_ns`, `start_register_raw`/`start_register_time`, `sync_activation`, `sync_enabled_mask`, `drift_between` |
| `mailbox.mojo` | `MbxHeader`, `SdoResponse`, `build_mbx_header`/`parse_mbx_header`, `build_sdo_read_request`, `build_sdo_write_expedited`/`build_sdo_write_init`, `parse_sdo_response` |
| `master.mojo` | `EcMasterCore`: esclavos, IOMap, WKC y estado AL/DC |
| `ec_master.mojo` | `EcMaster`, `EcSlaveCfg`, `empty_slave_cfg`: escaneo, configuración IOMap y ciclo PDO |

### 2.6 `src/tuxwarpd/transport/` (multi-NIC y multi-protocolo)

| Módulo | Responsabilidad / símbolos clave |
|---|---|
| `transport.mojo` | Trait `Transport`; `TransportType`, `TransportHealth`, `deadline_to_timeout_us`, `TransportHealth` helpers; circuit breaker (`CB_CLOSED/OPEN/HALF_OPEN`, `CB_FAILURE_THRESHOLD`, `record_health_success/failure`); `LoadBalanceAlgo` (`round_robin`, `rate_based`, `least_latency`, `adaptive`, `weighted`, `qpolicy`), `load_balance_from_string`; `MultiNicConfig`, `MultiNicStats`, `MultiNicRouter` (`add_adapter`, `configure`, `select_any_for`, `note_success/failure/dropped`, `trigger_failover`, `update_health`, `periodic_health_check`, `set_active`, `is_failover_ready`, `aggregate_stats`) |
| `transport_ethertux.mojo` | `EtherTuxTransport` (trait `Transport` sobre `EtMaster` y `tux_framework.net.raw_l2`) |
| `transport_ethercat.mojo` | `EtherCatTransport` (trait `Transport` sobre `EcMaster` y `raw_l2`) |
| `multi_transport.mojo` | `MultiTransport`: pool multi-NIC/multi-protocolo; `configure`, `add_ethertux`, `add_ethercat`, `open_all`, `send`, `recv`/`router`, `inject_safe_state`, `stats`, `slot_count`, `kind_of`, `close_all` |

### 2.7 `src/tuxwarpd/integration/` y `daemon/`

| Módulo | Responsabilidad / símbolos clave |
|---|---|
| `integration/bridge.mojo` | `Bridge`, `EventSource`, `EventSink`, `BridgeCounters`, `empty_bridge_counters`: drenado/reenvío desacoplado de eventos |
| `daemon/config.mojo` | `DaemonConfig`, `NicConfig`, `default_config`, `parse_config`, `load_config`; claves INI globales (`TUXCORERT_SOCKET`, `CONTROL_SOCKET`, `CPU_TOPOLOGY`, `AUTO_ISOLATED_CORES`, `ISOLATED_CORE`, `ISOLATED_CORE_ALL_THREADS`, `SHM_HUGEPAGES`, `CLIENT_HB_TIMEOUT_US`, `FALLBACK_ETHERCAT_CORES`, `FALLBACK_ETHERTUX_CORES`, balanceo/failover) y `[nic:<ifname>]`; constantes `DEFAULT_CONFIG_PATH="/etc/tuxwarp/tuxwarpd.conf"`, `DEFAULT_CORERT_SOCKET="/run/tuxcorertd.sock"`, `DEFAULT_CONTROL_SOCKET="/run/tuxwarp/control.sock"` |
| `daemon/shm_region.mojo` | `ShmRegion` (`create`, `ok`, `base`, `size`, `shared`, `fd`, `close`) y helpers `init_shm_region`, `open_channel`, `read/write_daemon_hb`, `read/write_client_hb`; layout ABI SHM v2.3 de `tux_framework.ipc.shm_channel` (`SHM_REGION_BYTES`, `SHM_RING_ENTRIES/MASK`) |
| `daemon/control.mojo` | `ControlServer` (`create`, `try_send_fd`, `close`, `active`): servidor UDS de control con entrega del fd SHM por `SCM_RIGHTS` |
| `daemon/signals.mojo` | `StopWatcher` (`create`, `pending`, `last_signal`, `close`, `active`), `SIGINT`, `SIGTERM`: self-pipe portable para parada ordenada sin matar el proceso |
| `daemon/heartbeat.mojo` | `HeartbeatMonitor` (`create`, `check`, `record_safe_state`): expiración del heartbeat del cliente → Safe-State |
| `daemon/topology.mojo` | `resolve_protocol`, `plan_nic_cpu`, `plan_unified_cpu`: reparto de NICs/CPUs por protocolo/topología |

### 2.8 `src/tuxwarpd/main.mojo` (ejecutable)

Flujo: parseo CLI (`--check`, `--once`, `--version`, `--help`, config INI) → `load_config` → `MultiTransport` (registro de NICs, resolución `auto` con `probe_nic_type`, apertura `open_all`) → `detect_kernel_rt`/`plan_cores` → `CorertSession.acquire` + `bind_rt` (lease de núcleo aislado TuxCoreRT v0.4 y afinidad SMT con `pin_to_cpus`; degradación al plan local si no hay broker) → `mlock_all(MCL_CURRENT | MCL_ONFAULT)` → `KernelFeatures` → `DmaLatencyHandle` + `set_governor("performance")` → `ShmRegion.create` + `init_shm_region` → `ControlServer.create` → bucle con cadencia absoluta de 1 ms (`CYCLE_NS`): heartbeat, Safe-State, `try_send_fd`, `periodic_health_check`, parada limpia por señal; `--check` sale tras validar y `--once` ejecuta un ciclo.

### 2.9 `tests/`, `bench/`, `tools/`

| Ruta | Contenido |
|---|---|
| `tests/unit/test_tuxwarpd_core.mojo` | Core: tipos, reloj, config, hwaccel/CRC-32C, FEC/crypto, resiliencia, `StopWatcher`, política de energía |
| `tests/unit/test_tuxwarpd_protocols.mojo` | EtherTux (PDU con CRC-32C, FEC, QoS, ESM, sync, topología, mailbox, FRM, AALID, master/slave) y EtherCAT (frame, DC, mailbox, master) |
| `tests/unit/test_tuxwarpd_transport.mojo` | `MultiNicRouter`, balanceo/failover, adaptadores `EtherTuxTransport`/`EtherCatTransport` y `MultiTransport` |
| `tests/integration/test_daemon_privileged.py` | E2E del daemon como root (`--check`/`--once`, RT duro, afinidad, memlock, SHM, control UDS) |
| `tests/privileged.py` | Configuración común de privilegios: `ROOT_PASSWORD` desde `tests/root_password.env` (o `TUXWARPD_ROOT_PASSWORD_FILE`), `sudo -S` por stdin, `is_root`, `run_as_root`, `sanitize` |
| `tests/run_privileged_tests.py` | Eleva **todas** las pruebas de `tests/**` (compila suites Mojo AOT como usuario y las ejecuta como root; ejecuta las pruebas Python) |
| `bench/bench_tuxwarpd.mojo` | Benchmarks: PDU EtherTux `pdu_build_plan`/`pdu_parse_plan`, datagrama EtherCAT, CRC-32/IEEE vs CRC-32C 1400 B, FEC RS(10,8), router multi-NIC |
| `tools/fetch_deps.py` | Enlaza `tux-framework/`, `src/tux_framework*`, regla y skills del framework (idempotente) |
| `tools/run_tests.py` | Ejecuta `tux-framework/scripts/run-tests.sh` (54 suites) y después las suites propias `tests/**/test_*.mojo` (3) |

---

## 3. Mandato de máximo aprovechamiento (obligatorio)

**Toda alta, actualización, corrección o refactorización de funcionalidad** en `tuxwarpd` debe **reutilizar tux-framework**, ser portable a **Linux y macOS** y a todas las arquitecturas soportadas (`x86_64`, `ARM64` Linux/Apple Silicon, `RISC-V 64`, `LoongArch64`; GPU MAX `nvidia`/`amd`/`apple`) y no duplicar capacidades del framework.

Checklist obligatorio antes de cerrar cualquier cambio:

### 3.1 Portabilidad total (Linux/macOS × todas las arquitecturas)
- [ ] Rutas por SO aisladas con `comptime if CompilationTarget.is_linux()`/`is_macos()` y **fallback portable equivalente** (control/socket, señales, SHM memfd/anónima, afinidad/RT, raw L2 `AF_PACKET`/`/dev/bpf*`).
- [ ] Rutas por ISA con `comptime if CompilationTarget.is_x86()`/`is_arm()`/`is_riscv()`; selección en **tiempo de compilación**, jamás ramas de ISA en caliente.
- [ ] Emisión de IR cruzada verificada: `pixi run mojo build --emit llvm --target-triple {aarch64-unknown-linux-gnu,arm64-apple-macos14,riscv64-unknown-linux-gnu} src/tuxwarpd/main.mojo` (include paths del workspace).
- [ ] Pruebas con guardas por SO/ISA (`comptime if CompilationTarget.is_*()`); ninguna funcionalidad queda sin ruta lógica equivalente en el otro SO/ISA.

### 3.2 Máximo rendimiento y optimización extrema
- [ ] **Reutilizar el framework antes de escribir código**: CRC-32C/Castagnoli con `CrcPlan.from_caps` (`tux_framework/crc`), FEC RS (`tux_framework_common/integrity/fec`), cripto (`tux_framework/crypto`), TDMA (`tux_framework/rt/tdma`), sockets L2 (`tux_framework/net/raw_l2`), SHM (`tux_framework/ipc/shm_channel`), UDS/`SCM_RIGHTS` (`tux_framework/ipc/uds_client`), reloj/histograma/watchdog (`tux_framework/rt/fastclock`), política RT (`tux_framework/rt/policy`), TuxCoreRT (`tux_framework/ipc/corert` + `rt/corert`), WAL/golden (`tux_framework/storage/resilience`), `SnapshotAB` (`tux_framework/exec/queue`).
- [ ] **Cero asignación dinámica** en rutas calientes: `Array[T, N]` fijos, `List` solo en arranque/configuración; sin objetos nuevos por ciclo ni `String` en caliente.
- [ ] **Alineación** 64 B (128 B Apple Silicon) en descriptores/buffers/ranuras; layouts verificados con `size_of`; sin copias innecesarias (contiguo en PDU, zero-copy cuando aplique).
- [ ] Intrínsecos/SIMD a través del framework (CRC HW, FEC AVX2, kernels especializados), fusión de operaciones y paralelización cuando aplique; **medir con `pixi run bench`** y reportar ns/op y MB/s.
- [ ] Compilación `-O3` explícita y compilación selectiva (sin importaciones que arrastren subsistemas no usados); `doc-gate` sin warnings.

### 3.3 Resiliencia absoluta
- [ ] Errores tipados `HalError`/`HalErrorKind` en toda frontera; nunca `abort` salvo invariante rota; degradación segura si falta broker/socket/SHM/control/señales/permisos.
- [ ] Escalera de degradación documentada y probada (RT `hard`→`soft`, broker ausente→plan local, `net_backend.select/degrade`, control/SHM no disponibles, fault injection en `MultiNicRouter`).
- [ ] Verificación de integridad: CRC-32C en PDU EtherTux, FEC RS, KAT de CRC/crypto, `crypto_self_test`, WAL/golden con CRC en persistencia.
- [ ] Circuit breaker y failover por NIC/protocolo (`MultiNicRouter`), watchdog/heartbeat (`HeartbeatMonitor`), Safe-State (`inject_safe_state`), snapshot A/B para estado compartido; concurrencia con `Atomic`/`Event`/`MpmcQueue` sin estado global desprotegido.
- [ ] Secretos y credenciales de prueba nunca en logs ni argumentos (`tests/privileged.py` pasa `ROOT_PASSWORD` solo por stdin; `tests/root_password.env` ignorado por git).

### 3.4 Tiempo real determinista
- [ ] Toda la política RT pasa por `tux_framework.rt.policy`: `detect_kernel_rt`, `plan_cores`, `RtMode`, `RtClass`, `bind_current`/`bind_rt` (`hard` solo con PREEMPT_RT + plan + FIFO + afinidad + `mlockall`; degrada a `soft` con `degraded=True`).
- [ ] Núcleo aislado vía `CorertSession` (`tux_framework/rt/corert`): `ACQUIRE` auto o CPU explícita + `COREINFO` SMT, afinidad a todos los hilos reales con `pin_to_cpus` si `ISOLATED_CORE_ALL_THREADS`, `RELEASE` en `close`; degradación al plan local sin broker.
- [ ] Bucle principal con **plazo absoluto** (`FastClock`/`TscClock`), sin syscalls relativas (`sleep`) en la ruta crítica; uso de `corert`/`mlock_all(MCL_CURRENT | MCL_ONFAULT)` y bloqueo de C-states (`DmaLatencyHandle`), governor `performance` y `max_safe_rt_threads` medidos.
- [ ] Medición con `TscClock` + `LatencyHistogram` (p50/p99/wcet) y `Watchdog`; cualquier cambio documenta efecto en determinismo, alineación de caché y WCET.
- [ ] Pruebas con privilegios elevados (`pixi run test-privileged`) para verificar con root `RtMode.hard`, afinidad, `mlockall`, SHM y socket de control.

### 3.5 Reutilización total, verificación y cierre
- [ ] Inventario previo en las tres raíces del framework (protocolo de `project.md`); **cero duplicación**: lo genérico se amplía en `tux-framework`, no se clona en `tuxwarpd`.
- [ ] Idioma Mojo 1.3 (`def`/`var`/`comptime`, `enum`/`match`, `StringSpan`, `ImmPointer`/`MutPointer`, `@fieldwise_init`, `Self.T`); sin trampas de la tabla de `project.md`.
- [ ] Pruebas en el mismo cambio: suites unitarias propias + framework cuando aplique, KAT de protocolo, E2E privilegiada si toca daemon/RT/SHM/red; `pixi run build`, `pixi run test` (54 framework + 3 propias), `pixi run test-privileged`, `pixi run doc-gate` y cross-compile IR en verde.
- [ ] Documentación en el mismo cambio: este mapa, `.trae/rules/project.md`, `.trae/mcp/mojo_server.py` si cambian comandos/rutas, y `tux-framework/docs/` cuando el cambio sea del framework.

---

## 4. Flujo de decisión rápida ("¿dónde implemento X?")

1. **Buscar** con `Grep`/`Glob` en las tres raíces del framework (`src/tux_framework`, `src/tux_framework_common`, `src/tux_framework_gpu`) y en `src/tuxwarpd/` antes de crear código.
2. **¿Existe?** → reutilizar (CRC `tux_framework/crc`; cripto `tux_framework/crypto`; FEC `tux_framework_common/integrity/fec`; TDMA `tux_framework/rt/tdma`; L2 crudo `tux_framework/net/raw_l2`; SHM `tux_framework/ipc/shm_channel`; UDS `tux_framework/ipc/uds_client`; reloj/RT `tux_framework/rt/{fastclock,sched,policy}`; broker de núcleos `tux_framework/{ipc,rt}/corert`; señales/log `tux_framework/sys/{signals,log}`; ajuste de kernel `tux_framework/sys/tuning`; WAL/golden `tux_framework/storage/resilience`).
3. **¿Parcial?** → ampliar el módulo del framework (parámetro, variante, método, constante en el catálogo) conservando firmas/ABI; o ampliar el módulo propio si es específico del producto.
4. **¿Falta?** → ubicar por tipo:
   - genérico para cualquier consumidor (CRC, RT, IPC, L2, WAL, FEC, corert, tuning, señales, log…) → `tux-framework` (repositorio canónico);
   - tipos de dominio/contratos/memoria/FEC genéricos → `tux_framework_common/`;
   - MAX/GPU/inferencia → `tux_framework_gpu/`;
   - protocolo EtherTux (`0x88B5`), EtherCAT (`0x88A4`), adaptadores de transporte, configuración/control/SHM/heartbeat/topología del daemon, clasificación de placa/energía y CLI → `src/tuxwarpd/<carpeta>/` (ver §2).
5. **Registrar** el símbolo público en `src/tuxwarpd/__init__.mojo` (si es API del consumidor) o en el `__init__.mojo` del framework; añadir/ajustar pruebas en `tests/unit/` o `tests/integration/` (y en `tux-framework/tests/` si es framework); actualizar este mapa, `project.md` y documentación afectada.
6. **Cerrar solo tras el checklist §3** (portabilidad, rendimiento, resiliencia, RT, pruebas y docs en el mismo cambio); si falta un punto, el cambio está incompleto.

---

## 5. Pruebas y compuertas

- **Workspace (`tuxwarpd`):**
  - `pixi run fetch-deps` — enlaza framework, regla y skills (`tools/fetch_deps.py`).
  - `pixi run build` — `mojo build -O3 -I src/tux_framework_common -I src/tux_framework_gpu -I src -o build/tuxwarpd src/tuxwarpd/main.mojo`.
  - `pixi run test` — `tools/run_tests.py`: 54 suites del framework (`tux-framework/scripts/run-tests.sh`) + 3 suites propias (`tests/unit/test_tuxwarpd_*.mojo`).
  - `pixi run test-privileged` — `tests/run_privileged_tests.py`: compila AOT las suites `tests/**/test_*.mojo` como usuario, las ejecuta como root y lanza las pruebas Python `tests/**/test_*.py`; lee `ROOT_PASSWORD` de `tests/root_password.env` (`chmod 600`, ignorado; override `TUXWARPD_ROOT_PASSWORD_FILE`) y usa `sudo -S` por stdin. Variables: `TUXWARPD_PRIV_CONFIG` (config real con NICs), `TUXWARPD_REBUILD=1`.
  - `pixi run bench` — `bench/bench_tuxwarpd.mojo` (PDU/CRC-32C HW, EtherCAT, FEC, router multi-NIC).
  - `pixi run format` — `mojo format src/tuxwarpd/`.
  - `pixi run doc-gate` — `mojo doc --diagnose-missing-doc-strings src/tuxwarpd/`.
  - Cross-compile IR: `pixi run mojo build --emit llvm -O3 -I src/tux_framework_common -I src --target-triple {aarch64-unknown-linux-gnu,arm64-apple-macos14,riscv64-unknown-linux-gnu} src/tuxwarpd/main.mojo`.
- **Framework (`cd tux-framework/`):**
  - `pixi run check` — `check_no_malloc`, `check_abi_versions`, `check_traceability` (160 rutas + frontera de corrutinas), `check_selective_compile` (`-O3`).
  - `pixi run test` — 54 suites (`unit` 25, `kat` 6, `integration` 12, `arch` 5, `constant_time` 4, `conformance` 1, `performance` 1).
  - `pixi run test-modes` — Mojo-only / MAX-only / combinado (3 modos).
  - `pixi run build` / `pixi run sdk` — ejemplos, driver C23 y paquete SDK.
  - `pixi run bench` — matriz de benchmarks del framework.
- **Suites propias clave:** `test_tuxwarpd_core` (8 pruebas), `test_tuxwarpd_protocols` (6), `test_tuxwarpd_transport` (6), `test_daemon_privileged.py` (E2E `--check`/`--once` como root).
- No debilites ni omitas pruebas para hacerlas pasar; si `format`, `build`, `test`, `test-privileged` o una compuerta fallan, detente y activa `mojo-debug-flow`.

---

## 6. Documentación de referencia

- `.trae/rules/project.md` — reglas maestras del workspace (integración, estructura, restricciones, toolchain, pruebas).
- `.trae/rules/arquitectura-tux-framework.md` — mapa de arquitectura del framework (enlace canónico a `tux-framework/rules/arquitectura-tux-framework.md`).
- `.trae/rules/karpathy-guidelines.md` — simplicidad radical y cambios quirúrgicos.
- `.trae/rules/reestructuracion-segura.md` — protocolo de backup/reversión al mover o reorganizar archivos.
- `tux-framework/docs/ESPECIFICACION-FRAMEWORK-TUX-HETEROGENEO.md` — requisitos y arquitectura.
- `tux-framework/docs/MANUAL-DESARROLLO-TUX-FRAMEWORK.md` — manual de programación y contribución.
- `tux-framework/docs/MANUAL-FUNCIONALIDADES-TUX-FRAMEWORK.md` — catálogo funcional completo.
- `tux-framework/docs/MODULARIZACION-TUX-FRAMEWORK.md` — separación en 3 componentes e interfaces.
- `tux-framework/docs/CRYPTO-PERFORMANCE-REPORT.md` y `tux-framework/docs/guides/{multiarch,accelerators,plugins,crypto}.md` — guías y rendimiento.

> **Mantenimiento obligatorio:** todo cambio que añada, mueva, renombre o elimine un módulo, símbolo público, carpeta, suite, comando o configuración de `tuxwarpd` debe actualizar este archivo y el resto de documentación afectada en el mismo cambio.

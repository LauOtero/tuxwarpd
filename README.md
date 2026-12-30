# tuxwarpd

**Real-time system/daemon built on tux-framework**

## Description

`tuxwarpd` is a real-time daemon/system built on top of `tux-framework`, providing multi-protocol support (EtherTux and EtherCAT), hardware acceleration, and deterministic latency for heterogeneous computing systems. It serves as the application layer that consumes the `tux-framework` utilities for runtime, IPC, memory, and hardware abstraction.

## Stack

- **Mojo 1.3** — Systems programming language
- **MAX 26.8** — Modular Accelerator eXecution runtime
- **Pixi** — Package and environment management
- **Python 3.14+** — Tooling and tests

## Key Features

- **Real-time operation** with deterministic latency via `tux_framework.rt.policy` and `tux_framework.rt.corert`
- **Multi-protocol support**: EtherTux (EtherType `0x88B5`) and EtherCAT (EtherType `0x88A4`)
- **Hardware acceleration**: CRC-32C/Castagnoli via `CrcPlan.from_caps`, FEC RS encoding/decoding, crypto primitives
- **Multi-NIC/multi-protocol routing**: `MultiTransport` with load balancing and failover
- **Isolated core support**: TuxCoreRT v0.4 lease with `CorertSession`, affinity via `pin_to_cpus`
- **Shared memory**: ABI SHM v2.3 with `ShmRegion`, `SCM_RIGHTS` fd transfer via UDS
- **Deterministic clock**: `TscClock` with `LatencyHistogram` (p50/p99/wcet) and `Watchdog`
- **Energy management**: Governor `performance`, C-state blocking via `/dev/cpu_dma_latency`
- **Graceful degradation**: Automatic soft-Real-Time fallback when hard-RT conditions are not met

## Architecture

`tuxwarpd` is **consumer** of the `tux-framework` universal framework. Its own sources live in `src/tuxwarpd/` and framework modules are linked via symlinks managed by `tools/fetch_deps.py`.

- **No direct `max.*` imports** except through the GPU MAX path
- **No duplication** of framework capabilities — generic code lives in `tux-framework`
- **Zero acoplamiento** al producto: el framework usa nombres neutros

### Include paths (official)

- Mode Mojo-only (sin MAX): `-I src/tux_framework_common -I src`
- Con MAX: `-I src/tux_framework_common -I src/tux_framework_gpu -I src`

### Supported architectures

- `x86_64`, `ARM64` (Linux y Apple Silicon), `RISC-V 64`, `LoongArch64`
- GPU MAX: `nvidia`, `amd`, `apple`

## Build Tools

| Comando | Descripción |
|---|---|
| `pixi run fetch-deps` | Enlaza `tux-framework`, regla y skills en `src/` y `.trae/` |
| `pixi run build` | `mojo build -O3` del daemon a `build/tuxwarpd` |
| `pixi run test` | 54 suites del framework + 3 suites propias (`tests/`) |
| `pixi run test-privileged` | Ejecuta TODAS las pruebas como root con `tests/root_password.env` |
| `pixi run bench` | Rutas críticas: PDU EtherTux, EtherCAT, FEC RS, router multi-NIC |
| `pixi run format` | `mojo format` de las rutas del proyecto |
| `pixi run doc-gate` | `mojo doc --diagnose-missing-doc-strings` |

### Cross-compile IR

```bash
pixi run mojo build --emit llvm -O3 -I src/tux_framework_common -I src \
  --target-triple {aarch64-unknown-linux-gnu,arm64-apple-macos14,riscv64-unknown-linux-gnu} \
  src/tuxwarpd/main.mojo
```

## Protocol Support

### EtherTux (EtherType `0x88B5`)

- PDU con CRC-32C/Castagnoli
- FEC RS(10,8) / RS(16,8)
- QoS P0..P5, LAPM, backpressure
- ESM (Máquina de Estados), Sync, Topology
- Mailbox (Mbx), Flow Aggregation, FRM
- AALID (ID por CRC-32C plegado)
- Master/slave implementations

### EtherCAT (EtherType `0x88A4`)

- Frames, datagramas, FD/ICRC delegado a NIC/PHY
- Reloj distribuido DC (cycle_register, sync_activation, drift_between)
- Mailbox SDO (Read/Write expedited/init)
- Master con IOMap, WKC y estado AL/DC

## Protocol Modules in `src/tuxwarpd/`

| Carpeta | Descripción |
|---|---|
| `core/` | `types`, `clock`, `protocol_select`, `kernel_features`, `resilience` |
| `hardware/` | `hwaccel` (CRC-32C, GF/FEC/crypto), `power` |
| `platform/` | `net_backend`, `net_probe` |
| `protocols/ethertux/` | `types`, `frame`, `fec`, `qos`, `sched`, `esm`, `sync`, `topology`, `mbx`, `flowagg`, `frm`, `aalid`, `master`, `slave` |
| `protocols/ethercat/` | `types`, `frame`, `dc`, `mailbox`, `master`, `ec_master` |
| `transport/` | `transport` (trait `Transport`, `LoadBalanceAlgo`, `MultiNicRouter`), `multi_transport` |
| `integration/` | `bridge` |
| `daemon/` | `config`, `shm_region`, `control`, `signals`, `heartbeat`, `topology` |
| `main.mojo` | ejecutable del daemon (`--check`, `--once`, `--version`, `--help`, config INI) |

## .gitignore

The existing `.gitignore` is properly configured and includes:

- `.pixi/`, `*.egg-info/`, `build/`, build artifacts
- Editor configs: `.DS_Store`, `.vscode/`, `.idea/`
- Python: `__pycache__/`, `*.pyc`
- Trae agent caches: `.trae/backups/`, `.trae/.mcp_cache.json`
- Credentials: `tests/root_password.env`
- Rules and project files

## License

Proprietary — ModularAI/TuxedoRT-Mojo
"""Ejecutable del daemon `tuxwarpd` (Mojo 1.3 sobre tux-framework).

Arranque portable Linux/macOS y multiplataforma SBC/x86:

1. Carga la configuración INI (`/etc/tuxwarp/tuxwarpd.conf` o ruta dada).
2. Registra las NICs configuradas en `MultiTransport` con el protocolo
   resuelto (EtherTux, EtherCAT o híbrido) y aplica la política multi-NIC
   (balanceo de carga y failover por protocolo).
3. Integra el núcleo aislado de TuxCoreRT v0.4 (`tux_framework.rt.corert`), aplica
   la política de tiempo real de tux-framework (`hard` si el kernel y el plan lo
   permiten; degradación segura a `soft`) y la política de energía
   (`governor=performance`, bloqueo de C-states por `/dev/cpu_dma_latency`).
4. Crea la región SHM (memfd en Linux, anónima en macOS) e inicializa su
   cabecera; el resto de páginas quedan sin tocar hasta que un cliente las use.
5. Bucle principal con cadencia absoluta: heartbeat del daemon, recuperación
   de circuit breakers, Safe-State por expiración del cliente y parada limpia
   ante `SIGINT`/`SIGTERM`.

Opciones: `--check` valida y sale, `--once` ejecuta un ciclo y sale,
`--version`, `--help`, o ruta de archivo de configuración.
"""

from std.ffi import c_int, external_call
from std.sys import argv

from tux_framework.rt.fastclock import MCL_CURRENT, mlock_all
from tux_framework.rt.corert import CorertSession
from tux_framework.rt.policy import RtMode, detect_kernel_rt, plan_cores
from tuxwarpd.core.clock import FastClock
from tuxwarpd.core.kernel_features import KernelFeatures
from tuxwarpd.core.types import ProtocolKind, ProtocolSpec, VERSION
from tuxwarpd.daemon.config import DEFAULT_CONFIG_PATH, load_config
from tuxwarpd.daemon.control import ControlServer
from tuxwarpd.daemon.heartbeat import HeartbeatMonitor
from tuxwarpd.daemon.signals import StopWatcher
from tuxwarpd.daemon.shm_region import (
    ShmRegion,
    init_shm_region,
    read_client_hb,
    write_client_hb,
    write_daemon_hb,
)
from tuxwarpd.daemon.topology import resolve_protocol
from tuxwarpd.hardware.power import (
    DmaLatencyHandle,
    governor,
    max_safe_rt_threads,
    rt_throttling_active,
    set_governor,
    turbo_is_disabled,
)
from tuxwarpd.platform.net_probe import probe_nic_type
from tuxwarpd.transport.multi_transport import MultiTransport
from tuxwarpd.transport.transport import default_multi_nic_config

comptime CYCLE_NS: UInt64 = 1_000_000
comptime TSC_FREQ_FALLBACK_HZ: UInt64 = 1_000_000_000
comptime MCL_ONFAULT: Int32 = 4


def _usage():
    print("Uso: tuxwarpd [opciones] [archivo_config]")
    print("  archivo_config  ruta INI (por defecto " + DEFAULT_CONFIG_PATH + ")")
    print("  --check         valida config, abre NICs y sale")
    print("  --once          ejecuta un ciclo del daemon y sale")
    print("  --version       muestra la versión")
    print("  --help          muestra esta ayuda")


def _usleep_us(us: Int):
    if us > 0:
        _ = external_call["usleep", c_int](c_int(Int32(us)))


def main() raises:
    var args = argv()
    var conf_path = String(DEFAULT_CONFIG_PATH)
    var check_only = False
    var once = False
    for i in range(1, len(args)):
        if args[i] == "--help" or args[i] == "-h":
            _usage()
            return
        if args[i] == "--version":
            print("tuxwarpd " + VERSION)
            return
        if args[i] == "--check":
            check_only = True
            continue
        if args[i] == "--once":
            once = True
            continue
        conf_path = String(args[i])

    var stop = StopWatcher.create()
    if not stop.active:
        print("tuxwarpd: aviso: vigilancia de señales no disponible")
    var cfg = load_config(conf_path)

    var mn = default_multi_nic_config()
    mn.max_adapters = cfg.max_adapters
    mn.load_balance_algo = cfg.load_balance_algo
    mn.enable_load_balancing = cfg.enable_load_balancing
    mn.health_check_interval_ns = (
        UInt64(cfg.health_check_interval_ms) * UInt64(1_000_000)
    )
    var manager = MultiTransport()
    manager.configure(mn)

    var slots = 0
    for i in range(len(cfg.nics)):
        var spec = cfg.nics[i].protocol
        var ifname = cfg.nics[i].ifname
        var cycle_us = cfg.nics[i].cycle_us
        if cycle_us == 0:
            cycle_us = UInt32(1000)
        var probed = spec
        if spec == ProtocolSpec.auto:
            probed = probe_nic_type(ifname)
        if probed == ProtocolSpec.hybrid:
            if manager.add_ethertux(ifname, UInt8(2), UInt8(1)) >= 0:
                slots += 1
            if manager.add_ethercat(ifname, cycle_us) >= 0:
                slots += 1
        else:
            var kind = resolve_protocol(probed, probed)
            if kind == ProtocolKind.ethertux:
                if manager.add_ethertux(ifname, UInt8(2), UInt8(1)) >= 0:
                    slots += 1
            else:
                if manager.add_ethercat(ifname, cycle_us) >= 0:
                    slots += 1

    var opened = manager.open_all()

    var kinfo = detect_kernel_rt()
    var plan = plan_cores(kinfo)

    # Núcleo aislado vía broker TuxCoreRT v0.4 (tux-framework rt.corert): adquiere el
    # lease del núcleo físico con sus hermanos SMT y aplica la política RT de
    # tux-framework sobre esas CPUs; sin broker degrada al plan local.
    var corert = CorertSession()
    corert.acquire(
        cfg.corert_socket,
        cfg.isolated_core,
        cfg.isolated_use_all_threads,
        cfg.auto_isolated_cores,
        String("tuxwarpd"),
    )
    var binding = corert.bind_rt(kinfo, plan)
    # MCL_ONFAULT evita prefaultar la pila de todos los hilos del runtime
    # (ahorra ~20 MiB de RSS) manteniendo bloqueadas las páginas residentes.
    var memlock_ok = False
    if mlock_all(MCL_CURRENT | MCL_ONFAULT) == 0:
        memlock_ok = True
    elif mlock_all(MCL_CURRENT | 2) == 0:
        memlock_ok = True
    binding.memory_locked = memlock_ok
    if binding.is_hard() and not memlock_ok:
        binding.mode = RtMode.soft
        binding.degraded = True

    var kf = KernelFeatures.probe()
    var dma_latency = DmaLatencyHandle(fd=Int32(-1), armed=False)
    try:
        dma_latency = DmaLatencyHandle.acquire()
    except:
        pass
    var gov_set = False
    try:
        set_governor("performance")
        gov_set = True
    except:
        pass

    print(
        "tuxwarpd {}: {} NIC(s), {} ranura(s), {} abierta(s), "
        "balanceo={} ({})".format(
            VERSION,
            len(cfg.nics),
            slots,
            opened,
            cfg.load_balance_algo,
            "activo" if cfg.enable_load_balancing else "desactivado",
        )
    )
    print(
        "tuxwarpd: kernel_rt={} rt_req={} rt_mode={} degradado={} "
        "rt_cores={} cpu={} prio={} afinidad={} memlock={}".format(
            kinfo.support_level,
            binding.requested_mode,
            binding.mode,
            binding.degraded,
            plan.num_rt_cores(),
            binding.cpu,
            binding.priority,
            binding.affinity_applied,
            binding.memory_locked,
        )
    )
    if corert.active():
        print(
            "tuxwarpd: TuxCoreRT lease session={} estado={} cpu={} "
            "cpus_aisladas={} hilos={}".format(
                corert.session(),
                corert.state(),
                corert.primary_cpu,
                corert.leased_count,
                "todos" if cfg.isolated_use_all_threads else "uno",
            )
        )
    elif corert.attempted():
        print("tuxwarpd: TuxCoreRT sin lease; plan local de tux-framework")
    print("tuxwarpd: " + kf.summary())
    print(
        "tuxwarpd: energia governor={} (performance={}) turbo_desactivado={} "
        "cstates_bloqueados={} rt_throttling={} rt_hilos_max={}".format(
            governor(),
            gov_set,
            turbo_is_disabled(),
            dma_latency.armed,
            rt_throttling_active(),
            max_safe_rt_threads(
                plan.total_cpus, kinfo.isolated_cpu_count()
            ),
        )
    )

    var shm = ShmRegion.create()
    var shm_ready = False
    if shm.ok():
        try:
            init_shm_region(shm.base(), shm.size, TSC_FREQ_FALLBACK_HZ)
            shm_ready = True
            print(
                "tuxwarpd: SHM {} bytes (shared={})".format(
                    shm.size, shm.shared
                )
            )
        except:
            shm_ready = False
            print("tuxwarpd: fallo al inicializar la cabecera SHM")
    else:
        print("tuxwarpd: SHM no disponible en esta plataforma")

    var control = ControlServer.create(cfg.control_socket)
    if control.active:
        print("tuxwarpd: control socket en " + cfg.control_socket)
    elif shm_ready:
        print(
            "tuxwarpd: control socket no disponible en "
            + cfg.control_socket
        )

    if check_only:
        dma_latency.release()
        corert.close()
        stop.close()
        control.close()
        manager.close_all()
        shm.close()
        print("tuxwarpd: check completado")
        return

    var clock = FastClock.init_calibrated()
    var hb = HeartbeatMonitor.create(cfg.client_hb_timeout_us)
    var next_ns = clock.now_ns()
    while True:
        next_ns += CYCLE_NS
        var now = clock.now_ns()
        if shm_ready:
            var base = shm.base()
            write_daemon_hb(base, now)
            var client_hb = read_client_hb(base.as_imm())
            if client_hb != UInt64(0) and hb.check(now, client_hb):
                var alive = manager.inject_safe_state()
                hb.record_safe_state()
                write_client_hb(base, now)
                print(
                    "tuxwarpd: heartbeat expirado -> Safe-State "
                    "({} NIC(s) vivas)".format(alive)
                )
        if control.try_send_fd(shm.fd):
            print("tuxwarpd: cliente conectado, SHM fd enviado")
        _ = manager.router.periodic_health_check(now)
        if once:
            break
        if stop.pending():
            print(
                "tuxwarpd: señal {} recibida, parada limpia".format(
                    stop.last_signal()
                )
            )
            break
        var now2 = clock.now_ns()
        if now2 < next_ns:
            var remain_us = (
                next_ns - now2 + UInt64(999)
            ) // UInt64(1000)
            _usleep_us(Int(remain_us))
        else:
            next_ns = now2
    stop.close()
    dma_latency.release()
    corert.close()

    var stats = manager.stats()
    print(
        "tuxwarpd: parando (envíos={} recv={} descartes={} failovers={})".format(
            stats.total_sent,
            stats.total_received,
            stats.total_dropped,
            stats.failovers,
        )
    )
    control.close()
    manager.close_all()
    shm.close()

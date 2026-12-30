"""Configuración INI del daemon tuxwarpd y topología de NICs.

Parsea `[nic:<ifname>]` y claves globales compatibles con
`/etc/tuxwarp/tuxwarpd.conf`. Es una ruta de arranque (no caliente): puede
usar `String`/`List`.
"""

from std.collections import List

from tux_framework.sys.fs import read_text_or_empty
from tuxwarpd.core.protocol_select import protocol_from_string
from tuxwarpd.core.types import ProtocolSpec, TopologyMode
from tuxwarpd.transport.transport import (
    MAX_TRANSPORT_ADAPTERS,
    LoadBalanceAlgo,
    load_balance_from_string,
)

comptime DEFAULT_CONFIG_PATH: String = "/etc/tuxwarp/tuxwarpd.conf"
comptime DEFAULT_CORERT_SOCKET: String = "/run/tuxcorertd.sock"
comptime DEFAULT_CONTROL_SOCKET: String = "/run/tuxwarp/control.sock"
comptime DEFAULT_FALLBACK_ECAT_CPU: Int = 6
comptime DEFAULT_FALLBACK_ETUX_CPU: Int = 7
comptime DEFAULT_ISOLATED_CORE: Int = -1
comptime DEFAULT_CLIENT_HB_TIMEOUT_US: UInt32 = 2000
comptime DEFAULT_HEALTH_CHECK_INTERVAL_MS: UInt32 = 1000


@fieldwise_init
struct NicConfig(Movable):
    """Configuración de una NIC del daemon."""

    var ifname: String
    var protocol: ProtocolSpec
    var backend: String
    var cycle_us: UInt32
    var so_txtime: Bool
    var safe_state_on_loss: Bool
    var assigned_cpu: Int


struct DaemonConfig(Movable):
    """Configuración global y lista de NICs del daemon."""

    var corert_socket: String
    var control_socket: String
    var topo_mode: TopologyMode
    var auto_isolated_cores: Bool
    var isolated_core: Int
    var isolated_use_all_threads: Bool
    var shm_hugepages: Bool
    var client_hb_timeout_us: UInt32
    var fallback_ecat_cpu: Int
    var fallback_etux_cpu: Int
    var load_balance_algo: LoadBalanceAlgo
    var enable_load_balancing: Bool
    var max_adapters: UInt32
    var health_check_interval_ms: UInt32
    var nics: List[NicConfig]

    def __init__(out self):
        self.corert_socket = String(DEFAULT_CORERT_SOCKET)
        self.control_socket = String(DEFAULT_CONTROL_SOCKET)
        self.topo_mode = TopologyMode.isolated_per_protocol
        self.auto_isolated_cores = True
        self.isolated_core = DEFAULT_ISOLATED_CORE
        self.isolated_use_all_threads = True
        self.shm_hugepages = True
        self.client_hb_timeout_us = DEFAULT_CLIENT_HB_TIMEOUT_US
        self.fallback_ecat_cpu = DEFAULT_FALLBACK_ECAT_CPU
        self.fallback_etux_cpu = DEFAULT_FALLBACK_ETUX_CPU
        self.load_balance_algo = LoadBalanceAlgo.adaptive
        self.enable_load_balancing = True
        self.max_adapters = UInt32(MAX_TRANSPORT_ADAPTERS)
        self.health_check_interval_ms = DEFAULT_HEALTH_CHECK_INTERVAL_MS
        self.nics = List[NicConfig]()


def default_config() -> DaemonConfig:
    """Configuración por defecto cuando no existe el fichero."""
    return DaemonConfig()


def _parse_bool(value: String) -> Bool:
    var t = String(value.strip())
    return (
        t == "1"
        or t == "true"
        or t == "TRUE"
        or t == "yes"
        or t == "YES"
        or t == "on"
    )


def _parse_uint(value: String, fallback: UInt32) -> UInt32:
    try:
        return UInt32(Int(String(value.strip())))
    except:
        return fallback


def _parse_int(value: String, fallback: Int) -> Int:
    try:
        return Int(String(value.strip()))
    except:
        return fallback


def parse_config(text: String) -> DaemonConfig:
    """Parsea el texto INI de configuración del daemon."""
    var cfg = DaemonConfig()
    var in_nic = False
    var ifname = String("")
    var proto = ProtocolSpec.auto
    var backend = String("")
    var cycle_us = UInt32(0)
    var so_txtime = False
    var safe_on_loss = False

    for raw_line in text.split("\n"):
        var line = String(raw_line.strip())
        if line.byte_length() == 0:
            continue
        if line.startswith("#") or line.startswith(";"):
            continue
        if line.startswith("[") and line.endswith("]"):
            if in_nic:
                var nic = NicConfig(
                    ifname=ifname.copy(),
                    protocol=proto,
                    backend=backend.copy(),
                    cycle_us=cycle_us,
                    so_txtime=so_txtime,
                    safe_state_on_loss=safe_on_loss,
                    assigned_cpu=-1,
                )
                cfg.nics.append(nic^)
            var trimmed = String(line.split("[")[1])
            var inner = String(trimmed.split("]")[0])
            if inner.startswith("nic:"):
                var parts = inner.split(":")
                if len(parts) >= 2:
                    ifname = String(parts[1].strip())
                    proto = ProtocolSpec.auto
                    backend = String("")
                    cycle_us = UInt32(0)
                    so_txtime = False
                    safe_on_loss = False
                    in_nic = True
                else:
                    in_nic = False
            else:
                in_nic = False
            continue
        var kv = line.split("=")
        if len(kv) < 2:
            continue
        var key = String(kv[0].strip())
        var value = String(kv[1].strip())
        if in_nic:
            if key == "PROTOCOL":
                proto = protocol_from_string(value)
            elif key == "BACKEND":
                backend = String(value)
            elif key == "CYCLE_US":
                cycle_us = _parse_uint(value, UInt32(1000))
            elif key == "SO_TXTIME":
                so_txtime = _parse_bool(value)
            elif key == "SAFE_STATE_ON_LOSS":
                safe_on_loss = _parse_bool(value)
            continue
        if key == "TUXCORERT_SOCKET":
            cfg.corert_socket = String(value)
        elif key == "CONTROL_SOCKET":
            cfg.control_socket = String(value)
        elif key == "CPU_TOPOLOGY":
            var low = String(value)
            if low == "unified":
                cfg.topo_mode = TopologyMode.unified
            else:
                cfg.topo_mode = TopologyMode.isolated_per_protocol
        elif key == "AUTO_ISOLATED_CORES":
            cfg.auto_isolated_cores = _parse_bool(value)
        elif key == "ISOLATED_CORE":
            var low = String(value.strip())
            if low == "auto" or low == "AUTO":
                cfg.isolated_core = DEFAULT_ISOLATED_CORE
            else:
                cfg.isolated_core = _parse_int(value, DEFAULT_ISOLATED_CORE)
        elif key == "ISOLATED_CORE_ALL_THREADS":
            var low = String(value.strip())
            if low == "auto" or low == "AUTO":
                cfg.isolated_use_all_threads = True
            else:
                cfg.isolated_use_all_threads = _parse_bool(value)
        elif key == "SHM_HUGEPAGES":
            cfg.shm_hugepages = _parse_bool(value)
        elif key == "CLIENT_HB_TIMEOUT_US":
            cfg.client_hb_timeout_us = _parse_uint(
                value, DEFAULT_CLIENT_HB_TIMEOUT_US
            )
        elif key == "FALLBACK_ETHERCAT_CORES":
            cfg.fallback_ecat_cpu = _parse_int(
                value, DEFAULT_FALLBACK_ECAT_CPU
            )
        elif key == "FALLBACK_ETHERTUX_CORES":
            cfg.fallback_etux_cpu = _parse_int(
                value, DEFAULT_FALLBACK_ETUX_CPU
            )
        elif key == "LOAD_BALANCE_ALGO":
            cfg.load_balance_algo = load_balance_from_string(value)
        elif key == "ENABLE_LOAD_BALANCING":
            cfg.enable_load_balancing = _parse_bool(value)
        elif key == "MAX_ADAPTERS":
            cfg.max_adapters = _parse_uint(value, UInt32(MAX_TRANSPORT_ADAPTERS))
        elif key == "HEALTH_CHECK_INTERVAL_MS":
            cfg.health_check_interval_ms = _parse_uint(
                value, DEFAULT_HEALTH_CHECK_INTERVAL_MS
            )

    if in_nic:
        var nic = NicConfig(
            ifname=ifname.copy(),
            protocol=proto,
            backend=backend.copy(),
            cycle_us=cycle_us,
            so_txtime=so_txtime,
            safe_state_on_loss=safe_on_loss,
            assigned_cpu=-1,
        )
        cfg.nics.append(nic^)
    return cfg^


def load_config(
    path: String = DEFAULT_CONFIG_PATH
) -> DaemonConfig:
    """Carga la configuración desde `path`; defaults si no existe o está vacío."""
    var text = read_text_or_empty(path)
    if text.byte_length() == 0:
        return default_config()
    return parse_config(text)

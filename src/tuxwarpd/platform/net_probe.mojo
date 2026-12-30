"""Sonda de capacidades de NIC y clasificación EtherCAT/EtherTux.

Traduce el perfil del driver Linux (sysfs) a capacidades deterministas y
aplica la heurística de selección de protocolo del daemon.
"""

from std.collections import Array
from std.ffi import c_size_t, external_call
from std.format import Writable, Writer
from std.memory import ImmPointer, MutPointer
from std.sys.info import CompilationTarget

from tux_framework.sys.fs import path_exists
from tuxwarpd.core.types import ProtocolSpec
from tuxwarpd.platform.net_backend import NetBackend, NetBackends, probe, select

comptime DRIVER_LINK_MAX: Int = 256
comptime _POSIX_LIKE = (
    CompilationTarget.is_linux() or CompilationTarget.is_macos()
)


enum DriverType(Equatable, ImplicitlyCopyable, Writable):
    """Driver de NIC reconocido por la tabla de capacidades."""

    case unknown
    case igb
    case igc
    case ixgbe
    case e1000e
    case r8169
    case r8125
    case stmmac
    case enetc
    case lan966x
    case macb
    case tsnep

    def code(self) -> UInt8:
        """Índice numérico de `net_driver_t`."""
        match self:
            case .unknown:
                return UInt8(0)
            case .igb:
                return UInt8(1)
            case .igc:
                return UInt8(2)
            case .ixgbe:
                return UInt8(3)
            case .e1000e:
                return UInt8(4)
            case .r8169:
                return UInt8(5)
            case .r8125:
                return UInt8(6)
            case .stmmac:
                return UInt8(7)
            case .enetc:
                return UInt8(8)
            case .lan966x:
                return UInt8(9)
            case .macb:
                return UInt8(10)
            case .tsnep:
                return UInt8(11)

    def name(self) -> String:
        """Nombre del driver."""
        match self:
            case .unknown:
                return String("desconocido")
            case .igb:
                return String("igb")
            case .igc:
                return String("igc")
            case .ixgbe:
                return String("ixgbe")
            case .e1000e:
                return String("e1000e")
            case .r8169:
                return String("r8169")
            case .r8125:
                return String("r8125")
            case .stmmac:
                return String("stmmac")
            case .enetc:
                return String("enetc")
            case .lan966x:
                return String("lan966x")
            case .macb:
                return String("macb")
            case .tsnep:
                return String("tsnep")

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.name())


def driver_caps(
    driver: DriverType,
) -> Tuple[Bool, Bool, Bool, Bool, Int]:
    """Capacidades `(hw_ts, hw_rx_ts, launch_time, taprio, queues)` del driver."""
    match driver:
        case .unknown:
            return (False, False, False, False, 0)
        case .igb:
            return (True, True, True, True, 8)
        case .igc:
            return (True, True, True, True, 8)
        case .ixgbe:
            return (True, True, True, True, 8)
        case .e1000e:
            return (False, False, False, False, 0)
        case .r8169:
            return (False, False, False, False, 1)
        case .r8125:
            return (True, True, True, True, 2)
        case .stmmac:
            return (True, True, True, True, 4)
        case .enetc:
            return (True, True, True, True, 8)
        case .lan966x:
            return (False, False, False, False, 1)
        case .macb:
            return (False, False, False, False, 1)
        case .tsnep:
            return (False, False, False, False, 0)


@fieldwise_init
struct NetCapabilities(Copyable, Movable):
    """Capacidades de una interfaz de red para elegir protocolo."""

    var driver: DriverType
    var has_hw_timestamp: Bool
    var has_hw_rx_timestamp: Bool
    var has_launch_time: Bool
    var has_hw_taprio: Bool
    var hardware_queues: Int
    var is_usb_bus: Bool
    var is_native_pcie: Bool
    var max_mtu: Int
    var backend: NetBackend
    var probed: Bool


def _readlink(
    path: String, buf: MutPointer[UInt8, _]
) -> Int:
    comptime if _POSIX_LIKE:
        var owned = String(path)
        var n = external_call["readlink", Int64](
            owned.as_c_string_span(),
            buf,
            c_size_t(DRIVER_LINK_MAX),
        )
        if n > 0:
            return Int(n)
    return 0


def _bytes_contains(
    ptr: ImmPointer[UInt8, _], n: Int, needle: String
) -> Bool:
    var nb = needle.as_bytes()
    if len(nb) == 0:
        return True
    if len(nb) > n:
        return False
    for i in range(n - len(nb) + 1):
        var found = True
        for j in range(len(nb)):
            if ptr.unsafe_load(i + j) != nb[j]:
                found = False
                break
        if found:
            return True
    return False


def _suffix_equals(
    ptr: ImmPointer[UInt8, _], n: Int, name: String
) -> Bool:
    var nb = name.as_bytes()
    if len(nb) == 0 or len(nb) > n:
        return False
    for i in range(len(nb)):
        if ptr.unsafe_load(n - len(nb) + i) != nb[i]:
            return False
    return True


def _driver_from_buffer(
    ptr: ImmPointer[UInt8, _], n: Int
) -> DriverType:
    if n <= 0:
        return DriverType.unknown
    if _suffix_equals(ptr, n, "igb"):
        return DriverType.igb
    if _suffix_equals(ptr, n, "igc"):
        return DriverType.igc
    if _suffix_equals(ptr, n, "ixgbe"):
        return DriverType.ixgbe
    if _suffix_equals(ptr, n, "e1000e"):
        return DriverType.e1000e
    if _suffix_equals(ptr, n, "r8169"):
        return DriverType.r8169
    if _suffix_equals(ptr, n, "r8125"):
        return DriverType.r8125
    if _suffix_equals(ptr, n, "stmmac"):
        return DriverType.stmmac
    if _suffix_equals(ptr, n, "enetc"):
        return DriverType.enetc
    if _suffix_equals(ptr, n, "lan966x"):
        return DriverType.lan966x
    if _suffix_equals(ptr, n, "macb"):
        return DriverType.macb
    if _suffix_equals(ptr, n, "tsnep"):
        return DriverType.tsnep
    return DriverType.unknown


def probe_interface(ifname: String) -> NetCapabilities:
    """Sondea una interfaz concreta mediante sysfs y la tabla de drivers."""
    var base = "/sys/class/net/" + ifname
    if not path_exists(base):
        return NetCapabilities(
            driver=DriverType.unknown,
            has_hw_timestamp=False,
            has_hw_rx_timestamp=False,
            has_launch_time=False,
            has_hw_taprio=False,
            hardware_queues=0,
            is_usb_bus=False,
            is_native_pcie=False,
            max_mtu=1500,
            backend=NetBackend.none,
            probed=False,
        )
    var device_buf = Array[UInt8, DRIVER_LINK_MAX](fill=UInt8(0))
    var device_len = _readlink(base + "/device", device_buf.unsafe_ptr())
    var is_usb = (
        device_len > 0
        and _bytes_contains(device_buf.unsafe_ptr(), device_len, "/usb")
    )
    var is_pci = (
        device_len > 0
        and _bytes_contains(device_buf.unsafe_ptr(), device_len, "/pci")
    )
    var driver_buf = Array[UInt8, DRIVER_LINK_MAX](fill=UInt8(0))
    var driver_len = _readlink(
        base + "/device/driver", driver_buf.unsafe_ptr()
    )
    var driver = _driver_from_buffer(driver_buf.unsafe_ptr(), driver_len)
    var caps = driver_caps(driver)
    var avail: NetBackends = probe(ifname)
    var backend = select(avail)
    return NetCapabilities(
        driver=driver,
        has_hw_timestamp=caps[0],
        has_hw_rx_timestamp=caps[1],
        has_launch_time=caps[2],
        has_hw_taprio=caps[3],
        hardware_queues=caps[4],
        is_usb_bus=is_usb,
        is_native_pcie=is_pci and not is_usb,
        max_mtu=1500,
        backend=backend,
        probed=True,
    )


def classify_nic(caps: NetCapabilities) -> ProtocolSpec:
    """Aplica la heurística de protocolo a partir de las capacidades sondeadas."""
    if not caps.probed or caps.is_usb_bus:
        return ProtocolSpec.auto
    if (
        caps.driver == DriverType.igb
        or caps.driver == DriverType.igc
        or caps.driver == DriverType.ixgbe
    ):
        if caps.has_hw_timestamp and caps.hardware_queues >= 2:
            return ProtocolSpec.ethercat
    if (
        caps.driver == DriverType.stmmac
        or caps.driver == DriverType.enetc
    ):
        if (
            caps.has_hw_timestamp
            and caps.has_hw_taprio
            and caps.hardware_queues >= 4
        ):
            return ProtocolSpec.hybrid
    if caps.has_hw_timestamp and caps.has_hw_taprio:
        return ProtocolSpec.ethercat
    return ProtocolSpec.ethertux


def probe_nic_type(ifname: String) -> ProtocolSpec:
    """Sondea la interfaz y devuelve la especificación de protocolo sugerida."""
    return classify_nic(probe_interface(ifname))

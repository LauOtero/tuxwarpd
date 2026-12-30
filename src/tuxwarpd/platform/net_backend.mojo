"""Sonda y selección del backend de red L2 de tuxwarpd.

Orden de preferencia: DPDK/UIO -> AF_XDP -> AF_PACKET (Linux) y BPF (macOS).
La sonda se ejecuta solo al abrir el puerto, nunca por trama.
"""

from std.ffi import c_int, external_call
from std.format import Writable, Writer
from std.sys.info import CompilationTarget

from tux_framework.sys.fs import path_exists, read_text_or_empty
from tux_framework.sys.power import kernel_probe


enum NetBackend(Equatable, ImplicitlyCopyable, Writable):
    """Backend de acceso L2 ordenado de mayor a menor eficiencia."""

    case none
    case dpdk_uio
    case af_xdp
    case af_packet
    case bpf

    def code(self) -> Int:
        """Código numérico de `tux_net_backend_t`."""
        match self:
            case .none:
                return 0
            case .dpdk_uio:
                return 1
            case .af_xdp:
                return 2
            case .af_packet:
                return 3
            case .bpf:
                return 4

    def bit(self) -> UInt32:
        """Máscara de capacidad `TUX_NET_BIT(b)`."""
        return UInt32(1) << UInt32(self.code())

    def name(self) -> String:
        """Nombre canónico del backend."""
        match self:
            case .none:
                return String("none")
            case .dpdk_uio:
                return String("dpdk-uio")
            case .af_xdp:
                return String("af_xdp")
            case .af_packet:
                return String("af_packet")
            case .bpf:
                return String("bpf")

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.name())


def _from_code(code: Int) -> NetBackend:
    if code == 1:
        return NetBackend.dpdk_uio
    if code == 2:
        return NetBackend.af_xdp
    if code == 3:
        return NetBackend.af_packet
    if code == 4:
        return NetBackend.bpf
    return NetBackend.none


@fieldwise_init
struct NetBackends(Copyable, Movable, ImplicitlyCopyable):
    """Disponibilidad sondeada de cada backend (`tux_net_backends_t`)."""

    var af_packet: Bool
    var af_xdp: Bool
    var bpf: Bool
    var kernel_major: Int
    var dpdk_libs: Bool
    var hugepages: Bool
    var dpdk_bound: Bool
    var is_pci: Bool
    var dpdk_uio: Bool

    def mask(self) -> UInt32:
        """Máscara de bits de los backends disponibles."""
        var out: UInt32 = 0
        if self.dpdk_uio:
            out |= NetBackend.dpdk_uio.bit()
        if self.af_xdp:
            out |= NetBackend.af_xdp.bit()
        if self.af_packet:
            out |= NetBackend.af_packet.bit()
        if self.bpf:
            out |= NetBackend.bpf.bit()
        return out

    def has_backend(self, backend: NetBackend) -> Bool:
        """True si `backend` está disponible según la sonda."""
        match backend:
            case .none:
                return False
            case .dpdk_uio:
                return self.dpdk_uio
            case .af_xdp:
                return self.af_xdp
            case .af_packet:
                return self.af_packet
            case .bpf:
                return self.bpf


def supported_mask() -> UInt32:
    """Máscara de backends compilados/soportados en este SO."""
    comptime if CompilationTarget.is_linux():
        return (
            NetBackend.dpdk_uio.bit()
            | NetBackend.af_xdp.bit()
            | NetBackend.af_packet.bit()
        )
    elif CompilationTarget.is_macos():
        return NetBackend.bpf.bit()
    else:
        return UInt32(0)


def backend_name(backend: NetBackend) -> String:
    """Nombre legible de un backend."""
    return backend.name()


def is_supported(backend: NetBackend) -> Bool:
    """True si el backend está soportado en este SO."""
    return (supported_mask() & backend.bit()) != 0


def select(avail: NetBackends) -> NetBackend:
    """Elige el backend disponible de mayor prioridad (O(1))."""
    var supported = supported_mask()
    if (
        (supported & NetBackend.dpdk_uio.bit()) != 0
        and avail.dpdk_uio
    ):
        return NetBackend.dpdk_uio
    if (supported & NetBackend.af_xdp.bit()) != 0 and avail.af_xdp:
        return NetBackend.af_xdp
    if (supported & NetBackend.af_packet.bit()) != 0 and avail.af_packet:
        return NetBackend.af_packet
    if (supported & NetBackend.bpf.bit()) != 0 and avail.bpf:
        return NetBackend.bpf
    return NetBackend.none


def degrade(avail: NetBackends, preferred: NetBackend) -> NetBackend:
    """Degrada desde `preferred` hacia backends inferiores sin ascender nunca."""
    var supported = supported_mask()
    var idx = 1
    if preferred != NetBackend.none:
        idx = preferred.code()
    while idx <= 4:
        var candidate = _from_code(idx)
        if (
            (supported & candidate.bit()) != 0
            and avail.has_backend(candidate)
        ):
            return candidate
        idx += 1
    return NetBackend.none


def _socket_available(family: Int32, sock_type: Int32) -> Bool:
    var fd = external_call["socket", c_int](
        c_int(family), c_int(sock_type), c_int(0)
    )
    if fd < 0:
        return False
    _ = external_call["close", c_int](fd)
    return True


def _dpdk_libs_available() -> Bool:
    return (
        path_exists("/usr/lib/librte_eal.so")
        or path_exists("/usr/lib64/librte_eal.so")
        or path_exists("/usr/local/lib/librte_eal.so")
        or path_exists("/usr/lib/x86_64-linux-gnu/librte_eal.so")
        or path_exists("/usr/lib/aarch64-linux-gnu/librte_eal.so")
    )


def _hugepages_available() -> Bool:
    var raw = String(read_text_or_empty("/proc/sys/vm/nr_hugepages").strip())
    if raw.byte_length() > 0:
        try:
            if Int(raw) > 0:
                return True
        except:
            pass
    var mem = read_text_or_empty("/proc/meminfo")
    for line_raw in mem.split("\n"):
        var line = line_raw.strip()
        if line.startswith("HugePages_Total:"):
            var parts = line.split(":")
            if len(parts) >= 2:
                try:
                    return Int(String(parts[1].strip())) > 0
                except:
                    return False
    return False


def probe(ifname: String) -> NetBackends:
    """Sondea los backends disponibles para `ifname` (solo en apertura)."""
    var kp = kernel_probe()
    var kmaj = kp.major
    var kmin = kp.minor
    var af_packet = False
    var af_xdp = False
    var bpf = False
    var dpdk_libs = False
    var hugepages = False
    var dpdk_bound = False
    var is_pci = False

    comptime if CompilationTarget.is_linux():
        af_packet = True
        af_xdp = (
            kmaj > 4 or (kmaj == 4 and kmin >= 18)
        ) and _socket_available(Int32(44), Int32(3))
        dpdk_libs = _dpdk_libs_available()
        hugepages = _hugepages_available()
        dpdk_bound = (
            path_exists("/sys/bus/pci/drivers/vfio-pci")
            or path_exists("/sys/bus/pci/drivers/uio_pci_generic")
        )
        is_pci = path_exists("/sys/class/net/" + ifname + "/device")
    comptime if CompilationTarget.is_macos():
        bpf = path_exists("/dev/bpf0") or path_exists("/dev/bpf")

    var dpdk_uio = dpdk_libs and hugepages and is_pci
    return NetBackends(
        af_packet=af_packet,
        af_xdp=af_xdp,
        bpf=bpf,
        kernel_major=kmaj,
        dpdk_libs=dpdk_libs,
        hugepages=hugepages,
        dpdk_bound=dpdk_bound,
        is_pci=is_pci,
        dpdk_uio=dpdk_uio,
    )

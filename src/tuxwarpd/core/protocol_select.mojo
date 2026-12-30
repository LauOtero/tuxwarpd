"""Selección y demultiplexado de protocolo de enlace (EtherCAT/EtherTux)."""

from tuxwarpd.core.types import ProtocolKind, ProtocolSpec

comptime ETHERTYPE_ECAT: UInt16 = 0x88A4
comptime ETHERTYPE_ETUX: UInt16 = 0x88B5


def protocol_default() -> ProtocolKind:
    """Protocolo por defecto del daemon (EtherCAT)."""
    return ProtocolKind.ethercat


def _eq_ci(value: String, expected_lower: String) -> Bool:
    var vb = value.as_bytes()
    var eb = expected_lower.as_bytes()
    if len(vb) != len(eb):
        return False
    for i in range(len(vb)):
        var c = vb[i]
        if c >= UInt8(65) and c <= UInt8(90):
            c = UInt8(c + UInt8(32))
        if c != eb[i]:
            return False
    return True


def protocol_from_string(name: String) -> ProtocolSpec:
    """Resuelve `auto|ethercat|ethertux|hybrid` (insensible a mayúsculas)."""
    var text = String(name.strip())
    if text.byte_length() == 0 or _eq_ci(text, "auto"):
        return ProtocolSpec.auto
    if _eq_ci(text, "ethercat"):
        return ProtocolSpec.ethercat
    if _eq_ci(text, "ethertux"):
        return ProtocolSpec.ethertux
    if _eq_ci(text, "hybrid"):
        return ProtocolSpec.hybrid
    return ProtocolSpec.auto


def protocol_from_env(value: String) -> ProtocolSpec:
    """Resuelve la especificación desde el valor de la variable `PROTOCOL`."""
    var text = String(value.strip())
    if text.byte_length() == 0:
        return ProtocolSpec.auto
    return protocol_from_string(text)


def protocol_name(kind: ProtocolKind) -> String:
    """Nombre canónico del protocolo."""
    return kind.name()


def demux_ethertype(etype: UInt16) -> ProtocolKind:
    """Selecciona el protocolo por EtherType (tabla determinista O(1))."""
    if etype == ETHERTYPE_ECAT:
        return ProtocolKind.ethercat
    return ProtocolKind.ethertux


@fieldwise_init
struct ProtocolPort(Copyable, Movable):
    """Puerto lógico con protocolo activo, EtherType y modo híbrido."""

    var active: ProtocolKind
    var ethertype: UInt16
    var hybrid: Bool

    @staticmethod
    def create(spec: ProtocolSpec = ProtocolSpec.auto) -> ProtocolPort:
        """Crea un puerto a partir de una especificación de configuración."""
        var kind = spec.resolve(protocol_default())
        return ProtocolPort(
            active=kind,
            ethertype=kind.ethertype(),
            hybrid=spec.is_hybrid(),
        )

    def set_proto(mut self, kind: ProtocolKind):
        """Cambia el protocolo activo y su EtherType."""
        self.active = kind
        self.ethertype = kind.ethertype()

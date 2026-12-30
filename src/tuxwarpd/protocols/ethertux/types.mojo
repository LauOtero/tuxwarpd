"""Tipos, enums y constantes de EtherTux v0.1.0 (EtherType 0x88B5)."""

from std.collections import Array
from std.format import Writable, Writer

comptime ET_ETHERTYPE: UInt16 = 0x88B5
comptime ET_ETH_HDR_SIZE: Int = 14
comptime ET_HEADER_SIZE: Int = 26
comptime ET_MAX_FRAME: Int = 1518
comptime ET_MAX_PAYLOAD: Int = 1478
comptime ET_P0_MAX_FRAME: Int = 64
comptime ET_MAX_NODES: Int = 64
comptime ET_MAX_FLOWS: Int = 255
comptime ET_PRIORITIES: Int = 6
comptime ET_MAX_SLOTS: Int = 64
comptime ET_DISCOVERY_REPLY_SIZE: Int = 8
comptime ET_LOCAL_ID_MAX: UInt16 = 0xFFFF
comptime ET_LOCAL_ID_NONE: UInt16 = 0xFFFF
comptime ET_SLOT_FREE: UInt16 = 0xFFFF

comptime ET_MBX_CHANNELS: Int = 8
comptime ET_MBX_SEGMENT_BYTES: Int = 512
comptime ET_MBX_MAX_RETRIES: Int = 3
comptime ET_MBX_ACK_SIZE: Int = 4
comptime ET_MBX_DATA_HDR_SIZE: Int = 8
comptime ET_MBX_BACKOFF_BASE_US: UInt64 = 200
comptime ET_FRM_DEDUP_WINDOW: Int = 16

comptime ET_FLAG_FEC: UInt8 = 0x01
comptime ET_FLAG_PREEMPTABLE: UInt8 = 0x02
comptime ET_FLAG_EXPRESS: UInt8 = 0x04
comptime ET_FLAG_DISCOVERY: UInt8 = 0x08
comptime ET_FLAG_FRM: UInt8 = 0x10


enum EtType(Equatable, ImplicitlyCopyable, Writable):
    """Tipo de PDU EtherTux (`et_type_t`)."""

    case data
    case fec
    case control
    case sync
    case lapm
    case discovery
    case sync_calibrated
    case state_change
    case mailbox_data
    case mailbox_ack
    case sync_report
    case topo_check

    def code(self) -> UInt8:
        """Código de wire del tipo de PDU."""
        match self:
            case .data:
                return UInt8(0x01)
            case .fec:
                return UInt8(0x02)
            case .control:
                return UInt8(0x03)
            case .sync:
                return UInt8(0x04)
            case .lapm:
                return UInt8(0x05)
            case .discovery:
                return UInt8(0x06)
            case .sync_calibrated:
                return UInt8(0x07)
            case .state_change:
                return UInt8(0x08)
            case .mailbox_data:
                return UInt8(0x09)
            case .mailbox_ack:
                return UInt8(0x0A)
            case .sync_report:
                return UInt8(0x0B)
            case .topo_check:
                return UInt8(0x0C)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .data:
                writer.write("data")
            case .fec:
                writer.write("fec")
            case .control:
                writer.write("control")
            case .sync:
                writer.write("sync")
            case .lapm:
                writer.write("lapm")
            case .discovery:
                writer.write("discovery")
            case .sync_calibrated:
                writer.write("sync_calibrated")
            case .state_change:
                writer.write("state_change")
            case .mailbox_data:
                writer.write("mailbox_data")
            case .mailbox_ack:
                writer.write("mailbox_ack")
            case .sync_report:
                writer.write("sync_report")
            case .topo_check:
                writer.write("topo_check")


def et_type_from_code(code: UInt8) -> EtType:
    """Convierte el código de wire en `EtType` (device_fault si inválido)."""
    if code == UInt8(0x01):
        return EtType.data
    if code == UInt8(0x02):
        return EtType.fec
    if code == UInt8(0x03):
        return EtType.control
    if code == UInt8(0x04):
        return EtType.sync
    if code == UInt8(0x05):
        return EtType.lapm
    if code == UInt8(0x06):
        return EtType.discovery
    if code == UInt8(0x07):
        return EtType.sync_calibrated
    if code == UInt8(0x08):
        return EtType.state_change
    if code == UInt8(0x09):
        return EtType.mailbox_data
    if code == UInt8(0x0A):
        return EtType.mailbox_ack
    if code == UInt8(0x0B):
        return EtType.sync_report
    return EtType.topo_check


def et_type_name(code: UInt8) -> String:
    """Nombre legible de un tipo de PDU a partir de su código."""
    if code == UInt8(0x01):
        return String("data")
    if code == UInt8(0x02):
        return String("fec")
    if code == UInt8(0x03):
        return String("control")
    if code == UInt8(0x04):
        return String("sync")
    if code == UInt8(0x05):
        return String("lapm")
    if code == UInt8(0x06):
        return String("discovery")
    if code == UInt8(0x07):
        return String("sync_calibrated")
    if code == UInt8(0x08):
        return String("state_change")
    if code == UInt8(0x09):
        return String("mailbox_data")
    if code == UInt8(0x0A):
        return String("mailbox_ack")
    if code == UInt8(0x0B):
        return String("sync_report")
    return String("topo_check")


enum EtPriority(Equatable, ImplicitlyCopyable, Writable):
    """Prioridades de servicio EtherTux P0..P5."""

    case p0
    case p1
    case p2
    case p3
    case p4
    case p5

    def code(self) -> UInt8:
        match self:
            case .p0:
                return UInt8(0)
            case .p1:
                return UInt8(1)
            case .p2:
                return UInt8(2)
            case .p3:
                return UInt8(3)
            case .p4:
                return UInt8(4)
            case .p5:
                return UInt8(5)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("p{}".format(self.code()))


def et_priority_from_code(code: UInt8) -> EtPriority:
    """Convierte un código de prioridad 0..5 en `EtPriority` (satélite a P5)."""
    if code == UInt8(0):
        return EtPriority.p0
    if code == UInt8(1):
        return EtPriority.p1
    if code == UInt8(2):
        return EtPriority.p2
    if code == UInt8(3):
        return EtPriority.p3
    if code == UInt8(4):
        return EtPriority.p4
    return EtPriority.p5


enum EtState(Equatable, ImplicitlyCopyable, Writable):
    """Estados del EtherTux State Machine (ET-ESM)."""

    case init
    case config
    case safe
    case op
    case fault

    def code(self) -> UInt8:
        match self:
            case .init:
                return UInt8(0)
            case .config:
                return UInt8(1)
            case .safe:
                return UInt8(2)
            case .op:
                return UInt8(3)
            case .fault:
                return UInt8(4)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .init:
                writer.write("init")
            case .config:
                writer.write("config")
            case .safe:
                writer.write("safe")
            case .op:
                writer.write("op")
            case .fault:
                writer.write("fault")


enum EtFecMode(Equatable, ImplicitlyCopyable, Writable):
    """Perfil FEC Reed-Solomon (0=off, 1=RS(10,8), 2=RS(16,8))."""

    case off
    case light
    case robust

    def code(self) -> UInt8:
        match self:
            case .off:
                return UInt8(0)
            case .light:
                return UInt8(1)
            case .robust:
                return UInt8(2)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .off:
                writer.write("off")
            case .light:
                writer.write("light")
            case .robust:
                writer.write("robust")


enum EtSyncStatus(Equatable, ImplicitlyCopyable, Writable):
    """Estado de sincronización de un nodo EtherTux."""

    case ok
    case warn
    case out_of_sync

    def code(self) -> UInt8:
        match self:
            case .ok:
                return UInt8(0)
            case .warn:
                return UInt8(1)
            case .out_of_sync:
                return UInt8(2)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .ok:
                writer.write("ok")
            case .warn:
                writer.write("warn")
            case .out_of_sync:
                writer.write("out_of_sync")


enum EtMbxState(Equatable, ImplicitlyCopyable, Writable):
    """Estado de un canal de mailbox EtherTux."""

    case idle
    case sending
    case wait_ack
    case done
    case failed

    def code(self) -> UInt8:
        match self:
            case .idle:
                return UInt8(0)
            case .sending:
                return UInt8(1)
            case .wait_ack:
                return UInt8(2)
            case .done:
                return UInt8(3)
            case .failed:
                return UInt8(4)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .idle:
                writer.write("idle")
            case .sending:
                writer.write("sending")
            case .wait_ack:
                writer.write("wait_ack")
            case .done:
                writer.write("done")
            case .failed:
                writer.write("failed")


enum EtAalidResult(Equatable, ImplicitlyCopyable, Writable):
    """Resultado de admisión en la autoridad de ID local (AALID)."""

    case ok
    case collision
    case duplicate
    case clone
    case full
    case invalid

    def code(self) -> UInt8:
        match self:
            case .ok:
                return UInt8(0)
            case .collision:
                return UInt8(1)
            case .duplicate:
                return UInt8(2)
            case .clone:
                return UInt8(3)
            case .full:
                return UInt8(4)
            case .invalid:
                return UInt8(5)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .ok:
                writer.write("ok")
            case .collision:
                writer.write("collision")
            case .duplicate:
                writer.write("duplicate")
            case .clone:
                writer.write("clone")
            case .full:
                writer.write("full")
            case .invalid:
                writer.write("invalid")


enum EtTxMode(Equatable, ImplicitlyCopyable, Writable):
    """Modo de transmisión del maestro EtherTux."""

    case tx_auto
    case tx_syscall
    case tx_ring

    def code(self) -> UInt8:
        match self:
            case .tx_auto:
                return UInt8(0)
            case .tx_syscall:
                return UInt8(1)
            case .tx_ring:
                return UInt8(2)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .tx_auto:
                writer.write("auto")
            case .tx_syscall:
                writer.write("syscall")
            case .tx_ring:
                writer.write("ring")


@fieldwise_init
struct EtHeader(Copyable, Movable, ImplicitlyCopyable):
    """Cabecera EtherTux (26 bytes en el wire; `rx_timestamp` solo host)."""

    var type: UInt8
    var priority: UInt8
    var flags: UInt8
    var state: UInt8
    var flow_id: UInt8
    var seq_num: UInt32
    var tx_timestamp: UInt64
    var rx_timestamp: UInt64
    var wkc: UInt16
    var block_id: UInt16
    var flow_count: UInt8
    var crc32: UInt32


def empty_et_header() -> EtHeader:
    """Cabecera EtherTux inicializada a cero con `flow_count=1`."""
    return EtHeader(
        type=EtType.data.code(),
        priority=EtPriority.p0.code(),
        flags=UInt8(0),
        state=EtState.op.code(),
        flow_id=UInt8(1),
        seq_num=UInt32(0),
        tx_timestamp=UInt64(0),
        rx_timestamp=UInt64(0),
        wkc=UInt16(0),
        block_id=UInt16(0),
        flow_count=UInt8(1),
        crc32=UInt32(0),
    )


@fieldwise_init
struct EtSlot(Copyable, Movable, ImplicitlyCopyable):
    """Ranura temporal del superframe TDMA EtherTux."""

    var priority: UInt8
    var node: UInt16
    var frame_bytes: UInt16
    var offset_ns: UInt32


@fieldwise_init
struct EtNodeInfo(Copyable, Movable):
    """Estado de un nodo en la tabla de topología EtherTux."""

    var id: UInt16
    var mac: Array[UInt8, 6]
    var link_mbps: UInt16
    var buffer_bytes: UInt16
    var fec_supported: Bool
    var slot: UInt16
    var state: EtState
    var last_wkc: UInt16
    var expected_wkc: UInt16
    var wkc_mismatch_count: UInt8
    var sync_offset_ns: Int
    var sync_status: EtSyncStatus
    var last_seen_ns: UInt64


def empty_mac() -> Array[UInt8, 6]:
    """MAC de seis bytes en cero."""
    return Array[UInt8, 6](fill=UInt8(0))


def empty_et_node() -> EtNodeInfo:
    """Nodo de topología vacío."""
    return EtNodeInfo(
        id=UInt16(0),
        mac=empty_mac(),
        link_mbps=UInt16(0),
        buffer_bytes=UInt16(0),
        fec_supported=False,
        slot=ET_SLOT_FREE,
        state=EtState.init,
        last_wkc=UInt16(0),
        expected_wkc=UInt16(0),
        wkc_mismatch_count=UInt8(0),
        sync_offset_ns=0,
        sync_status=EtSyncStatus.ok,
        last_seen_ns=UInt64(0),
    )

"""Tipos, enums y constantes de EtherCAT (IEC 61158 / ETG.1000)."""

from std.format import Writable, Writer

comptime EC_ETHERTYPE: UInt16 = 0x88A4
comptime EC_MAX_SLAVES: Int = 64
comptime EC_MAX_FRAME: Int = 1518
comptime EC_MAX_DATAGRAM_DATA: Int = 1024
comptime EC_MAX_SM: Int = 8
comptime EC_MAX_FMMU: Int = 4
comptime EC_MAX_MAILBOX: Int = 256
comptime EC_MAX_INTERFACES: Int = 16
comptime EC_BROADCAST_ADDR: UInt16 = 0x0000
comptime EC_NODE_OFFSET: UInt16 = 0x1000

comptime EC_ETH_HDR_LEN: Int = 14
comptime EC_ECAT_HDR_LEN: Int = 2
comptime EC_DGR_HDR_LEN: Int = 10
comptime EC_WKC_LEN: Int = 2
comptime EC_MORE_BIT: UInt16 = 0x8000
comptime EC_LEN_MASK: UInt16 = 0x07FF
comptime EC_TYPE_SHIFT: UInt16 = 12
comptime EC_TYPE_VAL: UInt16 = 1

# Registros ESC relevantes.
comptime EC_REG_TYPE: UInt16 = 0x0000
comptime EC_REG_REVISION: UInt16 = 0x0008
comptime EC_REG_STATION_ADDR: UInt16 = 0x0010
comptime EC_REG_STATION_ALIAS: UInt16 = 0x0012
comptime EC_REG_DL_STATUS: UInt16 = 0x0110
comptime EC_REG_AL_CONTROL: UInt16 = 0x0120
comptime EC_REG_AL_STATUS: UInt16 = 0x0130
comptime EC_REG_AL_STATUS_CODE: UInt16 = 0x0134
comptime EC_REG_RX_ERROR: UInt16 = 0x0300
comptime EC_REG_CRC_ERROR: UInt16 = 0x0308
comptime EC_REG_WD_COUNTER: UInt16 = 0x0442
comptime EC_REG_DC_SYSTEM_TIME: UInt16 = 0x0910
comptime EC_REG_DC_SYNC_ACT: UInt16 = 0x0981
comptime EC_REG_DC_START0: UInt16 = 0x0990
comptime EC_REG_DC_CYCLE0: UInt16 = 0x09A0
comptime EC_REG_FMMU0: UInt16 = 0x0600
comptime EC_REG_SM0: UInt16 = 0x0800

# Protocolos de buzón anunciables.
comptime EC_MBX_AOE: UInt16 = 0x0001
comptime EC_MBX_EOE: UInt16 = 0x0002
comptime EC_MBX_COE: UInt16 = 0x0004
comptime EC_MBX_FOE: UInt16 = 0x0008
comptime EC_MBX_SOE: UInt16 = 0x0010
comptime EC_MBX_VOE: UInt16 = 0x0020


enum EcCmd(Equatable, ImplicitlyCopyable, Writable):
    """Comandos de datagrama EtherCAT."""

    case nop
    case aprd
    case apwr
    case aprw
    case fprd
    case fpwr
    case fprw
    case brd
    case bwr
    case brw
    case lrd
    case lwr
    case lrw
    case armw
    case frmw

    def code(self) -> UInt8:
        """Código de comando EtherCAT."""
        match self:
            case .nop:
                return UInt8(0)
            case .aprd:
                return UInt8(1)
            case .apwr:
                return UInt8(2)
            case .aprw:
                return UInt8(3)
            case .fprd:
                return UInt8(4)
            case .fpwr:
                return UInt8(5)
            case .fprw:
                return UInt8(6)
            case .brd:
                return UInt8(7)
            case .bwr:
                return UInt8(8)
            case .brw:
                return UInt8(9)
            case .lrd:
                return UInt8(10)
            case .lwr:
                return UInt8(11)
            case .lrw:
                return UInt8(12)
            case .armw:
                return UInt8(13)
            case .frmw:
                return UInt8(14)

    def write_to(self, mut writer: Some[Writer]):
        writer.write("ec_cmd({})".format(self.code()))


enum EcState(Equatable, ImplicitlyCopyable, Writable):
    """Estados de la máquina de aplicación EtherCAT (AL)."""

    case none
    case init
    case preop
    case boot
    case safeop
    case op
    case ack

    def code(self) -> UInt8:
        """Código de estado AL."""
        match self:
            case .none:
                return UInt8(0x00)
            case .init:
                return UInt8(0x01)
            case .preop:
                return UInt8(0x02)
            case .boot:
                return UInt8(0x03)
            case .safeop:
                return UInt8(0x04)
            case .op:
                return UInt8(0x08)
            case .ack:
                return UInt8(0x10)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .none:
                writer.write("none")
            case .init:
                writer.write("init")
            case .preop:
                writer.write("preop")
            case .boot:
                writer.write("boot")
            case .safeop:
                writer.write("safeop")
            case .op:
                writer.write("op")
            case .ack:
                writer.write("ack")


@fieldwise_init
struct EcDatagram(Copyable, Movable, ImplicitlyCopyable):
    """Vista de un datagrama EtherCAT dentro de una trama."""

    var cmd: UInt8
    var index: UInt8
    var adp: UInt16
    var ado: UInt16
    var address: UInt32
    var data_len: UInt16
    var irq: UInt16
    var working_counter: UInt16
    var more: Bool
    var data_offset: Int
    var next_offset: Int


def empty_datagram() -> EcDatagram:
    """Datagrama vacío."""
    return EcDatagram(
        cmd=UInt8(0),
        index=UInt8(0),
        adp=UInt16(0),
        ado=UInt16(0),
        address=UInt32(0),
        data_len=UInt16(0),
        irq=UInt16(0),
        working_counter=UInt16(0),
        more=False,
        data_offset=0,
        next_offset=0,
    )


@fieldwise_init
struct EcSlave(Copyable, Movable, ImplicitlyCopyable):
    """Descriptor de un esclavo EtherCAT tras el escaneo/configuración."""

    var position: UInt16
    var station_addr: UInt16
    var alias: UInt16
    var config_addr: UInt16
    var vendor_id: UInt32
    var product_code: UInt32
    var revision: UInt32
    var serial: UInt32
    var al_state: UInt8
    var al_status_code: UInt16
    var dl_status: UInt16
    var ports: UInt8
    var has_dc: Bool
    var is_lost: Bool
    var mbx_proto: UInt16
    var i_bytes: UInt32
    var o_bytes: UInt32
    var i_offset: UInt32
    var o_offset: UInt32
    var dc_offset: Int
    var dc_delay: Int


def empty_slave() -> EcSlave:
    """Esclavo EtherCAT vacío."""
    return EcSlave(
        position=UInt16(0),
        station_addr=UInt16(0),
        alias=UInt16(0),
        config_addr=UInt16(0),
        vendor_id=UInt32(0),
        product_code=UInt32(0),
        revision=UInt32(0),
        serial=UInt32(0),
        al_state=UInt8(0),
        al_status_code=UInt16(0),
        dl_status=UInt16(0),
        ports=UInt8(0),
        has_dc=False,
        is_lost=False,
        mbx_proto=UInt16(0),
        i_bytes=UInt32(0),
        o_bytes=UInt32(0),
        i_offset=UInt32(0),
        o_offset=UInt32(0),
        dc_offset=0,
        dc_delay=0,
    )

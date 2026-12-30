"""Buzón EtherCAT y CoE/SDO (cabeceras y peticiones/respuestas expeditas)."""

from std.memory import ImmPointer, MutPointer

from tux_framework.wire.pdu_codec import (
    read_u16_le,
    write_u16_le,
    write_u32_le,
)

comptime EC_MBX_HDR_LEN: Int = 6
comptime EC_COE_DATA_OFFSET: Int = 14
comptime EC_MBXTYPE_COE: UInt8 = 0x03
comptime EC_MBXTYPE_MASK: UInt8 = 0x0F
comptime EC_COE_HDR_LEN: Int = 8

comptime EC_SDO_UP_REQ: UInt8 = 0x40
comptime EC_SDO_DOWN_INIT: UInt8 = 0x21
comptime EC_SDO_DOWN_EXP: UInt8 = 0x23
comptime EC_SDO_UP_SEG_REQ: UInt8 = 0x60
comptime EC_SDO_ABORT: UInt8 = 0x80
comptime EC_SDO_FLAG_SIZE: UInt8 = 0x01
comptime EC_SDO_FLAG_EXP: UInt8 = 0x02
comptime EC_SDO_FLAG_N_MASK: UInt8 = 0x0C
comptime EC_COE_SDORES: UInt8 = 0x03
comptime EC_COE_SDOREQ: UInt8 = 0x01


@fieldwise_init
struct MbxHeader(Copyable, Movable, ImplicitlyCopyable):
    """Cabecera de buzón EtherCAT (6 bytes)."""

    var length: UInt16
    var address: UInt16
    var channel: UInt8
    var mbx_type: UInt8


def build_mbx_header(
    dst: MutPointer[UInt8, _],
    length: UInt16,
    address: UInt16,
    channel: UInt8,
    mbx_type: UInt8,
) -> Int:
    """Serializa una cabecera de buzón de 6 bytes."""
    write_u16_le(dst, 0, length)
    write_u16_le(dst, 2, address)
    dst.unsafe_store(4, channel)
    dst.unsafe_store(5, mbx_type)
    return EC_MBX_HDR_LEN


def parse_mbx_header(
    inp: ImmPointer[UInt8, _], n: Int
) -> Tuple[Bool, MbxHeader]:
    """Parsea una cabecera de buzón; `(False, vacía)` si falta longitud."""
    if n < EC_MBX_HDR_LEN:
        return (
            False,
            MbxHeader(
                length=UInt16(0),
                address=UInt16(0),
                channel=UInt8(0),
                mbx_type=UInt8(0),
            ),
        )
    return (
        True,
        MbxHeader(
            length=read_u16_le(inp, 0),
            address=read_u16_le(inp, 2),
            channel=inp.unsafe_load(4),
            mbx_type=inp.unsafe_load(5),
        ),
    )


def build_sdo_read_request(
    dst: MutPointer[UInt8, _],
    index: UInt16,
    subindex: UInt8,
) -> Int:
    """CoE SDO upload request (14 bytes: buzón + cabecera CoE)."""
    write_u16_le(dst, 0, UInt16(EC_COE_HDR_LEN))
    write_u16_le(dst, 2, UInt16(0))
    dst.unsafe_store(4, UInt8(0))
    dst.unsafe_store(5, EC_MBXTYPE_COE)
    write_u16_le(dst, 6, UInt16(0))
    dst.unsafe_store(8, EC_SDO_UP_REQ)
    dst.unsafe_store(9, UInt8(0))
    write_u16_le(dst, 10, index)
    dst.unsafe_store(12, subindex)
    dst.unsafe_store(13, UInt8(0))
    return EC_COE_DATA_OFFSET


def build_sdo_write_expedited(
    dst: MutPointer[UInt8, _],
    dst_cap: Int,
    index: UInt16,
    subindex: UInt8,
    data: ImmPointer[UInt8, _],
    data_len: Int,
) -> Int:
    """CoE SDO download expedito (1..4 bytes); 0 si excede o no cabe."""
    if data_len < 0 or data_len > 4:
        return 0
    var total = EC_COE_DATA_OFFSET + 4
    if dst_cap < total:
        return 0
    write_u16_le(dst, 0, UInt16(EC_COE_HDR_LEN + 4))
    write_u16_le(dst, 2, UInt16(0))
    dst.unsafe_store(4, UInt8(0))
    dst.unsafe_store(5, EC_MBXTYPE_COE)
    write_u16_le(dst, 6, UInt16(0))
    dst.unsafe_store(8, EC_SDO_DOWN_EXP)
    dst.unsafe_store(9, UInt8(0))
    write_u16_le(dst, 10, index)
    dst.unsafe_store(12, subindex)
    var flags = EC_SDO_FLAG_SIZE | EC_SDO_FLAG_EXP
    flags = flags | (UInt8((4 - data_len) & 3) << UInt8(2))
    dst.unsafe_store(13, flags)
    for i in range(4):
        var b: UInt8 = 0
        if i < data_len:
            b = data.unsafe_load(i)
        dst.unsafe_store(EC_COE_DATA_OFFSET + i, b)
    return total


def build_sdo_write_init(
    dst: MutPointer[UInt8, _],
    dst_cap: Int,
    index: UInt16,
    subindex: UInt8,
    total_size: UInt32,
) -> Int:
    """CoE SDO download init para transferencias segmentadas (>4 bytes)."""
    var total = EC_COE_DATA_OFFSET + 4
    if dst_cap < total:
        return 0
    write_u16_le(dst, 0, UInt16(EC_COE_HDR_LEN + 4))
    write_u16_le(dst, 2, UInt16(0))
    dst.unsafe_store(4, UInt8(0))
    dst.unsafe_store(5, EC_MBXTYPE_COE)
    write_u16_le(dst, 6, UInt16(0))
    dst.unsafe_store(8, EC_SDO_DOWN_INIT)
    dst.unsafe_store(9, UInt8(0))
    write_u16_le(dst, 10, index)
    dst.unsafe_store(12, subindex)
    dst.unsafe_store(13, EC_SDO_FLAG_SIZE)
    write_u32_le(dst, EC_COE_DATA_OFFSET, total_size)
    return total


@fieldwise_init
struct SdoResponse(Copyable, Movable, ImplicitlyCopyable):
    """Vista parseada de una respuesta CoE/SDO."""

    var valid: Bool
    var aborted: Bool
    var service: UInt8
    var index: UInt16
    var subindex: UInt8
    var flags: UInt8
    var data_offset: Int
    var data_len: Int


def parse_sdo_response(
    inp: ImmPointer[UInt8, _], n: Int
) -> SdoResponse:
    """Parsea una respuesta CoE/SDO del buzón (expedita o abort)."""
    if n < EC_COE_DATA_OFFSET:
        return SdoResponse(
            valid=False,
            aborted=False,
            service=UInt8(0),
            index=UInt16(0),
            subindex=UInt8(0),
            flags=UInt8(0),
            data_offset=0,
            data_len=0,
        )
    var mbx_type = inp.unsafe_load(5) & EC_MBXTYPE_MASK
    if mbx_type != EC_MBXTYPE_COE:
        return SdoResponse(
            valid=False,
            aborted=False,
            service=UInt8(0),
            index=UInt16(0),
            subindex=UInt8(0),
            flags=UInt8(0),
            data_offset=0,
            data_len=0,
        )
    var service = inp.unsafe_load(8)
    var index = read_u16_le(inp, 10)
    var subindex = inp.unsafe_load(12)
    var flags = inp.unsafe_load(13)
    var aborted = (service & UInt8(0xE0)) == EC_SDO_ABORT
    var data_len = 0
    if not aborted and (service & UInt8(0x0F)) == EC_COE_SDORES:
        if (flags & EC_SDO_FLAG_EXP) != UInt8(0):
            data_len = 4 - Int((flags & EC_SDO_FLAG_N_MASK) >> UInt8(2))
    var payload_len = n - EC_COE_DATA_OFFSET
    if data_len > payload_len:
        data_len = payload_len
    return SdoResponse(
        valid=True,
        aborted=aborted,
        service=service,
        index=index,
        subindex=subindex,
        flags=flags,
        data_offset=EC_COE_DATA_OFFSET,
        data_len=data_len,
    )

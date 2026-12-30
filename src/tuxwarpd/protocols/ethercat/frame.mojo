"""Codec de tramas y datagramas EtherCAT (cabecera 2 B + datagramas)."""

from std.memory import ImmPointer, MutPointer, unsafe_memmove

from tux_framework.wire.pdu_codec import (
    read_u16_le,
    write_u16_le,
)
from tuxwarpd.protocols.ethercat.types import (
    EC_DGR_HDR_LEN,
    EC_ECAT_HDR_LEN,
    EC_ETH_HDR_LEN,
    EC_ETHERTYPE,
    EC_LEN_MASK,
    EC_MAX_DATAGRAM_DATA,
    EC_MORE_BIT,
    EC_TYPE_SHIFT,
    EC_TYPE_VAL,
    EC_WKC_LEN,
    EcDatagram,
    empty_datagram,
)


def frame_header(
    dst: MutPointer[UInt8, _], datagram_bytes: Int
) -> UInt16:
    """Escribe la cabecera EtherCAT de 2 B (longitud 11 bits + tipo=1)."""
    var value = UInt16(
        (UInt16(datagram_bytes) & EC_LEN_MASK)
        | (EC_TYPE_VAL << EC_TYPE_SHIFT)
    )
    write_u16_le(dst, 0, value)
    return value


def frame_header_length(raw: UInt16) -> UInt16:
    """Longitud de datagramas (11 bits) de la cabecera EtherCAT."""
    return raw & EC_LEN_MASK


def frame_header_type(raw: UInt16) -> UInt16:
    """Tipo de cabecera EtherCAT (bits 12..15)."""
    return (raw >> EC_TYPE_SHIFT) & UInt16(0x0F)


def write_eth_header(
    dst: MutPointer[UInt8, _],
    dst_mac: ImmPointer[UInt8, _],
    src_mac: ImmPointer[UInt8, _],
) -> Int:
    """Escribe cabecera Ethernet II con EtherType EtherCAT (big-endian)."""
    unsafe_memmove(dest=dst, src=dst_mac, count=6)
    unsafe_memmove(dest=dst.unsafe_offset(6), src=src_mac, count=6)
    var etype = EC_ETHERTYPE
    dst.unsafe_store(12, UInt8((etype >> UInt16(8)) & UInt16(0xFF)))
    dst.unsafe_store(13, UInt8(etype & UInt16(0xFF)))
    return EC_ETH_HDR_LEN


def datagram_build(
    dst: MutPointer[UInt8, _],
    dst_size: Int,
    cmd: UInt8,
    index: UInt8,
    address: UInt32,
    data: ImmPointer[UInt8, _],
    data_len: Int,
    more: Bool,
) -> Int:
    """Construye un datagrama completo (cabecera 10 B + datos + WKC 2 B)."""
    if data_len < 0 or data_len > EC_MAX_DATAGRAM_DATA:
        return 0
    var total = EC_DGR_HDR_LEN + data_len + EC_WKC_LEN
    if dst_size < total:
        return 0
    var adp = UInt16(address & UInt32(0xFFFF))
    var ado = UInt16((address >> UInt32(16)) & UInt32(0xFFFF))
    var dlength = UInt16(data_len) & EC_LEN_MASK
    if more:
        dlength = dlength | EC_MORE_BIT
    dst.unsafe_store(0, cmd)
    dst.unsafe_store(1, index)
    write_u16_le(dst, 2, adp)
    write_u16_le(dst, 4, ado)
    write_u16_le(dst, 6, dlength)
    write_u16_le(dst, 8, UInt16(0))
    if data_len > 0:
        unsafe_memmove(
            dest=dst.unsafe_offset(EC_DGR_HDR_LEN),
            src=data,
            count=data_len,
        )
    write_u16_le(dst, EC_DGR_HDR_LEN + data_len, UInt16(0))
    return total


def datagram_parse(
    inp: ImmPointer[UInt8, _], in_len: Int, offset: Int
) -> Tuple[Int, EcDatagram]:
    """Parsea un datagrama en `offset`; `(consumidos, vista)` o `(0, vacío)`."""
    if offset < 0 or offset + EC_DGR_HDR_LEN + EC_WKC_LEN > in_len:
        return (0, empty_datagram())
    var cmd = inp.unsafe_load(offset)
    var index = inp.unsafe_load(offset + 1)
    var adp = read_u16_le(inp, offset + 2)
    var ado = read_u16_le(inp, offset + 4)
    var dlength = read_u16_le(inp, offset + 6)
    var irq = read_u16_le(inp, offset + 8)
    var data_len = dlength & EC_LEN_MASK
    var more = (dlength & EC_MORE_BIT) != UInt16(0)
    if Int(data_len) > EC_MAX_DATAGRAM_DATA:
        return (0, empty_datagram())
    var data_offset = offset + EC_DGR_HDR_LEN
    var wkc_offset = data_offset + Int(data_len)
    if wkc_offset + EC_WKC_LEN > in_len:
        return (0, empty_datagram())
    var wkc = read_u16_le(inp, wkc_offset)
    var next_offset = wkc_offset + EC_WKC_LEN
    if more:
        if next_offset + EC_DGR_HDR_LEN + EC_WKC_LEN > in_len:
            return (0, empty_datagram())
    var dg = EcDatagram(
        cmd=cmd,
        index=index,
        adp=adp,
        ado=ado,
        address=UInt32(adp) | (UInt32(ado) << UInt32(16)),
        data_len=data_len,
        irq=irq,
        working_counter=wkc,
        more=more,
        data_offset=data_offset,
        next_offset=next_offset,
    )
    return (next_offset - offset, dg)


def count_datagrams(inp: ImmPointer[UInt8, _], in_len: Int) -> Int:
    """Cuenta los datagramas encadenados de una trama (ignorando cabecera EC)."""
    var offset = EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN
    var count = 0
    while offset < in_len:
        var res = datagram_parse(inp, in_len, offset)
        if res[0] == 0:
            return -1
        count += 1
        var dg = res[1]
        offset = dg.next_offset
        if not dg.more:
            break
    return count

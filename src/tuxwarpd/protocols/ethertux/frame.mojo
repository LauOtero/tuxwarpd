"""Codec de PDU EtherTux (cabecera de 26 B + payload + CRC-32C).

La serialización little-endian se delega en `tux_framework.wire.pdu_codec` y el
CRC-32C/Castagnoli en la ruta acelerada de `tuxwarpd.hardware.hwaccel` (sobre
`tux_framework.crc`, con instrucción CRC32 en SBC y periférico CRC-32C en MCU). El CRC
se calcula sobre la trama contigua completa para evitar la recombinación GF(2)
de dos segmentos en el camino caliente.
"""

from std.collections import Array
from std.memory import (
    ImmPointer,
    MutPointer,
    unsafe_memmove,
    unsafe_stack_allocation,
)

from contracts.errors import HalError, HalErrorKind
from tux_framework.crc.hw import CrcPlan
from tux_framework.wire.pdu_codec import (
    read_u16_le,
    read_u32_le,
    read_u64_le,
    write_u16_le,
    write_u32_le,
    write_u64_le,
)
from tuxwarpd.hardware.hwaccel import (
    crc32c,
    crc32c_plan,
    crc32c_two_segments,
)
from tuxwarpd.protocols.ethertux.types import (
    ET_ETHERTYPE,
    ET_ETH_HDR_SIZE,
    ET_HEADER_SIZE,
    ET_MAX_PAYLOAD,
    ET_P0_MAX_FRAME,
    EtHeader,
    EtPriority,
    EtState,
)


def _serialize_header(
    dst: MutPointer[UInt8, _],
    h: EtHeader,
    crc_zero: Bool,
):
    """Escribe la cabecera de 26 B en `dst` (LE, sin copias)."""
    dst.unsafe_store(0, h.type)
    dst.unsafe_store(1, h.priority)
    dst.unsafe_store(2, h.flags)
    dst.unsafe_store(3, h.state)
    dst.unsafe_store(4, h.flow_id)
    write_u32_le(dst, 5, h.seq_num)
    write_u64_le(dst, 9, h.tx_timestamp)
    write_u16_le(dst, 17, h.wkc)
    write_u16_le(dst, 19, h.block_id)
    dst.unsafe_store(21, h.flow_count)
    if crc_zero:
        write_u32_le(dst, 22, UInt32(0))
    else:
        write_u32_le(dst, 22, h.crc32)


def _parse_header(src: ImmPointer[UInt8, _]) -> EtHeader:
    """Lee la cabecera de 26 B desde `src` con `rx_timestamp=0`."""
    return EtHeader(
        type=src.unsafe_load(0),
        priority=src.unsafe_load(1),
        flags=src.unsafe_load(2),
        state=src.unsafe_load(3),
        flow_id=src.unsafe_load(4),
        seq_num=read_u32_le(src, 5),
        tx_timestamp=read_u64_le(src, 9),
        rx_timestamp=UInt64(0),
        wkc=read_u16_le(src, 17),
        block_id=read_u16_le(src, 19),
        flow_count=src.unsafe_load(21),
        crc32=read_u32_le(src, 22),
    )


def header_build(
    dst: MutPointer[UInt8, _], h: EtHeader
) -> Int:
    """Serializa la cabecera (CRC a cero) y devuelve 26."""
    _serialize_header(dst, h, True)
    return ET_HEADER_SIZE


def et_crc(
    h: EtHeader,
    payload: ImmPointer[UInt8, _],
    payload_len: Int,
) -> UInt32:
    """CRC-32C/Castagnoli de cabecera (CRC a cero) || payload."""
    var header = Array[UInt8, ET_HEADER_SIZE](fill=UInt8(0))
    _serialize_header(header.unsafe_ptr(), h, True)
    if payload_len <= 0:
        return crc32c(header.unsafe_ptr().as_imm(), ET_HEADER_SIZE)
    if payload_len > ET_MAX_PAYLOAD:
        return crc32c_two_segments(
            header.unsafe_ptr().as_imm(),
            ET_HEADER_SIZE,
            payload,
            payload_len,
        )
    var tmp = unsafe_stack_allocation[
        ET_HEADER_SIZE + ET_MAX_PAYLOAD, UInt8
    ]()
    unsafe_memmove(
        dest=tmp,
        src=header.unsafe_ptr().as_imm(),
        count=ET_HEADER_SIZE,
    )
    unsafe_memmove(
        dest=tmp.unsafe_offset(ET_HEADER_SIZE),
        src=payload,
        count=payload_len,
    )
    return crc32c(tmp.as_imm(), ET_HEADER_SIZE + payload_len)


def pdu_build_plan(
    dst: MutPointer[UInt8, _],
    dst_size: Int,
    h: EtHeader,
    payload: ImmPointer[UInt8, _],
    payload_len: Int,
    plan: CrcPlan,
) -> Int:
    """Construye la PDU EtherTux usando un plan CRC congelado."""
    if payload_len < 0 or payload_len > ET_MAX_PAYLOAD:
        return 0
    var total = ET_HEADER_SIZE + payload_len
    if dst_size < total:
        return 0
    if (
        h.priority == EtPriority.p0.code()
        and total > ET_P0_MAX_FRAME
    ):
        return 0
    _serialize_header(dst, h, True)
    if payload_len > 0:
        unsafe_memmove(
            dest=dst.unsafe_offset(ET_HEADER_SIZE),
            src=payload,
            count=payload_len,
        )
    var crc = crc32c_plan(plan, dst.as_imm(), total)
    write_u32_le(dst, 22, crc)
    return total


def pdu_build(
    dst: MutPointer[UInt8, _],
    dst_size: Int,
    h: EtHeader,
    payload: ImmPointer[UInt8, _],
    payload_len: Int,
) -> Int:
    """Construye la PDU EtherTux completa; 0 si excede tamaño o P0."""
    return pdu_build_plan(
        dst, dst_size, h, payload, payload_len, CrcPlan.software()
    )


def pdu_build_header(
    dst: MutPointer[UInt8, _],
    h: EtHeader,
    payload: ImmPointer[UInt8, _],
    payload_len: Int,
) -> Int:
    """Construye solo la cabecera con CRC calculado sobre payload."""
    if payload_len < 0 or payload_len > ET_MAX_PAYLOAD:
        return 0
    var total = ET_HEADER_SIZE + payload_len
    if (
        h.priority == EtPriority.p0.code()
        and total > ET_P0_MAX_FRAME
    ):
        return 0
    _serialize_header(dst, h, True)
    var tmp = unsafe_stack_allocation[
        ET_HEADER_SIZE + ET_MAX_PAYLOAD, UInt8
    ]()
    unsafe_memmove(
        dest=tmp, src=dst.as_imm(), count=ET_HEADER_SIZE
    )
    if payload_len > 0:
        unsafe_memmove(
            dest=tmp.unsafe_offset(ET_HEADER_SIZE),
            src=payload,
            count=payload_len,
        )
    var crc = crc32c(tmp.as_imm(), ET_HEADER_SIZE + payload_len)
    write_u32_le(dst, 22, crc)
    return ET_HEADER_SIZE


@fieldwise_init
struct ParsedPdu(Copyable, Movable, ImplicitlyCopyable):
    """Resultado de `pdu_parse`: cabecera y offsets de la carga útil."""

    var header: EtHeader
    var payload_offset: Int
    var payload_len: Int


def pdu_parse_plan(
    inp: ImmPointer[UInt8, _], in_len: Int, plan: CrcPlan
) raises HalError -> ParsedPdu:
    """Valida y parsea una PDU EtherTux usando un plan CRC congelado."""
    if in_len < ET_HEADER_SIZE:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="PDU EtherTux demasiado corta",
            device=-1,
        )
    var payload_len = in_len - ET_HEADER_SIZE
    if payload_len > ET_MAX_PAYLOAD:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="payload EtherTux excede ET_MAX_PAYLOAD",
            device=-1,
        )
    var h = _parse_header(inp)
    if h.flow_count == UInt8(0):
        raise HalError(
            kind=HalErrorKind.device_fault,
            detail="flow_count EtherTux es 0",
            device=-1,
        )
    if h.state > EtState.fault.code():
        raise HalError(
            kind=HalErrorKind.device_fault,
            detail="estado EtherTux fuera de rango",
            device=-1,
        )
    var tmp = unsafe_stack_allocation[
        ET_HEADER_SIZE + ET_MAX_PAYLOAD, UInt8
    ]()
    unsafe_memmove(dest=tmp, src=inp, count=in_len)
    write_u32_le(tmp, 22, UInt32(0))
    var expected = crc32c_plan(plan, tmp.as_imm(), in_len)
    if expected != h.crc32:
        raise HalError(
            kind=HalErrorKind.device_fault,
            detail="CRC EtherTux inválido",
            device=-1,
        )
    return ParsedPdu(
        header=h,
        payload_offset=ET_HEADER_SIZE,
        payload_len=payload_len,
    )


def pdu_parse(
    inp: ImmPointer[UInt8, _], in_len: Int
) raises HalError -> ParsedPdu:
    """Valida y parsea una PDU EtherTux (cabecera + payload + CRC)."""
    return pdu_parse_plan(inp, in_len, CrcPlan.software())


def wire_frame_bytes(payload_len: Int) -> Int:
    """Bytes en el medio: 14 Eth + 26 EtherTux + payload + 4 FCS + 20 IFG."""
    if payload_len < 0:
        return 0
    return payload_len + 64


def wire_pps(link_bps: UInt64, payload_len: Int) -> UInt64:
    """Paquetes por segundo máximos para un enlace y payload dados."""
    var frame = UInt64(wire_frame_bytes(payload_len))
    if frame == 0 or link_bps == 0:
        return UInt64(0)
    return link_bps // (frame * UInt64(8))


def payload_for_pps(link_bps: UInt64, pps: UInt64) -> Int:
    """Payload máximo que cabe a `pps` paquetes/s en `link_bps`."""
    if pps == 0 or link_bps == 0:
        return 0
    var frame = link_bps // (pps * UInt64(8))
    if frame < UInt64(64):
        return 0
    return Int(frame - UInt64(64))


def tx_time_ns(frame_bytes: Int, link_bps: UInt64) -> UInt64:
    """Tiempo de transmisión en ns (frame + preámbulo/IFG de 20 B)."""
    if link_bps == 0 or frame_bytes < 0:
        return UInt64(0)
    var bits = UInt64(Int(frame_bytes) + 20) * UInt64(8)
    return (bits * UInt64(1_000_000_000)) // link_bps


def write_eth_header(
    dst: MutPointer[UInt8, _],
    dst_mac: ImmPointer[UInt8, _],
    src_mac: ImmPointer[UInt8, _],
) -> Int:
    """Escribe cabecera Ethernet II con EtherType EtherTux (big-endian)."""
    unsafe_memmove(dest=dst, src=dst_mac, count=6)
    unsafe_memmove(dest=dst.unsafe_offset(6), src=src_mac, count=6)
    var etype = ET_ETHERTYPE
    dst.unsafe_store(12, UInt8((etype >> UInt16(8)) & UInt16(0xFF)))
    dst.unsafe_store(13, UInt8(etype & UInt16(0xFF)))
    return ET_ETH_HDR_SIZE


def is_ethtype_ethertux(
    frame: ImmPointer[UInt8, _], frame_len: Int
) -> Bool:
    """True si la trama Ethernet tiene EtherType EtherTux (0x88B5)."""
    if frame_len < ET_ETH_HDR_SIZE:
        return False
    return (
        frame.unsafe_load(12) == UInt8(0x88)
        and frame.unsafe_load(13) == UInt8(0xB5)
    )

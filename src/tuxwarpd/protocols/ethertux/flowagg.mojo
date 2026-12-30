"""Agregación de flujos EtherTux (`FlowAgg`): `[FlowID 1][len 2 LE][datos]`."""

from std.memory import ImmPointer, MutPointer, unsafe_memmove

from tux_framework.wire.pdu_codec import read_u16_le, write_u16_le

comptime FLOWAGG_ENTRY_HDR: Int = 3


def build_entry(
    dst: MutPointer[UInt8, _],
    flow_id: UInt8,
    data: ImmPointer[UInt8, _],
    length: Int,
) -> Int:
    """Serializa una entrada `Flujo`; devuelve bytes escritos (3 + length)."""
    if length < 0:
        return 0
    dst.unsafe_store(0, flow_id)
    write_u16_le(dst, 1, UInt16(length))
    if length > 0:
        unsafe_memmove(
            dest=dst.unsafe_offset(FLOWAGG_ENTRY_HDR),
            src=data,
            count=length,
        )
    return FLOWAGG_ENTRY_HDR + length


def parse(
    inp: ImmPointer[UInt8, _],
    in_len: Int,
    flow_ids: MutPointer[UInt8, _],
    offsets: MutPointer[UInt32, _],
    lengths: MutPointer[UInt16, _],
    max_views: Int,
) -> Int:
    """Parsea una carga agregada en vistas paralelas; -1 si está corrupta.

    Devuelve el número de flujos parseados. Cada vista referencia la posición
    del payload dentro de `inp`.
    """
    if in_len < 0 or max_views < 0:
        return -1
    var pos = 0
    var count = 0
    while pos < in_len:
        if pos + FLOWAGG_ENTRY_HDR > in_len:
            return -1
        var fid = inp.unsafe_load(pos)
        var length = read_u16_le(inp, pos + 1)
        var data_off = pos + FLOWAGG_ENTRY_HDR
        if data_off + Int(length) > in_len:
            return -1
        if count >= max_views:
            return -1
        flow_ids.unsafe_store(count, fid)
        offsets.unsafe_store(count, UInt32(data_off))
        lengths.unsafe_store(count, length)
        count += 1
        pos = data_off + Int(length)
    return count


def saved_bytes(count: Int, data_bytes: Int) -> Int:
    """Ahorro estimado por agregar `count` flujos frente a tramas separadas."""
    if count <= 0 or data_bytes < 0:
        return 0
    var separate = count * 40
    var aggregated = 40 + count * FLOWAGG_ENTRY_HDR
    var saved = separate - aggregated
    if saved < 0:
        return 0
    return saved

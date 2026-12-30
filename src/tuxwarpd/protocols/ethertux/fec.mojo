"""FEC Reed-Solomon de EtherTux sobre `integrity.fec` de tux_framework.

Los modos 0/1/2 (`off`/`light`/`robust`) conservan los valores y la geometría
RS(10,8)/RS(16,8) del protocolo original.
"""

from contracts.errors import HalError, HalErrorKind
from tuxwarpd.hardware.hwaccel import (
    fec_decode,
    fec_encode,
    fec_mode_dims,
    fec_overhead_percent,
)
from tuxwarpd.protocols.ethertux.types import EtFecMode


def mode_dims(mode: EtFecMode) -> Tuple[Int, Int]:
    """Dimensiones `(k, n)` del modo FEC; `(0, 0)` si está desactivado."""
    return fec_mode_dims(Int(mode.code()))


def mode_overhead_percent(mode: EtFecMode) -> Int:
    """Sobrecarga porcentual de paridad del modo FEC."""
    return fec_overhead_percent(Int(mode.code()))


def encode(
    k: Int,
    n: Int,
    data: ImmPointer[UInt8, _],
    parity: MutPointer[UInt8, _],
    block_len: Int,
) -> Bool:
    """Codifica `k` bloques en `n - k` bloques de paridad Cauchy."""
    return fec_encode(k, n, data, parity, block_len)


def decode(
    k: Int,
    n: Int,
    blocks: MutPointer[UInt8, _],
    present: ImmPointer[UInt8, _],
    block_len: Int,
) -> Bool:
    """Recupera los bloques marcados como ausentes (borrados)."""
    return fec_decode(k, n, blocks, present, block_len)


def encode_mode(
    mode: EtFecMode,
    data: ImmPointer[UInt8, _],
    parity: MutPointer[UInt8, _],
    block_len: Int,
) raises HalError -> Bool:
    """Codifica usando la geometría del modo; `off` lanza `invalid_argument`."""
    var dims = mode_dims(mode)
    if dims[0] == 0:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="FEC desactivado",
            device=-1,
        )
    return encode(dims[0], dims[1], data, parity, block_len)


def decode_mode(
    mode: EtFecMode,
    blocks: MutPointer[UInt8, _],
    present: ImmPointer[UInt8, _],
    block_len: Int,
) raises HalError -> Bool:
    """Decodifica usando la geometría del modo; `off` lanza `invalid_argument`."""
    var dims = mode_dims(mode)
    if dims[0] == 0:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="FEC desactivado",
            device=-1,
        )
    return decode(dims[0], dims[1], blocks, present, block_len)

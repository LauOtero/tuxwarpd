"""Relojes distribuidos EtherCAT (DC): cálculos puros de SYNC0/SYNC01."""

from tuxwarpd.core.types import i64_to_u64, u64_to_i64

comptime EC_DC_CYCLE_MASK: UInt64 = 0xFFFFFFFF
comptime EC_DC_SYNC0: UInt8 = 0x01
comptime EC_DC_SYNC1: UInt8 = 0x02


def cycle_register_ns(cycle_ns: UInt64) -> UInt64:
    """Valor escrito en `DC_CYCLE0/1`: período - 1 (mínimo 0)."""
    if cycle_ns == UInt64(0):
        return UInt64(0)
    return (cycle_ns - UInt64(1)) & EC_DC_CYCLE_MASK


def start_register_raw(
    dc_time_ns: Int, cycle_ns: UInt64, shift_ns: UInt64
) -> UInt64:
    """Instante de arranque (SYNC) como palabra de 64 bits sin signo."""
    var start = dc_time_ns + Int(cycle_ns) - Int(shift_ns)
    return i64_to_u64(start)


def start_register_time(
    start_raw: UInt64, cycle_ns: UInt64, shift_ns: UInt64
) -> Int:
    """Recupera el instante de arranque a partir del registro."""
    return u64_to_i64(start_raw) - Int(cycle_ns) + Int(shift_ns)


def sync_activation(sync0: Bool, sync1: Bool) -> UInt8:
    """Valor de `DC_SYNC_ACT` para SYNC0/SYNC01."""
    var value: UInt8 = 0
    if sync0:
        value = value | EC_DC_SYNC0
    if sync1:
        value = value | EC_DC_SYNC1
    return value


def sync_enabled_mask(raw: UInt8) -> UInt8:
    """Máscara de bits SYNC activos."""
    return raw & UInt8(EC_DC_SYNC0 | EC_DC_SYNC1)


def drift_between(
    first_ns: Int, second_ns: Int, elapsed_ns: UInt64
) -> Int:
    """Deriva en ppb entre dos lecturas de systime (0 si elapsed==0)."""
    if elapsed_ns == UInt64(0):
        return 0
    var delta = second_ns - first_ns
    return (delta * 1_000_000_000) // Int(elapsed_ns)

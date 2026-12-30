"""Región SHM v2.3 del daemon sobre el contrato ABI de `tux_framework.ipc.shm_channel`."""

from std.ffi import c_int, c_size_t, external_call
from std.memory import ImmPointer, MutPointer, unsafe_memset
from std.origin import MutUntrackedOrigin
from std.sys.info import CompilationTarget

from contracts.errors import HalError, HalErrorKind
from tux_framework.ipc.shm_channel import (
    SHM_ABI_VERSION,
    SHM_HEADER_BYTES,
    SHM_MAGIC,
    SHM_RING_CTRL_BYTES,
    SHM_RING_CTRL_OFFSET,
    SHM_SLOT_BYTES,
    SHM_SLOTS_OFFSET,
    ShmChannel,
)
from tux_framework.wire.pdu_codec import (
    read_u64_le,
    write_u32_le,
    write_u64_le,
)

comptime SHM_RING_ENTRIES: Int = 512
comptime SHM_RING_MASK: UInt32 = 511
comptime SHM_REGION_BYTES: Int = (
    SHM_SLOTS_OFFSET + SHM_RING_ENTRIES * SHM_SLOT_BYTES
)
comptime SYNC_SPIN_ADAPTIVE: UInt8 = 0
comptime OFF_MAGIC: Int = 0
comptime OFF_VERSION: Int = 4
comptime OFF_RING_MASK: Int = 8
comptime OFF_SLOT_STRIDE: Int = 12
comptime OFF_TSC_FREQ: Int = 16
comptime OFF_DAEMON_HB: Int = 24
comptime OFF_CLIENT_HB: Int = 32
comptime OFF_SYNC_MODE: Int = 40


def shm_region_bytes() -> Int:
    """Tamaño exacto de la región SHM: cabecera + control + 512 ranuras."""
    return SHM_REGION_BYTES


def init_shm_region(
    region: MutPointer[UInt8, _],
    region_bytes: Int,
    tsc_freq_hz: UInt64,
) raises HalError:
    """Inicializa cabecera y control del anillo sobre una región mapeada."""
    if region_bytes < SHM_REGION_BYTES:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="región SHM más pequeña que el ABI v2.3",
            device=-1,
        )
    unsafe_memset(ptr=region, value=UInt8(0), count=SHM_SLOTS_OFFSET)
    write_u32_le(region, OFF_MAGIC, SHM_MAGIC)
    write_u32_le(region, OFF_VERSION, SHM_ABI_VERSION)
    write_u32_le(region, OFF_RING_MASK, SHM_RING_MASK)
    write_u32_le(region, OFF_SLOT_STRIDE, UInt32(SHM_SLOT_BYTES))
    write_u64_le(region, OFF_TSC_FREQ, tsc_freq_hz)
    write_u64_le(region, OFF_DAEMON_HB, UInt64(0))
    write_u64_le(region, OFF_CLIENT_HB, UInt64(0))
    region.unsafe_store(OFF_SYNC_MODE, SYNC_SPIN_ADAPTIVE)


def open_channel(
    region: MutPointer[UInt8, _]
) raises HalError -> ShmChannel:
    """Valida la cabecera y devuelve la vista `ShmChannel` de tux_framework."""
    return ShmChannel.init_from_region(region)


def write_daemon_hb(
    region: MutPointer[UInt8, _], value_ns: UInt64
):
    """Publica el heartbeat del daemon en la cabecera."""
    write_u64_le(region, OFF_DAEMON_HB, value_ns)


def read_daemon_hb(region: ImmPointer[UInt8, _]) -> UInt64:
    """Lee el heartbeat del daemon."""
    return read_u64_le(region, OFF_DAEMON_HB)


def write_client_hb(
    region: MutPointer[UInt8, _], value_ns: UInt64
):
    """Publica el heartbeat del cliente en la cabecera."""
    write_u64_le(region, OFF_CLIENT_HB, value_ns)


def read_client_hb(region: ImmPointer[UInt8, _]) -> UInt64:
    """Lee el heartbeat del cliente."""
    return read_u64_le(region, OFF_CLIENT_HB)


def header_bytes() -> Int:
    """Tamaño de la cabecera SHM."""
    return SHM_HEADER_BYTES


def ring_ctrl_bytes() -> Int:
    """Tamaño del control del anillo SHM."""
    return SHM_RING_CTRL_BYTES


def ring_ctrl_offset() -> Int:
    """Offset de la cabecera de control del anillo."""
    return SHM_RING_CTRL_OFFSET


@fieldwise_init
struct ShmRegion(Movable):
    """Región SHM del daemon: `memfd` sellado en Linux, anónima en macOS.

    El tamaño (cabecera + control + 512 ranuras) se reserva en memoria
    virtual; solo se toca la primera página al inicializar la cabecera, por
    lo que el RSS residente es mínimo en SBC.
    """

    var addr: Int64
    var size: Int
    var fd: Int32
    var shared: Bool

    @staticmethod
    def create() -> ShmRegion:
        """Crea y mapea la región SHM (degrada a anónima si falla `memfd`)."""
        var size = SHM_REGION_BYTES
        var addr = Int64(-1)
        var fd = Int32(-1)
        var shared = False
        comptime if CompilationTarget.is_linux():
            var name = String("tuxwarp_shm")
            fd = Int32(
                external_call["memfd_create", c_int](
                    name.as_c_string_span(), c_int(3)
                )
            )
            if fd >= 0:
                var tr = external_call["ftruncate", c_int](
                    c_int(fd), Int64(size)
                )
                if tr == 0:
                    _ = external_call["fcntl", c_int](
                        c_int(fd), c_int(1033), c_int(7)
                    )
                    addr = external_call["mmap", Int64](
                        UInt64(0),
                        c_size_t(size),
                        c_int(3),
                        c_int(1),
                        c_int(fd),
                        Int64(0),
                    )
                    if addr != Int64(-1):
                        shared = True
        if addr == Int64(-1) or addr == Int64(0):
            comptime if CompilationTarget.is_linux():
                addr = external_call["mmap", Int64](
                    UInt64(0),
                    c_size_t(size),
                    c_int(3),
                    c_int(0x21),
                    c_int(-1),
                    Int64(0),
                )
            elif CompilationTarget.is_macos():
                addr = external_call["mmap", Int64](
                    UInt64(0),
                    c_size_t(size),
                    c_int(3),
                    c_int(0x1001),
                    c_int(-1),
                    Int64(0),
                )
            if fd >= 0:
                _ = external_call["close", c_int](c_int(fd))
                fd = Int32(-1)
            shared = False
        if addr == Int64(-1) or addr == Int64(0):
            addr = Int64(-1)
        return ShmRegion(addr=addr, size=size, fd=fd, shared=shared)

    def ok(self) -> Bool:
        """True si la región se creó y mapeó correctamente."""
        return self.addr != Int64(-1) and self.addr != Int64(0)

    def base(self) -> MutPointer[UInt8, MutUntrackedOrigin]:
        """Puntero base al inicio de la región."""
        return MutPointer[UInt8, MutUntrackedOrigin](
            unsafe_from_address=Int(self.addr)
        )

    def close(mut self):
        """Desmapea la región y cierra el descriptor `memfd` si existe."""
        if self.ok():
            _ = external_call["munmap", c_int](
                UInt64(self.addr), c_size_t(self.size)
            )
        if self.fd >= 0:
            _ = external_call["close", c_int](c_int(self.fd))
            self.fd = Int32(-1)
        self.addr = Int64(-1)
        self.shared = False

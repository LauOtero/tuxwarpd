"""Resiliencia de tuxwarpd: snapshot A/B y re-export de WAL/golden de tux_framework.

Las primitivas genéricas (WAL con CRC, imagen golden atómica, CRC de registro)
viven en `tux_framework.storage.resilience`; aquí se añade el envoltorio de lectura
optimista del `SnapshotAB` de tux-framework para el estado de configuración.
"""

from std.memory import ImmPointer, MutPointer, unsafe_memmove

from contracts.errors import HalError, HalErrorKind
from tux_framework.exec.queue import SNAPSHOT_HDR_BYTES, SnapshotAB
from tux_framework.storage.resilience import (
    GOLDEN_TRAILER_BYTES,
    WAL_HDR_BYTES,
    WalWriter,
    golden_crc,
    golden_load,
    golden_save,
    record_crc,
    wal_replay_count,
)

comptime SNAPSHOT_RETRIES: Int = 8


@fieldwise_init
struct Snapshot(Movable):
    """Doble búfer A/B con lectura optimista sobre `SnapshotAB` de tux_framework."""

    var ab: SnapshotAB
    var buf_bytes: Int

    @staticmethod
    def create(
        region: MutPointer[UInt8, _], buf_bytes: Int
    ) -> Snapshot:
        """Inicializa el snapshot sobre una región `[seq][active][A][B]`.

        El llamador debe garantizar al menos
        `SNAPSHOT_HDR_BYTES + 2 * buf_bytes` bytes en `region`.
        """
        return Snapshot(
            ab=SnapshotAB.init_memory(region, buf_bytes),
            buf_bytes=buf_bytes,
        )

    def write(
        self, data: ImmPointer[UInt8, _], size: Int
    ) raises HalError:
        """Publica un nuevo contenido copiándolo al búfer inactivo."""
        self.ab.write(data, size)

    def read(
        self, dst: MutPointer[UInt8, _], size: Int
    ) raises HalError -> Int:
        """Copia `size` bytes del búfer activo con reintentos optimistas."""
        if size < 0 or size > self.buf_bytes:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="tamaño de lectura de snapshot inválido",
                device=-1,
            )
        for _ in range(SNAPSHOT_RETRIES):
            var token = self.ab.read_begin()
            var src = self.ab.buffer_ptr(self.ab.active_index())
            if size > 0:
                unsafe_memmove(dest=dst, src=src.as_imm(), count=size)
            if not self.ab.read_retry(token):
                return size
        raise HalError(
            kind=HalErrorKind.device_fault,
            detail="snapshot A/B inestable tras reintentos",
            device=-1,
        )

    def active_index(self) -> Int:
        """Índice del búfer activo (0 o 1)."""
        return self.ab.active_index()

    def capacity(self) -> Int:
        """Capacidad de cada búfer en bytes."""
        return self.buf_bytes


def snapshot_header_bytes() -> Int:
    """Cabecera del layout de `SnapshotAB` en bytes."""
    return SNAPSHOT_HDR_BYTES

"""Sincronización ET-Sync: retardos, deriva, umbrales y cargas de 8 bytes."""

from std.collections import Array
from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError, HalErrorKind
from tux_framework.wire.pdu_codec import read_u64_le, write_u64_le
from tuxwarpd.core.types import i64_to_u64, u64_to_i64
from tuxwarpd.protocols.ethertux.types import (
    ET_MAX_NODES,
    EtSyncStatus,
)

comptime ET_SYNC_PAYLOAD_BYTES: Int = 8


@fieldwise_init
struct SyncConfig(Copyable, Movable, ImplicitlyCopyable):
    """Umbrales de sincronización y periodicidad de informes."""

    var warn_threshold_ns: UInt32
    var out_of_sync_threshold_ns: UInt32
    var report_period_frames: UInt32


def default_sync_config() -> SyncConfig:
    """Umbrales por defecto: ±1 µs aviso, ±2 µs fuera de sincronía."""
    return SyncConfig(
        warn_threshold_ns=UInt32(1_000),
        out_of_sync_threshold_ns=UInt32(2_000),
        report_period_frames=UInt32(10),
    )


@fieldwise_init
struct SyncNode(Copyable, Movable, ImplicitlyCopyable):
    """Estado de sincronización del nodo `i` en la tabla de 64 nodos."""

    var link_delay_ns: UInt64
    var offset_ns: Int
    var drift_ppb: Int
    var samples: UInt32
    var last_report_ns: UInt64
    var seen: Bool
    var status: EtSyncStatus


def empty_sync_node() -> SyncNode:
    """Nodo sincronizador vacío (estado OK)."""
    return SyncNode(
        link_delay_ns=UInt64(0),
        offset_ns=0,
        drift_ppb=0,
        samples=UInt32(0),
        last_report_ns=UInt64(0),
        seen=False,
        status=EtSyncStatus.ok,
    )


@fieldwise_init
struct SyncStats(Copyable, Movable, ImplicitlyCopyable):
    """Resumen de sincronización de los nodos activos."""

    var nodes: UInt32
    var ok: UInt32
    var warn: UInt32
    var out_of_sync: UInt32
    var max_abs_offset_ns: UInt64


struct EtSync(Movable):
    """Tabla ET-Sync de 64 nodos con clasificación de deriva y estado."""

    var config: SyncConfig
    var nodes: Array[SyncNode, ET_MAX_NODES]
    var reports_seen: UInt64

    def __init__(out self):
        self.config = default_sync_config()
        self.nodes = Array[SyncNode, ET_MAX_NODES](fill=empty_sync_node())
        self.reports_seen = UInt64(0)

    def configure(mut self, cfg: SyncConfig):
        """Aplica umbrales de sincronización."""
        self.config = cfg

    def set_link_delay(
        mut self, node: Int, delay_ns: UInt64
    ) -> Bool:
        """Fija el retardo de enlace calibrado para `node`."""
        if node < 0 or node >= ET_MAX_NODES:
            return False
        self.nodes[node].link_delay_ns = delay_ns
        return True

    def process_report(
        mut self,
        node: Int,
        measured_offset_ns: Int,
        now_ns: UInt64,
    ) -> EtSyncStatus:
        """Procesa un informe de offset medido y actualiza deriva/estado."""
        if node < 0 or node >= ET_MAX_NODES:
            return EtSyncStatus.out_of_sync
        var entry = self.nodes[node]
        var offset = measured_offset_ns - Int(entry.link_delay_ns)
        if entry.samples > UInt32(0) and now_ns > entry.last_report_ns:
            var delta_offset = offset - entry.offset_ns
            var dt = Int(now_ns - entry.last_report_ns)
            if dt > 0:
                # Deriva en partes por mil millones (ppb).
                entry.drift_ppb = (delta_offset * 1_000_000_000) // dt
        entry.offset_ns = offset
        entry.samples += UInt32(1)
        entry.last_report_ns = now_ns
        entry.seen = True
        var mag = offset if offset >= 0 else -offset
        var umag = UInt64(mag)
        if umag <= UInt64(self.config.warn_threshold_ns):
            entry.status = EtSyncStatus.ok
        elif umag <= UInt64(self.config.out_of_sync_threshold_ns):
            entry.status = EtSyncStatus.warn
        else:
            entry.status = EtSyncStatus.out_of_sync
        self.nodes[node] = entry
        self.reports_seen += UInt64(1)
        return entry.status

    def status_of(self, node: Int) -> EtSyncStatus:
        """Estado de sincronización del nodo."""
        if node < 0 or node >= ET_MAX_NODES:
            return EtSyncStatus.out_of_sync
        return self.nodes[node].status

    def offset_of(self, node: Int) -> Int:
        """Último offset corregido del nodo en nanosegundos."""
        if node < 0 or node >= ET_MAX_NODES:
            return 0
        return self.nodes[node].offset_ns

    def drift_ppb(self, node: Int) -> Int:
        """Deriva estimada del nodo en partes por mil millones."""
        if node < 0 or node >= ET_MAX_NODES:
            return 0
        return self.nodes[node].drift_ppb

    def get_stats(self) -> SyncStats:
        """Recomputa el resumen sobre los nodos vistos."""
        var stats = SyncStats(
            nodes=UInt32(0),
            ok=UInt32(0),
            warn=UInt32(0),
            out_of_sync=UInt32(0),
            max_abs_offset_ns=UInt64(0),
        )
        for i in range(ET_MAX_NODES):
            var entry = self.nodes[i]
            if not entry.seen:
                continue
            stats.nodes += UInt32(1)
            if entry.status == EtSyncStatus.ok:
                stats.ok += UInt32(1)
            elif entry.status == EtSyncStatus.warn:
                stats.warn += UInt32(1)
            else:
                stats.out_of_sync += UInt32(1)
            var mag = entry.offset_ns
            if mag < 0:
                mag = -mag
            if UInt64(mag) > stats.max_abs_offset_ns:
                stats.max_abs_offset_ns = UInt64(mag)
        return stats


def build_calibrated(
    master_ns: UInt64, dst: MutPointer[UInt8, _]
) -> Int:
    """Serializa `SyncCalibrated` (timestamp del maestro, 8 B LE)."""
    write_u64_le(dst, 0, master_ns)
    return ET_SYNC_PAYLOAD_BYTES


def parse_calibrated(
    inp: ImmPointer[UInt8, _], n: Int
) raises HalError -> UInt64:
    """Parsea `SyncCalibrated`; lanza si la carga es menor que 8 B."""
    if n < ET_SYNC_PAYLOAD_BYTES:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="SyncCalibrated truncado",
            device=-1,
        )
    return read_u64_le(inp, 0)


def build_report(
    offset_ns: Int, dst: MutPointer[UInt8, _]
) -> Int:
    """Serializa `SyncReport` (offset con signo de 8 B LE)."""
    write_u64_le(dst, 0, i64_to_u64(offset_ns))
    return ET_SYNC_PAYLOAD_BYTES


def parse_report(
    inp: ImmPointer[UInt8, _], n: Int
) raises HalError -> Int:
    """Parsea `SyncReport`; lanza si la carga es menor que 8 B."""
    if n < ET_SYNC_PAYLOAD_BYTES:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="SyncReport truncado",
            device=-1,
        )
    return u64_to_i64(read_u64_le(inp, 0))

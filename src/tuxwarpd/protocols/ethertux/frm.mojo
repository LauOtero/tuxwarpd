"""Redundancia lógica de flujo (FRM) de EtherTux.

Duplica flujos P0/P1 en un camino alternativo (`flow_id ^ 0x80`) con
deduplicación por nodo mediante ventana circular de 16 números de secuencia.
"""

from std.collections import Array

from tuxwarpd.protocols.ethertux.types import (
    ET_FRM_DEDUP_WINDOW,
    ET_MAX_NODES,
    EtPriority,
)


@fieldwise_init
struct FrmStats(Copyable, Movable, ImplicitlyCopyable):
    """Contadores de redundancia FRM."""

    var duplicates_tx: UInt64
    var duplicates_rx: UInt64
    var dropped_dup: UInt64
    var path_switches: UInt32


def empty_frm_stats() -> FrmStats:
    """Estadísticas FRM a cero."""
    return FrmStats(
        duplicates_tx=UInt64(0),
        duplicates_rx=UInt64(0),
        dropped_dup=UInt64(0),
        path_switches=UInt32(0),
    )


def should_duplicate(priority: EtPriority) -> Bool:
    """Solo P0/P1 se duplican por el camino alternativo."""
    return priority == EtPriority.p0 or priority == EtPriority.p1


def alternate_flow(flow_id: UInt8) -> UInt8:
    """Camino alternativo: bit 7 invertido, evitando el flujo 0 inválido."""
    var alt = flow_id ^ UInt8(0x80)
    if alt == UInt8(0):
        alt = UInt8(1)
    return alt


struct EtFrm(Movable):
    """Estado FRM: ventana de deduplicación por nodo y camino activo."""

    var stats: FrmStats
    var active_path: UInt8
    var base_seq: Array[UInt32, ET_MAX_NODES]
    var mask: Array[UInt16, ET_MAX_NODES]
    var valid: Array[UInt8, ET_MAX_NODES]

    def __init__(out self):
        self.stats = empty_frm_stats()
        self.active_path = UInt8(0)
        self.base_seq = Array[UInt32, ET_MAX_NODES](fill=UInt32(0))
        self.mask = Array[UInt16, ET_MAX_NODES](fill=UInt16(0))
        self.valid = Array[UInt8, ET_MAX_NODES](fill=UInt8(0))

    def note_tx(mut self, duplicated: Bool):
        """Contabiliza el envío de una duplicación FRM."""
        if duplicated:
            self.stats.duplicates_tx += UInt64(1)

    def note_rx(
        mut self, node: UInt32, seq: UInt32, dup_flag: Bool
    ) -> Bool:
        """Registra una recepción; True si es nueva (no duplicada)."""
        if dup_flag:
            self.stats.duplicates_rx += UInt64(1)
        if node >= UInt32(ET_MAX_NODES):
            return True
        var idx = Int(node)
        if self.valid[idx] == UInt8(0):
            self.valid[idx] = UInt8(1)
            self.base_seq[idx] = seq
            self.mask[idx] = UInt16(1)
            return True
        var base = self.base_seq[idx]
        if seq >= base:
            var delta = seq - base
            if delta < UInt32(ET_FRM_DEDUP_WINDOW):
                var bit = UInt16(1) << UInt16(delta)
                if (self.mask[idx] & bit) != UInt16(0):
                    self.stats.dropped_dup += UInt64(1)
                    return False
                self.mask[idx] = self.mask[idx] | bit
                return True
            self.base_seq[idx] = seq
            self.mask[idx] = UInt16(1)
            return True
        self.stats.dropped_dup += UInt64(1)
        return False

    def fail_path(mut self):
        """Conmuta al camino alternativo por fallo."""
        self.active_path = self.active_path ^ UInt8(1)
        self.stats.path_switches += UInt32(1)

    def get_active_path(self) -> UInt8:
        """Camino activo (0 principal, 1 alternativo)."""
        return self.active_path

    def get_stats(self) -> FrmStats:
        """Copia de estadísticas FRM."""
        return self.stats

"""Planificador TDMA de EtherTux sobre `tux_framework.rt.tdma.TdmaCycle`."""

from std.collections import Array

from contracts.errors import HalError
from tux_framework.rt.tdma import MAX_TDMA_WINDOWS, TdmaCycle
from tuxwarpd.protocols.ethertux.frame import tx_time_ns
from tuxwarpd.protocols.ethertux.types import (
    ET_MAX_SLOTS,
    EtSlot,
)

comptime ET_WINDOW_CONTROL: Int = 0
comptime ET_WINDOW_DETERMINISTIC: Int = 1
comptime ET_WINDOW_RATE: Int = 2
comptime ET_WINDOW_BEST_EFFORT: Int = 3


def _empty_slot() -> EtSlot:
    return EtSlot(
        priority=UInt8(0),
        node=UInt16(0),
        frame_bytes=UInt16(0),
        offset_ns=UInt32(0),
    )


struct EtScheduler(Movable):
    """Superframe TDMA con ventanas de control/determinista/rate/BE."""

    var cycle: TdmaCycle
    var slots: Array[EtSlot, ET_MAX_SLOTS]
    var slot_count: Int
    var link_bps: UInt64

    def __init__(
        out self,
        cycle_ns: UInt64 = 1_000_000,
        link_bps: UInt64 = 1_000_000_000,
    ):
        self.cycle = TdmaCycle(cycle_ns)
        self.slots = Array[EtSlot, ET_MAX_SLOTS](fill=_empty_slot())
        self.slot_count = 0
        self.link_bps = link_bps
        if self.link_bps == UInt64(0):
            self.link_bps = UInt64(1_000_000_000)
        var cyc = self.cycle.cycle_ns
        var wins = Array[UInt64, MAX_TDMA_WINDOWS](fill=UInt64(0))
        wins[0] = (cyc * UInt64(10)) // UInt64(100)
        wins[1] = (cyc * UInt64(20)) // UInt64(100)
        wins[2] = (cyc * UInt64(30)) // UInt64(100)
        wins[3] = cyc - wins[0] - wins[1] - wins[2]
        try:
            self.cycle.set_windows(wins.unsafe_ptr(), 4)
        except:
            pass

    def set_windows(
        mut self,
        control_ns: UInt64,
        deterministic_ns: UInt64,
        rate_ns: UInt64,
        best_effort_ns: UInt64,
    ) raises HalError:
        """Configura las cuatro ventanas (la suma debe igualar `cycle_ns`)."""
        var wins = Array[UInt64, MAX_TDMA_WINDOWS](fill=UInt64(0))
        wins[0] = control_ns
        wins[1] = deterministic_ns
        wins[2] = rate_ns
        wins[3] = best_effort_ns
        self.cycle.set_windows(wins.unsafe_ptr(), 4)

    def add_slot(
        mut self,
        priority: UInt8,
        node: UInt16,
        frame_bytes: UInt16,
        offset_ns: UInt32,
    ) -> Bool:
        """Añade una ranura al superframe; False si no hay espacio o es inválida."""
        if self.slot_count >= ET_MAX_SLOTS:
            return False
        if priority >= UInt8(6):
            return False
        if UInt64(offset_ns) >= self.cycle.cycle_ns:
            return False
        self.slots[self.slot_count] = EtSlot(
            priority=priority,
            node=node,
            frame_bytes=frame_bytes,
            offset_ns=offset_ns,
        )
        self.slot_count += 1
        return True

    def remove_node(mut self, node: UInt16) -> Int:
        """Elimina las ranuras de `node` compactando la tabla; devuelve cuántas."""
        var removed = 0
        var write = 0
        for read in range(self.slot_count):
            var slot = self.slots[read]
            if slot.node == node:
                removed += 1
            else:
                if write != read:
                    self.slots[write] = slot
                write += 1
        self.slot_count = write
        return removed

    def get_slot_count(self) -> Int:
        """Número de ranuras registradas."""
        return self.slot_count

    def get_slot(self, index: Int) -> Tuple[Bool, EtSlot]:
        """Devuelve `(válido, ranura)` para un índice."""
        if index < 0 or index >= self.slot_count:
            return (False, _empty_slot())
        return (True, self.slots[index])

    def cycle_ns(self) -> UInt64:
        """Duración del superframe en nanosegundos."""
        return self.cycle.cycle_ns

    def phase_ns(self, now_ns: UInt64) -> UInt64:
        """Fase dentro del ciclo actual."""
        return self.cycle.phase_ns(now_ns)

    def window_at(self, now_ns: UInt64) -> UInt8:
        """Ventana activa: 0 control, 1 determinista, 2 rate, 3 best-effort."""
        return UInt8(self.cycle.window_at(now_ns))

    def can_transmit(self, priority: UInt8, now_ns: UInt64) -> Bool:
        """Comprueba si la prioridad puede transmitir en la ventana actual."""
        if priority == UInt8(0):
            return True
        var w = self.cycle.window_at(now_ns)
        if priority == UInt8(1):
            return w == ET_WINDOW_CONTROL
        if priority == UInt8(2):
            return w == ET_WINDOW_DETERMINISTIC
        if priority == UInt8(3) or priority == UInt8(4):
            return w == ET_WINDOW_RATE
        if priority == UInt8(5):
            return w == ET_WINDOW_BEST_EFFORT
        return False

    def tx_time(self, frame_bytes: Int) -> UInt64:
        """Tiempo de transmisión de una trama en el enlace configurado."""
        return tx_time_ns(frame_bytes, self.link_bps)

    def set_link_bps(mut self, link_bps: UInt64):
        """Actualiza la velocidad del enlace usada por `tx_time`."""
        self.link_bps = link_bps
        if self.link_bps == UInt64(0):
            self.link_bps = UInt64(1_000_000_000)

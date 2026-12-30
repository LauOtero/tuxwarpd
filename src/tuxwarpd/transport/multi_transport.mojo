"""Gestor multi-NIC y multi-protocolo de tuxwarpd.

Mantiene únicamente los adaptadores configurados (asignación dinámica en
arranque, sin asignación en el camino caliente) y delega la selección en
`MultiNicRouter`, que balancea carga y aplica failover por protocolo:
EtherTux entre NICs EtherTux y EtherCAT entre NICs/segmentos EtherCAT.
"""

from std.collections import Array, List
from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError, HalErrorKind
from tuxwarpd.core.clock import timestamp_ns
from tuxwarpd.transport.transport import (
    MAX_TRANSPORT_ADAPTERS,
    MultiNicConfig,
    MultiNicRouter,
    MultiNicStats,
    TransportType,
)
from tuxwarpd.transport.transport_ethercat import EtherCatTransport
from tuxwarpd.transport.transport_ethertux import EtherTuxTransport


struct MultiTransport(Movable):
    """Pool de adaptadores EtherTux/EtherCAT con balanceo y failover."""

    var router: MultiNicRouter
    var tux: List[EtherTuxTransport]
    var ecat: List[EtherCatTransport]
    var slot_kind: Array[TransportType, MAX_TRANSPORT_ADAPTERS]
    var slot_pos: Array[Int32, MAX_TRANSPORT_ADAPTERS]
    var slot_count: Int

    def __init__(out self):
        self.router = MultiNicRouter()
        self.tux = List[EtherTuxTransport]()
        self.ecat = List[EtherCatTransport]()
        self.slot_kind = Array[TransportType, MAX_TRANSPORT_ADAPTERS](
            fill=TransportType.ethertux
        )
        self.slot_pos = Array[Int32, MAX_TRANSPORT_ADAPTERS](fill=Int32(-1))
        self.slot_count = 0

    def configure(mut self, cfg: MultiNicConfig):
        """Aplica la política de balanceo y salud al router."""
        self.router.configure(cfg)

    def add_ethertux(
        mut self,
        ifname: String,
        priority: UInt8 = 2,
        flow_id: UInt8 = 1,
        adapter_priority: UInt8 = 1,
    ) -> Int:
        """Registra una NIC EtherTux y devuelve su ranura (-1 si no cabe)."""
        if self.slot_count >= MAX_TRANSPORT_ADAPTERS:
            return -1
        var slot = self.slot_count
        var owner = EtherTuxTransport(String(ifname), priority, flow_id)
        self.tux.append(owner^)
        if not self.router.add_adapter(
            slot,
            adapter_priority,
            timestamp_ns(),
            TransportType.ethertux,
        ):
            _ = self.tux.pop(len(self.tux) - 1)
            return -1
        self.slot_kind[slot] = TransportType.ethertux
        self.slot_pos[slot] = Int32(len(self.tux) - 1)
        self.slot_count += 1
        return slot

    def add_ethercat(
        mut self,
        ifname: String,
        cycle_us: UInt32 = 1000,
        adapter_priority: UInt8 = 1,
    ) -> Int:
        """Registra una NIC/segmento EtherCAT y devuelve su ranura."""
        if self.slot_count >= MAX_TRANSPORT_ADAPTERS:
            return -1
        var slot = self.slot_count
        var owner = EtherCatTransport(String(ifname), cycle_us)
        self.ecat.append(owner^)
        if not self.router.add_adapter(
            slot,
            adapter_priority,
            timestamp_ns(),
            TransportType.ethercat,
        ):
            _ = self.ecat.pop(len(self.ecat) - 1)
            return -1
        self.slot_kind[slot] = TransportType.ethercat
        self.slot_pos[slot] = Int32(len(self.ecat) - 1)
        self.slot_count += 1
        return slot

    def kind_of(self, slot: Int) -> TransportType:
        """Protocolo de una ranura."""
        if slot < 0 or slot >= self.slot_count:
            return TransportType.ethertux
        return self.slot_kind[slot]

    def is_open_slot(self, slot: Int) -> Bool:
        """True si el adaptador de la ranura tiene el puerto L2 abierto."""
        if slot < 0 or slot >= self.slot_count:
            return False
        var pos = Int(self.slot_pos[slot])
        if self.slot_kind[slot] == TransportType.ethertux:
            return self.tux[pos].master.is_open()
        return self.ecat[pos].master.is_open()

    def open_all(mut self) -> UInt32:
        """Abre todos los adaptadores registrados; desactiva los que fallan."""
        var opened = UInt32(0)
        for slot in range(self.slot_count):
            var pos = Int(self.slot_pos[slot])
            var ok = True
            try:
                if self.slot_kind[slot] == TransportType.ethertux:
                    self.tux[pos].open()
                else:
                    self.ecat[pos].open()
            except:
                ok = False
            if ok:
                _ = self.router.note_success(
                    slot, timestamp_ns(), UInt64(0)
                )
                opened += UInt32(1)
            else:
                _ = self.router.set_active(slot, False)
        return opened

    def close_all(mut self):
        """Cierra todos los adaptadores abiertos."""
        for slot in range(self.slot_count):
            var pos = Int(self.slot_pos[slot])
            if self.slot_kind[slot] == TransportType.ethertux:
                self.tux[pos].close()
            else:
                self.ecat[pos].close()

    def _send_raw(
        mut self,
        slot: Int,
        data: ImmPointer[UInt8, _],
        n: Int,
        deadline_ns: UInt64,
    ) raises HalError:
        var pos = Int(self.slot_pos[slot])
        if self.slot_kind[slot] == TransportType.ethertux:
            self.tux[pos].send(data, n, deadline_ns)
        else:
            self.ecat[pos].send(data, n, deadline_ns)

    def _recv_raw(
        mut self,
        slot: Int,
        dst: MutPointer[UInt8, _],
        cap: Int,
        deadline_ns: UInt64,
    ) raises HalError -> Int:
        var pos = Int(self.slot_pos[slot])
        if self.slot_kind[slot] == TransportType.ethertux:
            return self.tux[pos].recv(dst, cap, deadline_ns)
        return self.ecat[pos].recv(dst, cap, deadline_ns)

    def send(
        mut self,
        kind: TransportType,
        data: ImmPointer[UInt8, _],
        n: Int,
        deadline_ns: UInt64,
    ) raises HalError -> Int:
        """Envía por la mejor NIC del protocolo `kind` con failover.

        Devuelve la ranura usada. Si todas fallan lanza `HalError`.
        """
        var slot = self.router.select_any_for(kind)
        if slot < 0:
            raise HalError(
                kind=HalErrorKind.not_found,
                detail="sin adaptador sano para el protocolo",
                device=-1,
            )
        var attempts = 0
        while slot >= 0 and attempts <= self.slot_count:
            var start = timestamp_ns()
            var ok = True
            try:
                self._send_raw(slot, data, n, deadline_ns)
            except:
                ok = False
            if ok:
                var done = timestamp_ns()
                _ = self.router.note_success(
                    slot, done, done - start, UInt64(n)
                )
                return slot
            var now = timestamp_ns()
            _ = self.router.note_dropped(slot)
            var next = self.router.trigger_failover_for(kind, slot, now)
            if next < 0:
                break
            slot = next
            attempts += 1
        raise HalError(
            kind=HalErrorKind.device_fault,
            detail="envío falló en todos los adaptadores del protocolo",
            device=-1,
        )

    def recv(
        mut self,
        kind: TransportType,
        dst: MutPointer[UInt8, _],
        cap: Int,
        deadline_ns: UInt64,
    ) raises HalError -> Int:
        """Recibe por la NIC del protocolo `kind` elegida por el router."""
        var slot = self.router.select_any_for(kind)
        if slot < 0:
            raise HalError(
                kind=HalErrorKind.not_found,
                detail="sin adaptador sano para el protocolo",
                device=-1,
            )
        var start = timestamp_ns()
        var n = self._recv_raw(slot, dst, cap, deadline_ns)
        var done = timestamp_ns()
        _ = self.router.note_success(slot, done, done - start)
        _ = self.router.note_received(slot)
        return n

    def send_on(
        mut self,
        slot: Int,
        data: ImmPointer[UInt8, _],
        n: Int,
        deadline_ns: UInt64,
    ) raises HalError:
        """Envía por una ranura concreta (p. ej. ciclo PDO de cada NIC)."""
        if slot < 0 or slot >= self.slot_count:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="ranura de transporte inválida",
                device=-1,
            )
        var start = timestamp_ns()
        var ok = True
        try:
            self._send_raw(slot, data, n, deadline_ns)
        except:
            ok = False
        var done = timestamp_ns()
        if not ok:
            _ = self.router.note_dropped(slot)
            _ = self.router.trigger_failover_for(
                self.slot_kind[slot], slot, done
            )
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="envío falló en la ranura",
                device=-1,
            )
        _ = self.router.note_success(slot, done, done - start, UInt64(n))

    def inject_safe_state(mut self) -> UInt32:
        """Mantiene vivas las NICs abiertas tras expirar el cliente."""
        var zero = Array[UInt8, 1](fill=UInt8(0))
        var ok_count = UInt32(0)
        for slot in range(self.slot_count):
            if not self.is_open_slot(slot):
                continue
            var ok = True
            try:
                self._send_raw(
                    slot, zero.unsafe_ptr().as_imm(), 0, UInt64(0)
                )
            except:
                ok = False
            var now = timestamp_ns()
            if ok:
                _ = self.router.note_success(slot, now, UInt64(0))
                ok_count += UInt32(1)
            else:
                _ = self.router.note_failure(slot, now)
        return ok_count

    def stats(self) -> MultiNicStats:
        """Estadísticas agregadas del router multi-NIC."""
        return self.router.aggregate_stats()

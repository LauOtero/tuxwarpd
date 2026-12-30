"""Adaptador `Transport` de EtherTux sobre el maestro y `tux_framework.net.raw_l2`."""

from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError, HalErrorKind

from tuxwarpd.core.clock import timestamp_ns
from tuxwarpd.protocols.ethertux.master import EtMaster
from tuxwarpd.protocols.ethertux.qos import QosAdmission
from tuxwarpd.protocols.ethertux.types import EtType
from tuxwarpd.transport.transport import (
    Transport,
    TransportHealth,
    TransportType,
    deadline_to_timeout_us,
    empty_transport_health,
    record_health_failure,
    record_health_success,
)


struct EtherTuxTransport(Transport, Movable):
    """Transporte EtherTux (EtherType 0x88B5) con salud y QoS integrados."""

    var master: EtMaster
    var ifname: String
    var priority: UInt8
    var flow_id: UInt8
    var health_state: TransportHealth

    def __init__(
        out self,
        ifname: String,
        priority: UInt8 = 2,
        flow_id: UInt8 = 1,
    ):
        self.master = EtMaster()
        self.ifname = String(ifname)
        self.priority = priority
        self.flow_id = flow_id
        self.health_state = empty_transport_health()

    def transport_type(self) -> TransportType:
        """Tipo lógico de transporte."""
        return TransportType.ethertux

    def open(mut self) raises HalError:
        """Abre la interfaz como maestro EtherTux detectando la tasa."""
        self.master.open_auto(self.ifname)
        record_health_success(self.health_state, timestamp_ns(), UInt64(0))

    def close(mut self):
        """Cierra el puerto L2."""
        self.master.close()

    def _mark_send(
        mut self, admission: QosAdmission, start: UInt64
    ) raises HalError:
        var done = timestamp_ns()
        if admission != QosAdmission.admitted:
            record_health_failure(self.health_state, done)
            self.health_state.packet_dropped += UInt64(1)
            raise HalError(
                kind=HalErrorKind.timeout,
                detail="EtherTux: trama no admitida (QoS/ventana)",
                device=-1,
            )
        record_health_success(self.health_state, done, done - start)
        self.health_state.packet_sent += UInt64(1)
        self.health_state.seq_counter += UInt64(1)

    def send(
        mut self,
        data: ImmPointer[UInt8, _],
        n: Int,
        deadline_ns: UInt64,
    ) raises HalError:
        """Envía una PDU EtherTux de datos (pacing si hay plazo)."""
        var start = timestamp_ns()
        if deadline_ns > start:
            var paced = self.master.send_at(
                self.priority,
                EtType.data,
                self.flow_id,
                data,
                n,
                deadline_ns,
            )
            self._mark_send(paced, start)
        else:
            var admission = self.master.send(
                self.priority,
                EtType.data,
                self.flow_id,
                data,
                n,
            )
            self._mark_send(admission, start)

    def recv(
        mut self,
        dst: MutPointer[UInt8, _],
        cap: Int,
        deadline_ns: UInt64,
    ) raises HalError -> Int:
        """Recibe una PDU EtherTux y devuelve la carga útil copiada."""
        var timeout_us = deadline_to_timeout_us(
            deadline_ns, 1_000_000
        )
        var res = self.master.recv(dst, cap, timeout_us)
        var now = timestamp_ns()
        if not res[0]:
            record_health_failure(self.health_state, now)
            raise HalError(
                kind=HalErrorKind.timeout,
                detail="EtherTux: timeout de recepción",
                device=-1,
            )
        record_health_success(self.health_state, now, UInt64(0))
        self.health_state.packet_received += UInt64(1)
        return res[2]

    def health(self) -> TransportHealth:
        """Salud actual del adaptador."""
        return self.health_state

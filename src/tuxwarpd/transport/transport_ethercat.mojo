"""Adaptador `Transport` de EtherCAT sobre `EcMaster` y `tux_framework.net.raw_l2`."""

from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError, HalErrorKind

from tuxwarpd.core.clock import timestamp_ns
from tuxwarpd.protocols.ethercat.ec_master import EcMaster
from tuxwarpd.protocols.ethercat.types import EcState
from tuxwarpd.transport.transport import (
    Transport,
    TransportHealth,
    TransportType,
    deadline_to_timeout_us,
    empty_transport_health,
    record_health_failure,
    record_health_success,
)

comptime EC_OPEN_TIMEOUT_US: UInt32 = 200_000


struct EtherCatTransport(Transport, Movable):
    """Transporte EtherCAT (EtherType 0x88A4) con ciclo PDO y salud."""

    var master: EcMaster
    var ifname: String
    var cycle_us: UInt32
    var health_state: TransportHealth

    def __init__(
        out self,
        ifname: String,
        cycle_us: UInt32 = 1000,
    ):
        self.master = EcMaster()
        self.ifname = String(ifname)
        self.cycle_us = cycle_us
        self.health_state = empty_transport_health()

    def transport_type(self) -> TransportType:
        """Tipo lógico de transporte."""
        return TransportType.ethercat

    def open(mut self) raises HalError:
        """Abre la interfaz y hace el bring-up completo del bus a OP."""
        self.master.open(self.ifname)
        var ok = True
        try:
            if self.master.scan() <= 0:
                ok = False
            elif self.master.config_init() <= 0:
                ok = False
            elif not self.master.config_map():
                ok = False
            elif not self.master.request_all_states(
                EcState.op.code(), EC_OPEN_TIMEOUT_US
            ):
                ok = False
        except:
            ok = False
        if not ok:
            self.master.close()
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="EtherCAT: bring-up del bus falló en " + self.ifname,
                device=-1,
            )
        record_health_success(self.health_state, timestamp_ns(), UInt64(0))

    def close(mut self):
        """Cierra el puerto y limpia el estado del bus."""
        self.master.close()

    def send(
        mut self,
        data: ImmPointer[UInt8, _],
        n: Int,
        deadline_ns: UInt64,
    ) raises HalError:
        """Escribe las salidas en el IOMap y envía el ciclo de proceso."""
        var start = timestamp_ns()
        if n > 0:
            _ = self.master.iomap_write(data, n)
        if not self.master.send_processdata():
            record_health_failure(self.health_state, timestamp_ns())
            self.health_state.packet_dropped += UInt64(1)
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="EtherCAT: envío de processdata falló",
                device=-1,
            )
        var done = timestamp_ns()
        record_health_success(self.health_state, done, done - start)
        self.health_state.packet_sent += UInt64(1)
        self.health_state.seq_counter += UInt64(1)

    def recv(
        mut self,
        dst: MutPointer[UInt8, _],
        cap: Int,
        deadline_ns: UInt64,
    ) raises HalError -> Int:
        """Espera la respuesta PDO y copia el IOMap en `dst`."""
        var timeout_us = deadline_to_timeout_us(
            deadline_ns, Int(self.cycle_us)
        )
        var res = self.master.receive_processdata(timeout_us)
        var now = timestamp_ns()
        if not res[0]:
            record_health_failure(self.health_state, now)
            raise HalError(
                kind=HalErrorKind.timeout,
                detail="EtherCAT: sin respuesta de processdata",
                device=-1,
            )
        record_health_success(self.health_state, now, UInt64(0))
        self.health_state.packet_received += UInt64(1)
        var size = self.master.iomap_size()
        if size == 0 or cap < size:
            return 0
        return self.master.iomap_copy(dst, cap)

    def health(self) -> TransportHealth:
        """Salud actual del adaptador."""
        return self.health_state

"""Núcleo del maestro EtherCAT: esclavos, IOMap, WKC y estado AL/DC.

La E/S de socket la aporta la capa de transporte; este módulo concentra el
estado determinista y los cálculos de configuración (sin asignación dinámica).
"""

from std.collections import Array

from tuxwarpd.protocols.ethercat.types import (
    EC_MAX_DATAGRAM_DATA,
    EC_MAX_SLAVES,
    EcSlave,
    empty_slave,
)


struct EcMasterCore(Movable):
    """Estado del bus EtherCAT: hasta 64 esclavos y su mapa de proceso."""

    var slaves: Array[EcSlave, EC_MAX_SLAVES]
    var present: Array[UInt8, EC_MAX_SLAVES]
    var count: Int
    var iomap_size: UInt32
    var expected_wkc: UInt16
    var working_counter: UInt16
    var frames_sent: UInt64
    var frames_lost: UInt64
    var process_errors: UInt64
    var process_pending: Bool
    var is_configured: Bool
    var dc_time: UInt64

    def __init__(out self):
        self.slaves = Array[EcSlave, EC_MAX_SLAVES](fill=empty_slave())
        self.present = Array[UInt8, EC_MAX_SLAVES](fill=UInt8(0))
        self.count = 0
        self.iomap_size = UInt32(0)
        self.expected_wkc = UInt16(0)
        self.working_counter = UInt16(0)
        self.frames_sent = UInt64(0)
        self.frames_lost = UInt64(0)
        self.process_errors = UInt64(0)
        self.process_pending = False
        self.is_configured = False
        self.dc_time = UInt64(0)

    def clear(mut self):
        """Reinicia el estado del bus manteniendo contadores globales."""
        for i in range(EC_MAX_SLAVES):
            self.slaves[i] = empty_slave()
            self.present[i] = UInt8(0)
        self.count = 0
        self.iomap_size = UInt32(0)
        self.expected_wkc = UInt16(0)
        self.working_counter = UInt16(0)
        self.process_pending = False
        self.is_configured = False

    def upsert_slave(mut self, slave: EcSlave) -> Bool:
        """Inserta o reemplaza un esclavo por posición."""
        for i in range(EC_MAX_SLAVES):
            if (
                self.present[i] != UInt8(0)
                and self.slaves[i].position == slave.position
            ):
                self.slaves[i] = slave
                return True
        for i in range(EC_MAX_SLAVES):
            if self.present[i] == UInt8(0):
                self.slaves[i] = slave
                self.present[i] = UInt8(1)
                self.count += 1
                return True
        return False

    def slave_count(self) -> Int:
        """Número de esclavos presentes."""
        return self.count

    def slave(self, index: Int) -> Tuple[Bool, EcSlave]:
        """Esclavo por orden físico de tabla."""
        if index < 0 or index >= EC_MAX_SLAVES or self.present[index] == UInt8(0):
            return (False, empty_slave())
        return (True, self.slaves[index])

    def find_by_position(self, position: UInt16) -> Tuple[Bool, EcSlave]:
        """Busca un esclavo por su posición en la cadena."""
        for i in range(EC_MAX_SLAVES):
            if (
                self.present[i] != UInt8(0)
                and self.slaves[i].position == position
            ):
                return (True, self.slaves[i])
        return (False, empty_slave())

    def config_map(mut self) -> Bool:
        """Asigna offsets de IOMap y calcula `expected_wkc`; False si >1024 B."""
        var o_total = UInt32(0)
        var i_total = UInt32(0)
        var o_slaves = UInt16(0)
        var i_slaves = UInt16(0)
        for i in range(EC_MAX_SLAVES):
            if self.present[i] == UInt8(0):
                continue
            var slave = self.slaves[i].copy()
            slave.o_offset = o_total
            if slave.o_bytes != UInt32(0):
                o_total += slave.o_bytes
                o_slaves += UInt16(1)
            self.slaves[i] = slave
        for i in range(EC_MAX_SLAVES):
            if self.present[i] == UInt8(0):
                continue
            var slave = self.slaves[i].copy()
            slave.i_offset = o_total + i_total
            if slave.i_bytes != UInt32(0):
                i_total += slave.i_bytes
                i_slaves += UInt16(1)
            self.slaves[i] = slave
        var total = o_total + i_total
        if total > UInt32(EC_MAX_DATAGRAM_DATA):
            self.iomap_size = UInt32(0)
            self.expected_wkc = UInt16(0)
            self.is_configured = False
            return False
        self.iomap_size = total
        self.expected_wkc = (o_slaves * UInt16(2)) + i_slaves
        self.is_configured = True
        return True

    def process_data_complete(mut self, wkc: UInt16) -> Bool:
        """Registra el WKC de recepción; False si es menor que el esperado."""
        self.process_pending = False
        self.working_counter = wkc
        if wkc < self.expected_wkc:
            self.process_errors += UInt64(1)
            return False
        return True

    def mark_tx(mut self):
        """Registra el envío de un datagrama de proceso."""
        self.frames_sent += UInt64(1)
        self.process_pending = True

    def mark_lost(mut self):
        """Registra una trama perdida."""
        self.frames_lost += UInt64(1)
        self.process_pending = False

    def set_dc_time(mut self, value: UInt64):
        """Guarda la última lectura del reloj DC (SYSTIME)."""
        self.dc_time = value

    def get_dc_time(self) -> UInt64:
        """Última lectura del reloj DC."""
        return self.dc_time

    def ready_for_processdata(self) -> Bool:
        """True si el bus está configurado y el IOMap cabe en un datagrama."""
        return self.is_configured and self.iomap_size <= UInt32(
            EC_MAX_DATAGRAM_DATA
        )

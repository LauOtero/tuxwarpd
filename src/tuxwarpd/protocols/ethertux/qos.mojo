"""QoS P0..P5, LAPM y backpressure de EtherTux sobre `tux_framework.rt.tdma`."""

from std.collections import Array
from std.format import Writable, Writer

from contracts.errors import HalError, HalErrorKind
from tux_framework.rt.tdma import TokenBucket
from tuxwarpd.protocols.ethertux.types import ET_PRIORITIES

comptime QOS_PAUSE_P1_AT: UInt64 = 90
comptime QOS_PAUSE_P2_AT: UInt64 = 95
comptime QOS_DEFAULT_PAUSE_PERCENT: UInt8 = 80
comptime QOS_DEFAULT_LAPM_HIGH: UInt8 = 80
comptime QOS_DEFAULT_LAPM_LOW: UInt8 = 60


def _default_rate_mbps(priority: Int) -> UInt64:
    if priority == 0:
        return UInt64(5)
    if priority == 1:
        return UInt64(5)
    if priority == 2:
        return UInt64(50)
    if priority == 3:
        return UInt64(30)
    if priority == 4:
        return UInt64(20)
    return UInt64(15)


def _default_burst(priority: Int) -> UInt64:
    if priority == 0:
        return UInt64(4096)
    if priority == 1:
        return UInt64(8192)
    if priority == 2:
        return UInt64(65536)
    if priority == 3:
        return UInt64(131072)
    if priority == 4:
        return UInt64(131072)
    return UInt64(262144)


enum QosAdmission(Equatable, ImplicitlyCopyable, Writable):
    """Veredicto de admisión de una trama en el controlador QoS."""

    case admitted
    case backpressure
    case dropped

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .admitted:
                writer.write("admitted")
            case .backpressure:
                writer.write("backpressure")
            case .dropped:
                writer.write("dropped")


@fieldwise_init
struct QosStats(Copyable, Movable, ImplicitlyCopyable):
    """Contadores de admisión/degradación/descarte del controlador QoS."""

    var admitted: UInt64
    var backpressure: UInt64
    var dropped: UInt64
    var degraded: UInt64
    var bytes_admitted: UInt64


def empty_qos_stats() -> QosStats:
    """Estadísticas QoS a cero."""
    return QosStats(
        admitted=UInt64(0),
        backpressure=UInt64(0),
        dropped=UInt64(0),
        degraded=UInt64(0),
        bytes_admitted=UInt64(0),
    )


@fieldwise_init
struct QosConfig(Copyable, Movable):
    """Configuración QoS: cubetas iniciales por prioridad y política LAPM."""

    var buckets: Array[TokenBucket, ET_PRIORITIES]
    var pause_percent: UInt8
    var lapm_enabled: Bool
    var lapm_high_percent: UInt8
    var lapm_low_percent: UInt8


def default_qos_config(
    link_bps: UInt64 = 1_000_000_000
) -> QosConfig:
    """Configuración por defecto para un enlace de `link_bps` bits/s."""
    var buckets = Array[TokenBucket, ET_PRIORITIES](
        fill=TokenBucket.create(UInt64(0), UInt64(0))
    )
    var scale = link_bps
    if scale == UInt64(0):
        scale = UInt64(1_000_000_000)
    for i in range(ET_PRIORITIES):
        var rate = (
            _default_rate_mbps(i) * UInt64(1_000_000) * scale
        ) // UInt64(1_000_000_000)
        if _default_rate_mbps(i) > UInt64(0) and rate == UInt64(0):
            rate = UInt64(1)
        buckets[i] = TokenBucket.create(rate, _default_burst(i))
    return QosConfig(
        buckets=buckets^,
        pause_percent=QOS_DEFAULT_PAUSE_PERCENT,
        lapm_enabled=True,
        lapm_high_percent=QOS_DEFAULT_LAPM_HIGH,
        lapm_low_percent=QOS_DEFAULT_LAPM_LOW,
    )


def _degrade_from(priority: UInt8) -> UInt8:
    """Siguiente prioridad en la cadena de degradación (misma si terminal)."""
    if priority == UInt8(0):
        return UInt8(0)
    if priority == UInt8(1):
        return UInt8(2)
    if priority == UInt8(2):
        return UInt8(4)
    if priority == UInt8(3):
        return UInt8(4)
    return UInt8(5)


struct Qos(Movable):
    """Controlador QoS jerárquico P0..P5 con LAPM y backpressure."""

    var buckets: Array[TokenBucket, ET_PRIORITIES]
    var effective: Array[UInt8, ET_PRIORITIES]
    var pause_percent: UInt8
    var lapm_enabled: Bool
    var lapm_high_percent: UInt8
    var lapm_low_percent: UInt8
    var stats: QosStats

    def __init__(out self):
        self.buckets = default_qos_config().buckets.copy()
        self.effective = Array[UInt8, ET_PRIORITIES](fill=UInt8(0))
        for i in range(ET_PRIORITIES):
            self.effective[i] = UInt8(i)
        self.pause_percent = QOS_DEFAULT_PAUSE_PERCENT
        self.lapm_enabled = True
        self.lapm_high_percent = QOS_DEFAULT_LAPM_HIGH
        self.lapm_low_percent = QOS_DEFAULT_LAPM_LOW
        self.stats = empty_qos_stats()

    @staticmethod
    def create_default(
        link_bps: UInt64 = 1_000_000_000
    ) -> Qos:
        """Crea un controlador con la configuración por defecto del enlace."""
        var q = Qos()
        q.configure(default_qos_config(link_bps))
        return q^

    def configure(mut self, cfg: QosConfig):
        """Aplica configuración y reinicia cubetas/estadísticas."""
        self.buckets = cfg.buckets.copy()
        self.pause_percent = cfg.pause_percent
        self.lapm_enabled = cfg.lapm_enabled
        self.lapm_high_percent = cfg.lapm_high_percent
        self.lapm_low_percent = cfg.lapm_low_percent
        for i in range(ET_PRIORITIES):
            self.effective[i] = UInt8(i)
        self.stats = empty_qos_stats()

    def occupancy(self, priority: UInt8) -> UInt64:
        """Ocupación porcentual (0..100) de la cubeta de `priority`."""
        if priority >= UInt8(ET_PRIORITIES):
            return UInt64(100)
        return self.buckets[Int(priority)].occupancy_percent()

    def effective_priority(self, priority: UInt8) -> UInt8:
        """Prioridad efectiva tras aplicar la histéresis LAPM."""
        if priority >= UInt8(ET_PRIORITIES):
            return UInt8(5)
        return self.effective[Int(priority)]

    def _update_lapm(mut self):
        if not self.lapm_enabled:
            for i in range(ET_PRIORITIES):
                self.effective[i] = UInt8(i)
            return
        var occ3 = self.buckets[3].occupancy_percent()
        var occ4 = self.buckets[4].occupancy_percent()
        var hi = UInt64(self.lapm_high_percent)
        var lo = UInt64(self.lapm_low_percent)
        if self.effective[3] == UInt8(3) and occ3 >= hi:
            self.effective[3] = UInt8(4)
        elif self.effective[3] == UInt8(4) and occ3 <= lo:
            self.effective[3] = UInt8(3)
        if self.effective[4] == UInt8(4) and occ4 >= hi:
            self.effective[4] = UInt8(5)
        elif self.effective[4] == UInt8(5) and occ4 <= lo:
            self.effective[4] = UInt8(4)

    def backpressure(self, priority: UInt8) -> Bool:
        """True si la clase debe reducir tasa por congestión de superiores."""
        if priority <= UInt8(1):
            return False
        if priority >= UInt8(2) and self.occupancy(UInt8(0)) >= UInt64(
            self.pause_percent
        ):
            return True
        if priority >= UInt8(3) and self.occupancy(UInt8(1)) >= QOS_PAUSE_P1_AT:
            return True
        if priority >= UInt8(4) and self.occupancy(UInt8(2)) >= QOS_PAUSE_P2_AT:
            return True
        return False

    def admit(
        mut self, priority: UInt8, nbytes: Int, now_ns: UInt64
    ) raises HalError -> QosAdmission:
        """Admite o degrada una trama de `nbytes` según cubetas y LAPM."""
        if priority >= UInt8(ET_PRIORITIES) or nbytes < 0:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="prioridad o tamaño inválidos en QoS",
                device=-1,
            )
        self._update_lapm()
        var attempt = self.effective_priority(priority)
        var used_degrade = False
        while True:
            self.buckets[Int(attempt)].refill(now_ns)
            if (
                self.buckets[Int(attempt)].available() >= UInt64(nbytes)
            ):
                _ = self.buckets[Int(attempt)].try_consume(
                    UInt64(nbytes), now_ns
                )
                self.stats.admitted += 1
                self.stats.bytes_admitted += UInt64(nbytes)
                if used_degrade:
                    self.stats.degraded += 1
                self._update_lapm()
                return QosAdmission.admitted
            if attempt == UInt8(5):
                self.stats.dropped += 1
                return QosAdmission.dropped
            var next_prio = _degrade_from(attempt)
            if next_prio == attempt:
                self.stats.backpressure += 1
                return QosAdmission.backpressure
            attempt = next_prio
            used_degrade = True

    def get_stats(self) -> QosStats:
        """Copia de los contadores QoS."""
        return self.stats

    def reset_stats(mut self):
        """Pone a cero los contadores QoS."""
        self.stats = empty_qos_stats()

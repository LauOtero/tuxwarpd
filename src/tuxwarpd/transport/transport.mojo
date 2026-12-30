"""Contrato de transporte, salud, circuit breaker y multi-NIC de tuxwarpd."""

from std.collections import Array
from std.format import Writable, Writer
from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError
from tuxwarpd.core.clock import timestamp_ns

comptime MAX_TRANSPORT_ADAPTERS: Int = 16
comptime CB_CLOSED: UInt8 = 0
comptime CB_OPEN: UInt8 = 1
comptime CB_HALF_OPEN: UInt8 = 2
comptime CB_FAILURE_THRESHOLD: UInt32 = 5


def deadline_to_timeout_us(
    deadline_ns: UInt64, default_us: Int
) -> Int:
    """Convierte un plazo absoluto en timeout µs acotado (0 = inmediato)."""
    if deadline_ns == UInt64(0):
        return default_us
    var now = timestamp_ns()
    if deadline_ns <= now:
        return 0
    var delta = (deadline_ns - now) // UInt64(1000)
    if delta > UInt64(2_147_483_647):
        return 2_147_483_647
    return Int(delta)


enum TransportType(Equatable, ImplicitlyCopyable, Writable):
    """Tipo de transporte Ethernet de capa 2 (EtherCAT o EtherTux)."""

    case ethercat
    case ethertux

    def code(self) -> UInt8:
        match self:
            case .ethercat:
                return UInt8(3)
            case .ethertux:
                return UInt8(6)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .ethercat:
                writer.write("ethercat")
            case .ethertux:
                writer.write("ethertux")


enum LoadBalanceAlgo(Equatable, ImplicitlyCopyable, Writable):
    """Algoritmo de balanceo de carga entre NICs."""

    case round_robin
    case weighted
    case rate_based
    case adaptive
    case least_latency
    case qpolicy

    def code(self) -> UInt8:
        """Código numérico estable de `tuxwarp_load_balance_algo_t`."""
        match self:
            case .round_robin:
                return UInt8(0)
            case .weighted:
                return UInt8(1)
            case .rate_based:
                return UInt8(2)
            case .adaptive:
                return UInt8(3)
            case .least_latency:
                return UInt8(4)
            case .qpolicy:
                return UInt8(5)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .round_robin:
                writer.write("round_robin")
            case .weighted:
                writer.write("weighted")
            case .rate_based:
                writer.write("rate_based")
            case .adaptive:
                writer.write("adaptive")
            case .least_latency:
                writer.write("least_latency")
            case .qpolicy:
                writer.write("qpolicy")


def load_balance_from_string(name: String) -> LoadBalanceAlgo:
    """Convierte un nombre de configuración en algoritmo (adaptive por defecto)."""
    var v = String(name.strip())
    if v == "round_robin" or v == "0":
        return LoadBalanceAlgo.round_robin
    if v == "weighted" or v == "1":
        return LoadBalanceAlgo.weighted
    if v == "rate_based" or v == "2":
        return LoadBalanceAlgo.rate_based
    if v == "adaptive" or v == "3":
        return LoadBalanceAlgo.adaptive
    if v == "least_latency" or v == "4":
        return LoadBalanceAlgo.least_latency
    if v == "qpolicy" or v == "5":
        return LoadBalanceAlgo.qpolicy
    return LoadBalanceAlgo.adaptive


@fieldwise_init
struct TransportHealth(Copyable, Movable, ImplicitlyCopyable):
    """Salud del adaptador: EWMA, contadores y estado del circuit breaker."""

    var last_success_ns: UInt64
    var last_failure_ns: UInt64
    var consecutive_successes: UInt32
    var consecutive_failures: UInt32
    var error_rate: Float64
    var avg_latency_ns: UInt64
    var cb_state: UInt8
    var packet_sent: UInt64
    var packet_received: UInt64
    var packet_dropped: UInt64
    var seq_counter: UInt64


def empty_transport_health() -> TransportHealth:
    """Salud inicial en estado cerrado."""
    return TransportHealth(
        last_success_ns=UInt64(0),
        last_failure_ns=UInt64(0),
        consecutive_successes=UInt32(0),
        consecutive_failures=UInt32(0),
        error_rate=Float64(0.0),
        avg_latency_ns=UInt64(0),
        cb_state=CB_CLOSED,
        packet_sent=UInt64(0),
        packet_received=UInt64(0),
        packet_dropped=UInt64(0),
        seq_counter=UInt64(0),
    )


def record_health_success(
    mut health: TransportHealth,
    now_ns: UInt64,
    latency_ns: UInt64,
) -> None:
    """Actualiza salud tras un envío/recepción correcto (EWMA + CB)."""
    health.last_success_ns = now_ns
    health.consecutive_successes += UInt32(1)
    health.consecutive_failures = UInt32(0)
    health.error_rate = health.error_rate * Float64(0.5)
    if health.avg_latency_ns == UInt64(0):
        health.avg_latency_ns = latency_ns
    else:
        health.avg_latency_ns = (
            health.avg_latency_ns * UInt64(9) + latency_ns
        ) // UInt64(10)
    if health.cb_state == CB_OPEN:
        health.cb_state = CB_HALF_OPEN


def record_health_failure(
    mut health: TransportHealth,
    now_ns: UInt64,
    failure_threshold: UInt32 = CB_FAILURE_THRESHOLD,
    error_rate_threshold: Float64 = 0.1,
) -> None:
    """Actualiza salud tras un fallo; abre el circuit breaker si persiste."""
    health.last_failure_ns = now_ns
    health.consecutive_successes = UInt32(0)
    health.consecutive_failures += UInt32(1)
    health.error_rate = health.error_rate * Float64(0.9) + Float64(0.1)
    if (
        health.consecutive_failures >= failure_threshold
        and health.error_rate > error_rate_threshold
    ):
        health.cb_state = CB_OPEN


trait Transport:
    """Contrato mínimo de un adaptador de transporte de tuxwarpd."""

    def transport_type(self) -> TransportType:
        ...

    def open(mut self) raises HalError:
        ...

    def close(mut self):
        ...

    def send(
        mut self,
        data: ImmPointer[UInt8, _],
        n: Int,
        deadline_ns: UInt64,
    ) raises HalError:
        ...

    def recv(
        mut self,
        dst: MutPointer[UInt8, _],
        cap: Int,
        deadline_ns: UInt64,
    ) raises HalError -> Int:
        ...

    def health(self) -> TransportHealth:
        ...


@fieldwise_init
struct MultiNicConfig(Copyable, Movable, ImplicitlyCopyable):
    """Política multi-NIC multi-protocolo: balanceo, failover y salud."""

    var max_adapters: UInt32
    var load_balance_algo: LoadBalanceAlgo
    var enable_load_balancing: Bool
    var enable_failover: Bool
    var health_check_interval_ns: UInt64
    var health_threshold_error_rate: Float64
    var failure_threshold: UInt32
    var recovery_timeout_ms: UInt32
    var priority: UInt8


def default_multi_nic_config() -> MultiNicConfig:
    """Configuración por defecto: balanceo adaptativo y failover activo."""
    return MultiNicConfig(
        max_adapters=UInt32(MAX_TRANSPORT_ADAPTERS),
        load_balance_algo=LoadBalanceAlgo.adaptive,
        enable_load_balancing=True,
        enable_failover=True,
        health_check_interval_ns=UInt64(1_000_000_000),
        health_threshold_error_rate=Float64(0.1),
        failure_threshold=UInt32(CB_FAILURE_THRESHOLD),
        recovery_timeout_ms=UInt32(500),
        priority=UInt8(5),
    )


@fieldwise_init
struct MultiNicStats(Copyable, Movable, ImplicitlyCopyable):
    """Estadísticas agregadas del enrutador multi-NIC."""

    var active_adapters: UInt32
    var failovers: UInt64
    var circuit_breaker_events: UInt64
    var total_sent: UInt64
    var total_received: UInt64
    var total_dropped: UInt64


def empty_multi_nic_stats() -> MultiNicStats:
    """Estadísticas a cero."""
    return MultiNicStats(
        active_adapters=UInt32(0),
        failovers=UInt64(0),
        circuit_breaker_events=UInt64(0),
        total_sent=UInt64(0),
        total_received=UInt64(0),
        total_dropped=UInt64(0),
    )


struct MultiNicRouter(Movable):
    """Selección determinista de coste acotado (16 ranuras) con failover.

    Soporta protocolos EtherTux y EtherCAT simultáneamente: `kind` identifica
    el protocolo de cada ranura y la selección puede filtrar por protocolo
    (`select_for`) para balancear la carga entre las NICs de cada uno.
    """

    var config: MultiNicConfig
    var health: Array[TransportHealth, MAX_TRANSPORT_ADAPTERS]
    var kind: Array[TransportType, MAX_TRANSPORT_ADAPTERS]
    var active: Array[UInt8, MAX_TRANSPORT_ADAPTERS]
    var present: Array[UInt8, MAX_TRANSPORT_ADAPTERS]
    var priority: Array[UInt8, MAX_TRANSPORT_ADAPTERS]
    var bytes_sent: Array[UInt64, MAX_TRANSPORT_ADAPTERS]
    var load_cursor: UInt32
    var last_health_check_ns: UInt64
    var failovers: UInt64
    var circuit_breaker_events: UInt64

    def __init__(out self):
        self.config = default_multi_nic_config()
        self.health = Array[TransportHealth, MAX_TRANSPORT_ADAPTERS](
            fill=empty_transport_health()
        )
        self.kind = Array[TransportType, MAX_TRANSPORT_ADAPTERS](
            fill=TransportType.ethertux
        )
        self.active = Array[UInt8, MAX_TRANSPORT_ADAPTERS](fill=UInt8(0))
        self.present = Array[UInt8, MAX_TRANSPORT_ADAPTERS](fill=UInt8(0))
        self.priority = Array[UInt8, MAX_TRANSPORT_ADAPTERS](fill=UInt8(0))
        self.bytes_sent = Array[UInt64, MAX_TRANSPORT_ADAPTERS](fill=UInt64(0))
        self.load_cursor = UInt32(0)
        self.last_health_check_ns = UInt64(0)
        self.failovers = UInt64(0)
        self.circuit_breaker_events = UInt64(0)

    def configure(mut self, cfg: MultiNicConfig):
        """Aplica política multi-NIC (normaliza límites inválidos)."""
        var c = cfg
        if (
            c.max_adapters == UInt32(0)
            or c.max_adapters > UInt32(MAX_TRANSPORT_ADAPTERS)
        ):
            c.max_adapters = UInt32(MAX_TRANSPORT_ADAPTERS)
        if c.failure_threshold == UInt32(0):
            c.failure_threshold = UInt32(1)
        self.config = c

    def _limit(self) -> Int:
        var m = Int(self.config.max_adapters)
        if m <= 0 or m > MAX_TRANSPORT_ADAPTERS:
            return MAX_TRANSPORT_ADAPTERS
        return m

    def add_adapter(
        mut self,
        index: Int,
        prio: UInt8,
        now_ns: UInt64,
        kind: TransportType = TransportType.ethertux,
    ) -> Bool:
        """Registra y activa un adaptador (protocolo y prioridad dados)."""
        if index < 0 or index >= self._limit():
            return False
        if self.present[index] != UInt8(0):
            return False
        self.present[index] = UInt8(1)
        self.active[index] = UInt8(1)
        self.priority[index] = prio
        self.kind[index] = kind
        self.bytes_sent[index] = UInt64(0)
        var h = empty_transport_health()
        h.last_success_ns = now_ns
        self.health[index] = h
        return True

    def protocol_of(self, index: Int) -> TransportType:
        """Protocolo asociado a una ranura (`ethertux` si inválida)."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return TransportType.ethertux
        return self.kind[index]

    def set_active(
        mut self, index: Int, active: Bool
    ) -> Bool:
        """Activa o desactiva un adaptador presente."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return False
        if self.present[index] == UInt8(0):
            return False
        self.active[index] = UInt8(1) if active else UInt8(0)
        return True

    def note_success(
        mut self,
        index: Int,
        now_ns: UInt64,
        latency_ns: UInt64,
        bytes: UInt64 = 0,
    ) -> Bool:
        """Registra un éxito en el adaptador (y los bytes transmitidos)."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return False
        if self.present[index] == UInt8(0):
            return False
        var h = self.health[index].copy()
        var was_open = h.cb_state == CB_OPEN
        record_health_success(h, now_ns, latency_ns)
        h.packet_sent += UInt64(1)
        h.seq_counter += UInt64(1)
        self.health[index] = h.copy()
        if bytes > UInt64(0):
            self.bytes_sent[index] += bytes
        if was_open:
            self.circuit_breaker_events += UInt64(1)
        return True

    def note_failure(mut self, index: Int, now_ns: UInt64) -> Bool:
        """Registra un fallo y actualiza el circuit breaker."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return False
        if self.present[index] == UInt8(0):
            return False
        var h = self.health[index].copy()
        var was_closed = h.cb_state != CB_OPEN
        record_health_failure(
            h,
            now_ns,
            self.config.failure_threshold,
            self.config.health_threshold_error_rate,
        )
        if was_closed and h.cb_state == CB_OPEN:
            self.circuit_breaker_events += UInt64(1)
        self.health[index] = h.copy()
        return True

    def note_received(mut self, index: Int) -> Bool:
        """Incrementa el contador de tramas recibidas del adaptador."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return False
        if self.present[index] == UInt8(0):
            return False
        self.health[index].packet_received += UInt64(1)
        return True

    def note_dropped(mut self, index: Int) -> Bool:
        """Incrementa el contador de tramas descartadas del adaptador."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return False
        if self.present[index] == UInt8(0):
            return False
        self.health[index].packet_dropped += UInt64(1)
        return True

    def update_health(mut self, now_ns: UInt64) -> UInt32:
        """Pasa adaptadores abiertos a semiabiertos tras el tiempo de recuperación."""
        var recovered = UInt32(0)
        var timeout_ns = (
            UInt64(self.config.recovery_timeout_ms) * UInt64(1_000_000)
        )
        var limit = self._limit()
        for i in range(limit):
            if self.present[i] == UInt8(0):
                continue
            var h = self.health[i].copy()
            if (
                h.cb_state == CB_OPEN
                and now_ns > h.last_failure_ns
                and now_ns - h.last_failure_ns >= timeout_ns
            ):
                h.cb_state = CB_HALF_OPEN
                self.health[i] = h.copy()
                recovered += UInt32(1)
        return recovered

    def periodic_health_check(mut self, now_ns: UInt64) -> UInt32:
        """Ejecuta `update_health` como máximo cada `health_check_interval_ns`."""
        var interval = self.config.health_check_interval_ns
        if interval == UInt64(0):
            return self.update_health(now_ns)
        if self.last_health_check_ns == UInt64(0):
            self.last_health_check_ns = now_ns
            return self.update_health(now_ns)
        if (
            now_ns > self.last_health_check_ns
            and now_ns - self.last_health_check_ns >= interval
        ):
            self.last_health_check_ns = now_ns
            return self.update_health(now_ns)
        return UInt32(0)

    def _eligible(
        self,
        i: Int,
        want_kind: Bool,
        kind: TransportType,
        max_priority: UInt8,
        exclude: Int,
        use_err_filter: Bool,
    ) -> Bool:
        if i == exclude:
            return False
        if self.present[i] == UInt8(0) or self.active[i] == UInt8(0):
            return False
        if want_kind and self.kind[i] != kind:
            return False
        if self.priority[i] > max_priority:
            return False
        if self.health[i].cb_state == CB_OPEN:
            return False
        if (
            use_err_filter
            and self.health[i].cb_state == CB_CLOSED
            and self.health[i].error_rate
            > self.config.health_threshold_error_rate
        ):
            return False
        return True

    def _select_impl(
        mut self,
        max_priority: UInt8,
        want_kind: Bool,
        kind: TransportType,
        exclude: Int,
    ) -> Int:
        var limit = self._limit()
        if limit <= 0:
            return -1
        var algo = self.config.load_balance_algo
        if not self.config.enable_load_balancing:
            algo = LoadBalanceAlgo.qpolicy
        var start = Int(self.load_cursor % UInt32(limit))

        if algo == LoadBalanceAlgo.qpolicy:
            var best = -1
            var best_prio: UInt8 = 255
            for step in range(limit):
                var i = (start + step) % limit
                if not self._eligible(
                    i, want_kind, kind, max_priority, exclude, False
                ):
                    continue
                if best < 0 or self.priority[i] < best_prio or (
                    self.priority[i] == best_prio
                    and self.health[i].avg_latency_ns
                    < self.health[best].avg_latency_ns
                ):
                    best = i
                    best_prio = self.priority[i]
            if best >= 0:
                self.load_cursor = UInt32((best + 1) % limit)
            return best

        if (
            algo == LoadBalanceAlgo.round_robin
            or algo == LoadBalanceAlgo.adaptive
        ):
            var passes = 2 if algo == LoadBalanceAlgo.adaptive else 1
            for pass_i in range(passes):
                var use_err = (
                    algo == LoadBalanceAlgo.adaptive and pass_i == 0
                )
                for step in range(limit):
                    var i = (start + step) % limit
                    if self._eligible(
                        i, want_kind, kind, max_priority, exclude, use_err
                    ):
                        self.load_cursor = UInt32((i + 1) % limit)
                        return i
            return -1

        if algo == LoadBalanceAlgo.least_latency:
            var best = -1
            var best_lat = UInt64(0)
            for step in range(limit):
                var i = (start + step) % limit
                if not self._eligible(
                    i, want_kind, kind, max_priority, exclude, False
                ):
                    continue
                var lat = self.health[i].avg_latency_ns
                if best < 0 or lat < best_lat:
                    best = i
                    best_lat = lat
            if best >= 0:
                self.load_cursor = UInt32((best + 1) % limit)
            return best

        if algo == LoadBalanceAlgo.weighted:
            var best = -1
            var best_score = UInt32.max
            for step in range(limit):
                var i = (start + step) % limit
                if not self._eligible(
                    i, want_kind, kind, max_priority, exclude, False
                ):
                    continue
                var err_q = UInt32(
                    self.health[i].error_rate * Float64(255.0)
                )
                var lat_q = UInt32(
                    (self.health[i].avg_latency_ns >> UInt64(20))
                    & UInt64(0xFFFF)
                )
                var score = (
                    (err_q * UInt32(7)) + (lat_q * UInt32(3))
                ) >> UInt32(4)
                if best < 0 or score < best_score:
                    best = i
                    best_score = score
            if best >= 0:
                self.load_cursor = UInt32((best + 1) % limit)
            return best

        # rate_based: menor volumen transmitido acumulado
        var best = -1
        var best_bytes = UInt64(0)
        for step in range(limit):
            var i = (start + step) % limit
            if not self._eligible(
                i, want_kind, kind, max_priority, exclude, False
            ):
                continue
            var b = self.bytes_sent[i]
            if best < 0 or b < best_bytes:
                best = i
                best_bytes = b
        if best >= 0:
            self.load_cursor = UInt32((best + 1) % limit)
        return best

    def select(mut self, max_priority: UInt8) -> Int:
        """Elige adaptador sano activo (cualquier protocolo) según política."""
        return self._select_impl(max_priority, False, TransportType.ethertux, -1)

    def select_any(mut self) -> Int:
        """Selección cualquiera con la prioridad global configurada."""
        return self.select(self.config.priority)

    def select_for(
        mut self, kind: TransportType, max_priority: UInt8
    ) -> Int:
        """Elige adaptador sano activo del protocolo `kind`."""
        return self._select_impl(max_priority, True, kind, -1)

    def select_any_for(mut self, kind: TransportType) -> Int:
        """Selección del protocolo `kind` con la prioridad global."""
        return self.select_for(kind, self.config.priority)

    def trigger_failover(
        mut self, failed_index: Int, now_ns: UInt64
    ) -> Int:
        """Marca el fallo y conmuta al mejor adaptador del mismo protocolo."""
        var want_kind = (
            failed_index >= 0 and failed_index < MAX_TRANSPORT_ADAPTERS
        )
        var kind = self.protocol_of(failed_index)
        _ = self.note_failure(failed_index, now_ns)
        if not self.config.enable_failover:
            return failed_index if failed_index >= 0 else -1
        var next = self._select_impl(UInt8(255), want_kind, kind, failed_index)
        if next >= 0:
            self.failovers += UInt64(1)
            return next
        return -1

    def trigger_failover_for(
        mut self, kind: TransportType, failed_index: Int, now_ns: UInt64
    ) -> Int:
        """Failover restringido al protocolo `kind`."""
        _ = self.note_failure(failed_index, now_ns)
        if not self.config.enable_failover:
            return -1
        var next = self._select_impl(UInt8(255), True, kind, failed_index)
        if next >= 0:
            self.failovers += UInt64(1)
            return next
        return -1

    def is_failover_ready(self, index: Int) -> Bool:
        """True si el adaptador está presente, activo y no abierto."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return False
        if self.present[index] == UInt8(0) or self.active[index] == UInt8(0):
            return False
        return self.health[index].cb_state != CB_OPEN

    def health_of(self, index: Int) -> TransportHealth:
        """Copia de la salud del adaptador (o vacía si no existe)."""
        if index < 0 or index >= MAX_TRANSPORT_ADAPTERS:
            return empty_transport_health()
        if self.present[index] == UInt8(0):
            return empty_transport_health()
        return self.health[index].copy()

    def aggregate_stats(self) -> MultiNicStats:
        """Agrega contadores de todos los adaptadores presentes."""
        var stats = empty_multi_nic_stats()
        stats.failovers = self.failovers
        stats.circuit_breaker_events = self.circuit_breaker_events
        var limit = self._limit()
        for i in range(limit):
            if self.present[i] == UInt8(0):
                continue
            if self.active[i] != UInt8(0):
                stats.active_adapters += UInt32(1)
            stats.total_sent += self.health[i].packet_sent
            stats.total_received += self.health[i].packet_received
            stats.total_dropped += self.health[i].packet_dropped
        return stats

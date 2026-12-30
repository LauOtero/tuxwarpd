"""Monitor de heartbeat del cliente y disparo de Safe-State."""

comptime NS_PER_US: UInt64 = 1_000


@fieldwise_init
struct HeartbeatMonitor(Copyable, Movable, ImplicitlyCopyable):
    """Detecta clientes sin latido y contabiliza inyecciones Safe-State."""

    var timeout_us: UInt32
    var expired_count: UInt64
    var safe_state_count: UInt64

    @staticmethod
    def create(timeout_us: UInt32 = 2000) -> HeartbeatMonitor:
        """Crea el monitor con el timeout configurado."""
        return HeartbeatMonitor(
            timeout_us=timeout_us,
            expired_count=UInt64(0),
            safe_state_count=UInt64(0),
        )

    def timeout_ns(self) -> UInt64:
        """Timeout en nanosegundos."""
        return UInt64(self.timeout_us) * NS_PER_US

    def expired(self, now_ns: UInt64, client_hb_ns: UInt64) -> Bool:
        """True si el cliente lleva más de `timeout_us` sin latido."""
        if now_ns <= client_hb_ns:
            return False
        return (now_ns - client_hb_ns) > self.timeout_ns()

    def check(mut self, now_ns: UInt64, client_hb_ns: UInt64) -> Bool:
        """Evalúa el heartbeat; incrementa el contador si ha expirado."""
        if self.expired(now_ns, client_hb_ns):
            self.expired_count += UInt64(1)
            return True
        return False

    def record_safe_state(mut self):
        """Registra una inyección Safe-State ejecutada."""
        self.safe_state_count += UInt64(1)

    def next_client_hb_after_inject(self, now_ns: UInt64) -> UInt64:
        """Valor con el que el daemon reancla el heartbeat tras inyectar."""
        return now_ns

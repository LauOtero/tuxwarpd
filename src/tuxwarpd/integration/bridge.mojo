"""Puente de eventos de tuxwarpd: drenado y reenvío a un sink desacoplado."""

from contracts.errors import HalError
from tuxwarpd.core.types import EventRecord


@fieldwise_init
struct BridgeCounters(Copyable, Movable, ImplicitlyCopyable):
    """Contadores del puente de eventos."""

    var published: UInt64
    var consumed: UInt64
    var dropped: UInt64
    var errors: UInt64
    var forwarded: UInt64


def empty_bridge_counters() -> BridgeCounters:
    """Contadores a cero."""
    return BridgeCounters(
        published=UInt64(0),
        consumed=UInt64(0),
        dropped=UInt64(0),
        errors=UInt64(0),
        forwarded=UInt64(0),
    )


trait EventSource:
    """Fuente de eventos consultable con timeout (p. ej. executor/reactor)."""

    def poll_event(
        mut self, timeout_us: Int
    ) raises HalError -> Tuple[Bool, EventRecord]:
        ...


trait EventSink:
    """Consumidor de eventos: True si acepta, False si lo descarta."""

    def consume(mut self, event: EventRecord) -> Bool:
        ...


struct Bridge(Movable):
    """Adaptador de consumo `event source -> sink` con contadores."""

    var counters: BridgeCounters
    var attached: Bool

    def __init__(out self):
        self.counters = empty_bridge_counters()
        self.attached = False

    def attach(mut self):
        """Marca el puente como conectado."""
        self.attached = True

    def detach(mut self):
        """Desconecta el puente."""
        self.attached = False

    def pump[S: EventSink, R: EventSource](
        mut self,
        mut sink: S,
        mut source: R,
        max_events: Int,
        timeout_us: Int,
    ) raises HalError -> UInt64:
        """Drena hasta `max_events` del origen y los reenvía al sink."""
        if not self.attached:
            return UInt64(0)
        var limit = max_events
        if limit <= 0:
            limit = 1_000_000
        var forwarded = 0
        for i in range(limit):
            var wait = timeout_us if i == 0 else 0
            var got = source.poll_event(wait)
            if not got[0]:
                break
            var event = got[1].copy()
            self.counters.consumed += UInt64(1)
            if sink.consume(event):
                self.counters.forwarded += UInt64(1)
                forwarded += 1
            else:
                self.counters.dropped += UInt64(1)
        return UInt64(forwarded)

    def get_counters(self) -> BridgeCounters:
        """Copia de los contadores del puente."""
        return self.counters

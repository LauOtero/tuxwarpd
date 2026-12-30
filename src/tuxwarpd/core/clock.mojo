"""Reloj monotónico de tuxwarpd sobre `tux_framework.rt.fastclock`."""

from std.time import perf_counter_ns
from tux_framework.rt.fastclock import TscClock, read_tsc


def timestamp_ns() -> UInt64:
    """Timestamp monotónico del sistema en nanosegundos."""
    return UInt64(Int(perf_counter_ns()))


@fieldwise_init
struct FastClock(Movable):
    """Reloj de arranque: TSC calibrado (`TscClock`) o `perf_counter_ns`."""

    var clock: TscClock
    var base_tsc: UInt64
    var base_ns: UInt64
    var fast: Bool

    @staticmethod
    def init_calibrated(window_ns: Int = 1_000_000) -> FastClock:
        """Calibra el contador TSC contra `perf_counter_ns` (solo en arranque)."""
        var base_tsc = read_tsc()
        var base_ns = UInt64(Int(perf_counter_ns()))
        var clk = TscClock.calibrate(window_ns)
        var fast = clk.tsc_freq_hz != 0
        return FastClock(
            clock=clk,
            base_tsc=base_tsc,
            base_ns=base_ns,
            fast=fast,
        )

    @staticmethod
    def system() -> FastClock:
        """Reloj degradado al reloj monotónico del sistema."""
        return FastClock(
            clock=TscClock.from_freq(0),
            base_tsc=UInt64(0),
            base_ns=UInt64(0),
            fast=False,
        )

    def now_ns(self) -> UInt64:
        """Timestamp monotónico en nanosegundos."""
        if not self.fast:
            return UInt64(Int(perf_counter_ns()))
        return self.base_ns + self.clock.delta_ns(self.base_tsc, read_tsc())

    def hz(self) -> UInt64:
        """Frecuencia del contador en Hz (0 si está degradado)."""
        if self.fast:
            return self.clock.tsc_freq_hz
        return UInt64(0)

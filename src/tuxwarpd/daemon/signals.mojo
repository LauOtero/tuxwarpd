"""Vigilancia portable de señales de parada (`SIGINT`/`SIGTERM`).

Instala un manejador POSIX que escribe el número de señal en una tubería
auto-lectura (`self-pipe`) y expone `pending()` para consumirla sin bloquear.
Funciona con el runtime multihilo de Mojo (la señal la recibe cualquier hilo)
en Linux y macOS; en otros SO el vigilante queda inactivo sin abortar.
"""

from std.ffi import c_int, c_size_t, external_call
from std.memory import unsafe_stack_allocation
from std.sys.info import CompilationTarget

comptime SIGINT: Int32 = 2
comptime SIGTERM: Int32 = 15
comptime SIGNAL_PIPE_WRITE_FD: Int32 = 200
comptime _POLLIN: UInt16 = 1


def _on_signal(sig: c_int):
    """Manejador mínimo seguro para señal: escribe el número en la tubería."""
    var byte = unsafe_stack_allocation[1, UInt8]()
    byte.unsafe_store(0, UInt8(Int(sig) & 0xFF))
    _ = external_call["write", Int64](
        c_int(SIGNAL_PIPE_WRITE_FD), byte, c_size_t(1)
    )


@fieldwise_init
struct StopWatcher(Movable):
    """Tubería de auto-lectura con manejador de `SIGINT`/`SIGTERM`."""

    var fd: Int32
    var active: Bool
    var signo: Int32

    @staticmethod
    def create() -> StopWatcher:
        """Crea la tubería e instala el manejador; inactivo si falla."""
        comptime if (
            CompilationTarget.is_linux() or CompilationTarget.is_macos()
        ):
            var fds = unsafe_stack_allocation[2, Int32]()
            if external_call["pipe", c_int](
                UInt64(Int(fds))
            ) != 0:
                return StopWatcher(
                    fd=Int32(-1), active=False, signo=Int32(0)
                )
            var rfd = fds.unsafe_load(0)
            var wfd = fds.unsafe_load(1)
            if external_call["dup2", c_int](
                c_int(wfd), c_int(SIGNAL_PIPE_WRITE_FD)
            ) < 0:
                _ = external_call["close", c_int](c_int(rfd))
                _ = external_call["close", c_int](c_int(wfd))
                return StopWatcher(
                    fd=Int32(-1), active=False, signo=Int32(0)
                )
            if wfd != SIGNAL_PIPE_WRITE_FD:
                _ = external_call["close", c_int](c_int(wfd))
            var ok = True
            if external_call["signal", Int64](
                c_int(SIGINT), _on_signal
            ) == Int64(-1):
                ok = False
            if external_call["signal", Int64](
                c_int(SIGTERM), _on_signal
            ) == Int64(-1):
                ok = False
            if ok:
                return StopWatcher(
                    fd=Int32(rfd), active=True, signo=Int32(0)
                )
            _ = external_call["close", c_int](c_int(rfd))
            _ = external_call["close", c_int](c_int(SIGNAL_PIPE_WRITE_FD))
        return StopWatcher(fd=Int32(-1), active=False, signo=Int32(0))

    def pending(mut self) -> Bool:
        """True si llegó `SIGINT`/`SIGTERM` (consume el evento pendiente)."""
        if not self.active:
            return False
        var pfd = unsafe_stack_allocation[1, UInt64]()
        pfd.unsafe_store(0, UInt64(0))
        pfd.unsafe_bitcast[UInt32]().unsafe_store(0, UInt32(self.fd))
        var p16 = pfd.unsafe_bitcast[UInt16]()
        p16.unsafe_store(2, _POLLIN)
        var rc = external_call["poll", c_int, num_fixed_args=3](
            UInt64(Int(pfd)), c_size_t(1), c_int(0)
        )
        if rc <= 0 or p16.unsafe_load(3) == UInt16(0):
            return False
        var byte = unsafe_stack_allocation[1, UInt8]()
        var n = external_call["read", Int64](
            c_int(self.fd), byte, c_size_t(1)
        )
        if n <= 0:
            return False
        self.signo = Int32(byte.unsafe_load(0))
        return True

    def last_signal(self) -> Int32:
        """Último número de señal consumido (0 si ninguno)."""
        return self.signo

    def close(mut self):
        """Cierra la tubería y deja el vigilante inactivo."""
        if not self.active:
            return
        if self.fd >= 0:
            _ = external_call["close", c_int](c_int(self.fd))
        _ = external_call["close", c_int](c_int(SIGNAL_PIPE_WRITE_FD))
        self.fd = Int32(-1)
        self.active = False

"""Política de energía y bloqueo de C-states para tuxwarpd.

Reutiliza las sondas de `tux_framework.sys.power` (governor, turbo, RT throttling)
y aporta el bloqueo RAII de C-states mediante `/dev/cpu_dma_latency`.
"""

from std.ffi import c_int, c_size_t, external_call
from std.memory import unsafe_stack_allocation
from std.pathlib import Path
from std.sys.info import CompilationTarget

from contracts.errors import HalError, HalErrorKind
from tux_framework.sys.fs import path_exists
from tux_framework.sys.power import (
    cpu_governor,
    rt_runtime_us,
    set_cpu_governor,
    turbo_disabled,
)

comptime DMA_LATENCY_PATH: String = "/dev/cpu_dma_latency"
comptime NO_TURBO_PATH: String = (
    "/sys/devices/system/cpu/intel_pstate/no_turbo"
)
comptime AMD_NO_TURBO_PATH: String = (
    "/sys/devices/system/cpu/amd_pstate/no_turbo"
)
comptime BOOST_PATH: String = "/sys/devices/system/cpu/cpufreq/boost"
comptime _O_WRONLY_CLOEXEC: Int32 = 1 | 0x80000


@fieldwise_init
struct DmaLatencyHandle(Copyable, Movable):
    """Handle de bloqueo de C-states por `/dev/cpu_dma_latency`."""

    var fd: Int32
    var armed: Bool

    @staticmethod
    def acquire() raises HalError -> DmaLatencyHandle:
        """Abre `/dev/cpu_dma_latency` y solicita latencia máxima de 0 µs."""
        comptime if CompilationTarget.is_linux():
            if not path_exists(DMA_LATENCY_PATH):
                raise HalError(
                    kind=HalErrorKind.not_supported,
                    detail="no existe /dev/cpu_dma_latency",
                    device=-1,
                )
            var path = String(DMA_LATENCY_PATH)
            var fd = external_call["open", c_int, num_fixed_args=2](
                path.as_c_string_span(), c_int(_O_WRONLY_CLOEXEC)
            )
            if fd < 0:
                raise HalError(
                    kind=HalErrorKind.device_fault,
                    detail="open /dev/cpu_dma_latency falló",
                    device=-1,
                )
            var zero = unsafe_stack_allocation[1, UInt32]()
            zero.unsafe_store(0, UInt32(0))
            var written = external_call["write", Int64](
                fd, zero.unsafe_bitcast[UInt8](), c_size_t(4)
            )
            if written != 4:
                _ = external_call["close", c_int](fd)
                raise HalError(
                    kind=HalErrorKind.device_fault,
                    detail="write /dev/cpu_dma_latency falló",
                    device=-1,
                )
            return DmaLatencyHandle(fd=Int32(fd), armed=True)
        else:
            raise HalError(
                kind=HalErrorKind.not_supported,
                detail="cpu_dma_latency solo está disponible en Linux",
                device=-1,
            )

    def release(mut self):
        """Cierra el descriptivo (el kernel restaura la latencia original)."""
        if self.armed:
            _ = external_call["close", c_int](c_int(self.fd))
            self.armed = False


def governor() -> String:
    """Governor cpufreq actual (`cpu0`) o cadena vacía si no disponible."""
    return cpu_governor()


def set_governor(value: String) raises HalError:
    """Valida y aplica un governor de cpufreq en `cpu0`."""
    var allowed = (
        value == "performance"
        or value == "powersave"
        or value == "schedutil"
        or value == "ondemand"
        or value == "conservative"
        or value == "userspace"
    )
    if not allowed:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="governor de cpufreq desconocido",
            device=-1,
        )
    set_cpu_governor(value)


def _try_write(path: String, value: String) -> Bool:
    if not path_exists(path):
        return False
    try:
        Path(path).write_text(value)
        return True
    except:
        return False


def disable_turbo() -> Bool:
    """Desactiva turbo/boost por sysfs; True si al menos una ruta se escribió."""
    var changed = False
    if _try_write(NO_TURBO_PATH, "1"):
        changed = True
    if _try_write(AMD_NO_TURBO_PATH, "1"):
        changed = True
    if _try_write(BOOST_PATH, "0"):
        changed = True
    return changed


def turbo_is_disabled() -> Bool:
    """True si el turbo está desactivado según las sondas de tux_framework."""
    return turbo_disabled()


def rt_throttling_active() -> Bool:
    """True si el throttling de tiempo real está activo (o no es legible)."""
    return rt_runtime_us() != 0


def max_safe_rt_threads(total_cpus: Int, isolated_count: Int) -> Int:
    """Número máximo recomendado de hilos RT (deja housekeeping en CPU 0/1)."""
    if total_cpus < 3:
        return 1
    var limit = total_cpus - 2
    if isolated_count > 0 and isolated_count < limit:
        limit = isolated_count
    return limit

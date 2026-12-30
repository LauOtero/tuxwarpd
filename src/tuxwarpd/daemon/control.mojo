"""Servidor UDS de control del daemon: entrega del fd SHM por `SCM_RIGHTS`.

Reutiliza `tux_framework.ipc.uds_client` para el `sockaddr_un` y `SOL_SOCKET`
portables (Linux/macOS). Los clientes reciben el descriptor del segmento
compartido con `UdsClient.receive_shm_fd` y lo mapean con `map_shm`.
"""

from std.collections import Array
from std.ffi import c_int, c_size_t, external_call
from std.memory import (
    MutPointer,
    unsafe_memset,
    unsafe_stack_allocation,
)
from std.sys.info import CompilationTarget

from tux_framework.ipc.uds_client import (
    build_sockaddr_un,
    sol_socket,
)

comptime AF_UNIX: Int32 = 1
comptime SOCK_STREAM: Int32 = 1
comptime SCM_RIGHTS: Int32 = 1
comptime SOCKADDR_UN_BYTES: Int = 110
comptime _POLLIN: Int16 = 1

comptime _IS_MACOS = CompilationTarget.is_macos()


@inline(.always)
def _put_u64(buf: MutPointer[UInt8, _], off: Int, value: UInt64):
    buf.unsafe_offset(off).unsafe_bitcast[UInt64]().unsafe_store(0, value)


@inline(.always)
def _put_u32(buf: MutPointer[UInt8, _], off: Int, value: UInt32):
    buf.unsafe_offset(off).unsafe_bitcast[UInt32]().unsafe_store(0, value)


def _poll_readable(fd: Int32) -> Bool:
    """`poll(2)` no bloqueante (0 ms) para aceptar clientes sin parar el bucle."""
    var pfd = Array[UInt32, 2](fill=UInt32(0))
    pfd[0] = UInt32(fd)
    pfd[1] = UInt32(_POLLIN)
    var rc = external_call["poll", c_int, num_fixed_args=3](
        UInt64(Int(pfd.unsafe_ptr())),
        c_size_t(1),
        c_int(0),
    )
    if rc <= 0:
        return False
    return (pfd[1] >> UInt32(16)) != UInt32(0)


@fieldwise_init
struct ControlServer(Movable):
    """Listener UDS que entrega el fd SHM al primer cliente que conecta."""

    var fd: Int32
    var active: Bool
    var path: String

    @staticmethod
    def create(path: String) -> ControlServer:
        """Crea el socket de control (`active=False` si falla; no lanza)."""
        var found = False
        comptime if CompilationTarget.is_linux() or CompilationTarget.is_macos():
            var tmp = String(path)
            _ = external_call["unlink", c_int](tmp.as_c_string_span())
            var fd = external_call["socket", c_int](
                c_int(AF_UNIX), c_int(SOCK_STREAM), c_int(0)
            )
            if fd >= 0:
                var addr = unsafe_stack_allocation[SOCKADDR_UN_BYTES, UInt8]()
                var alen: Int32
                try:
                    alen = build_sockaddr_un(path, addr)
                except:
                    alen = Int32(0)
                if alen > 0:
                    var brc = external_call["bind", c_int, num_fixed_args=3](
                        fd, UInt64(Int(addr)), c_size_t(Int(alen))
                    )
                    if brc == 0:
                        if external_call["listen", c_int](
                            fd, c_int(8)
                        ) == 0:
                            found = True
                if not found:
                    _ = external_call["close", c_int](fd)
                    fd = Int32(-1)
            if found:
                return ControlServer(
                    fd=Int32(fd), active=True, path=String(path)
                )
        return ControlServer(fd=Int32(-1), active=False, path=String(""))

    def _send_fd(self, client: Int32, shm_fd: Int32) -> Bool:
        var data = unsafe_stack_allocation[1, UInt8]()
        data.unsafe_store(0, UInt8(1))
        var iov = unsafe_stack_allocation[2, UInt64]()
        iov.unsafe_store(0, UInt64(Int(data)))
        iov.unsafe_store(1, UInt64(1))
        var control = unsafe_stack_allocation[64, UInt8]()
        unsafe_memset(ptr=control, value=UInt8(0), count=64)
        var msg = unsafe_stack_allocation[64, UInt8]()
        unsafe_memset(ptr=msg, value=UInt8(0), count=64)
        _put_u64(msg, 16, UInt64(Int(iov)))
        _put_u64(msg, 32, UInt64(Int(control)))
        comptime if _IS_MACOS:
            _put_u32(msg, 24, UInt32(1))
            _put_u32(msg, 40, UInt32(16))
            _put_u32(control, 0, UInt32(16))
            _put_u32(control, 4, UInt32(sol_socket()))
            _put_u32(control, 8, UInt32(SCM_RIGHTS))
            _put_u32(control, 12, UInt32(shm_fd))
        else:
            _put_u64(msg, 24, UInt64(1))
            _put_u64(msg, 40, UInt64(24))
            _put_u64(control, 0, UInt64(20))
            _put_u32(control, 8, UInt32(sol_socket()))
            _put_u32(control, 12, UInt32(SCM_RIGHTS))
            _put_u32(control, 16, UInt32(shm_fd))
        var n = external_call["sendmsg", Int64, num_fixed_args=3](
            c_int(client), UInt64(Int(msg)), c_int(0)
        )
        return n > 0

    def try_send_fd(mut self, shm_fd: Int32) -> Bool:
        """Si hay un cliente esperando, le entrega `shm_fd` y cierra el socket."""
        if not self.active or self.fd < 0 or shm_fd < 0:
            return False
        if not _poll_readable(self.fd):
            return False
        var client = external_call["accept", c_int, num_fixed_args=3](
            c_int(self.fd), UInt64(0), UInt64(0)
        )
        if client < 0:
            return False
        var ok = self._send_fd(Int32(client), shm_fd)
        _ = external_call["close", c_int](client)
        return ok

    def close(mut self):
        """Cierra el listener y elimina el socket del sistema de archivos."""
        if self.fd >= 0:
            _ = external_call["close", c_int](c_int(self.fd))
            self.fd = Int32(-1)
        if self.active and self.path.byte_length() > 0:
            var tmp = self.path.copy()
            _ = external_call["unlink", c_int](tmp.as_c_string_span())
        self.active = False

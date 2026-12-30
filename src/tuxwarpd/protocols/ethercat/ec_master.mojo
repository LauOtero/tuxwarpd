"""Maestro EtherCAT: datagramas, escaneo, configuración IOMap y ciclo PDO.

Port fiel de `ec_master.c` + `ec_slave.c` sobre `tux_framework.net.raw_l2` y
`EcMasterCore`. El intercambio de datagramas usa buffers fijos preasignados
(sin asignación dinámica en el camino caliente) y esperas acotadas con reloj
monotónico.
"""

from std.collections import Array
from std.memory import (
    ImmPointer,
    MutPointer,
    unsafe_memmove,
    unsafe_memset,
    unsafe_stack_allocation,
)

from contracts.errors import HalError, HalErrorKind
from tux_framework.net.raw_l2 import RawL2Socket, interface_mac
from tux_framework.wire.pdu_codec import (
    read_u16_le,
    read_u32_le,
    write_u16_le,
    write_u32_le,
)

from tuxwarpd.core.clock import timestamp_ns
from tuxwarpd.protocols.ethercat.frame import (
    datagram_build,
    datagram_parse,
    frame_header,
    write_eth_header,
)
from tuxwarpd.protocols.ethercat.master import EcMasterCore
from tuxwarpd.protocols.ethercat.types import (
    EC_ECAT_HDR_LEN,
    EC_ETH_HDR_LEN,
    EC_ETHERTYPE,
    EC_LEN_MASK,
    EC_MAX_DATAGRAM_DATA,
    EC_MAX_FRAME,
    EC_MAX_SLAVES,
    EC_MAX_SM,
    EC_NODE_OFFSET,
    EC_REG_AL_CONTROL,
    EC_REG_AL_STATUS,
    EC_REG_DL_STATUS,
    EC_REG_FMMU0,
    EC_REG_SM0,
    EC_REG_STATION_ADDR,
    EC_REG_TYPE,
    EcCmd,
    EcSlave,
    empty_slave,
)

# Registros/constantes internas (ec_internal.h).
comptime EC_REG_ESCSUP: UInt16 = 0x0008
comptime EC_REG_EEPCTL: UInt16 = 0x0502
comptime EC_REG_EEPSTAT: UInt16 = 0x0502
comptime EC_REG_EEPADR: UInt16 = 0x0504
comptime EC_REG_EEPDAT: UInt16 = 0x0508
comptime EC_ECMD_READ: UInt16 = 0x0100
comptime EC_EEPSTAT_BUSY: UInt16 = 0x0020
comptime EC_EEPSTAT_ERR: UInt16 = 0x0042
comptime EC_TIMEOUT_EEP_US: UInt64 = 200_000
comptime EC_TIMEOUT_RET_US: UInt32 = 2_000
comptime EC_FMMU_LEN: Int = 16
comptime EC_SM_LEN: Int = 8
comptime EC_SMTYPE_UNUSED: UInt8 = 0
comptime EC_SMTYPE_OUTPUT: UInt8 = 3
comptime EC_SMTYPE_INPUT: UInt8 = 4
comptime EC_DEFAULT_MBXSM0: UInt32 = 0x00010026
comptime EC_DEFAULT_MBXSM1: UInt32 = 0x00010022
comptime EC_FMMU_READ: UInt8 = 0x02
comptime EC_FMMU_WRITE: UInt8 = 0x01
comptime EC_STATE_ERROR: UInt8 = 0x10
comptime EC_STATE_ACK: UInt8 = 0x10
comptime EC_SII_MANUF: UInt16 = 0x0008
comptime EC_SII_REV: UInt16 = 0x000C
comptime EC_SII_RXMBXADR: UInt16 = 0x0018


@fieldwise_init
struct EcSlaveCfg(Copyable, Movable):
    """Configuración interna de Sync Managers y buzón por esclavo."""

    var itype: UInt16
    var dtype: UInt16
    var sm_start: Array[UInt16, EC_MAX_SM]
    var sm_len: Array[UInt16, EC_MAX_SM]
    var sm_flags: Array[UInt32, EC_MAX_SM]
    var sm_type: Array[UInt8, EC_MAX_SM]
    var mbx_wr: UInt16
    var mbx_wl: UInt16
    var mbx_rr: UInt16
    var mbx_rl: UInt16
    var mbx_proto: UInt16


def empty_slave_cfg() -> EcSlaveCfg:
    """Configuración de esclavo vacía."""
    return EcSlaveCfg(
        itype=UInt16(0),
        dtype=UInt16(0),
        sm_start=Array[UInt16, EC_MAX_SM](fill=UInt16(0)),
        sm_len=Array[UInt16, EC_MAX_SM](fill=UInt16(0)),
        sm_flags=Array[UInt32, EC_MAX_SM](fill=UInt32(0)),
        sm_type=Array[UInt8, EC_MAX_SM](fill=UInt8(0)),
        mbx_wr=UInt16(0),
        mbx_wl=UInt16(0),
        mbx_rr=UInt16(0),
        mbx_rl=UInt16(0),
        mbx_proto=UInt16(0),
    )


@inline(.always)
def _reg_addr(adp: UInt16, ado: UInt16) -> UInt32:
    return UInt32(adp) | (UInt32(ado) << UInt32(16))


def _now_us() -> UInt64:
    return timestamp_ns() // UInt64(1_000)


struct EcMaster(Movable):
    """Maestro EtherCAT sobre Ethernet (EtherType 0x88A4)."""

    var sock: RawL2Socket
    var src_mac: Array[UInt8, 6]
    var core: EcMasterCore
    var cfgs: Array[EcSlaveCfg, EC_MAX_SLAVES]
    var iomap: Array[UInt8, EC_MAX_DATAGRAM_DATA]
    var o_bytes_total: UInt32
    var i_bytes_total: UInt32
    var default_timeout_us: UInt32
    var process_cycles: UInt64
    var has_dc: Bool
    var tx_frame: Array[UInt8, EC_MAX_FRAME]
    var rx_frame: Array[UInt8, EC_MAX_FRAME]

    def __init__(out self):
        self.sock = RawL2Socket()
        self.src_mac = Array[UInt8, 6](fill=UInt8(0))
        self.core = EcMasterCore()
        self.cfgs = Array[EcSlaveCfg, EC_MAX_SLAVES](
            fill=empty_slave_cfg()
        )
        self.iomap = Array[UInt8, EC_MAX_DATAGRAM_DATA](fill=UInt8(0))
        self.o_bytes_total = UInt32(0)
        self.i_bytes_total = UInt32(0)
        self.default_timeout_us = EC_TIMEOUT_RET_US
        self.process_cycles = UInt64(0)
        self.has_dc = False
        self.tx_frame = Array[UInt8, EC_MAX_FRAME](fill=UInt8(0))
        self.rx_frame = Array[UInt8, EC_MAX_FRAME](fill=UInt8(0))

    # ------------------------------------------------------------------
    # Ciclo de vida
    # ------------------------------------------------------------------
    def is_open(self) -> Bool:
        """True si el puerto L2 está abierto."""
        return self.sock.is_open()

    def open(
        mut self, ifname: String, promiscuous: Bool = True
    ) raises HalError:
        """Abre `ifname` como maestro EtherCAT (EtherType 0x88A4)."""
        if self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="maestro EtherCAT ya está abierto",
                device=-1,
            )
        self.sock.open(ifname, EC_ETHERTYPE, promiscuous)
        if not interface_mac(ifname, self.src_mac.unsafe_ptr()):
            self.sock.close()
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="no se pudo leer la MAC de " + ifname,
                device=-1,
            )
        self.core.clear()
        for i in range(EC_MAX_SLAVES):
            self.cfgs[i] = empty_slave_cfg()
        self.o_bytes_total = UInt32(0)
        self.i_bytes_total = UInt32(0)
        self.has_dc = False

    def close(mut self):
        """Cierra el puerto y reinicia el estado del bus."""
        self.sock.close()
        self.core.clear()
        self.o_bytes_total = UInt32(0)
        self.i_bytes_total = UInt32(0)
        self.has_dc = False

    def set_timeout(mut self, timeout_us: UInt32):
        """Fija el timeout por defecto de intercambio de datagramas."""
        self.default_timeout_us = timeout_us

    # ------------------------------------------------------------------
    # Intercambio de datagramas
    # ------------------------------------------------------------------
    def call(
        mut self,
        cmd: UInt8,
        address: UInt32,
        wdata: ImmPointer[UInt8, _],
        wdata_len: Int,
        rdata: MutPointer[UInt8, _],
        rdata_len: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Tuple[Bool, UInt16]:
        """Envía un datagrama y espera su respuesta (valida índice y cmd)."""
        if not self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="maestro EtherCAT no abierto",
                device=-1,
            )
        if wdata_len < 0 or wdata_len > EC_MAX_DATAGRAM_DATA:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="longitud de datagrama EtherCAT inválida",
                device=-1,
            )
        var bcast = Array[UInt8, 6](fill=UInt8(0xFF))
        var frame_ptr = self.tx_frame.unsafe_ptr()
        _ = write_eth_header(
            frame_ptr, bcast.unsafe_ptr(), self.src_mac.unsafe_ptr()
        )
        var dg_ptr = frame_ptr.unsafe_offset(
            EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN
        )
        var dg_cap = EC_MAX_FRAME - EC_ETH_HDR_LEN - EC_ECAT_HDR_LEN
        var dl = datagram_build(
            dg_ptr,
            dg_cap,
            cmd,
            UInt8(0),
            address,
            wdata,
            wdata_len,
            False,
        )
        if dl == 0:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="datagrama EtherCAT inválido",
                device=-1,
            )
        _ = frame_header(
            frame_ptr.unsafe_offset(EC_ETH_HDR_LEN), dl
        )
        var total = EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN + dl
        self.sock.send(frame_ptr, total)
        self.core.frames_sent += UInt64(1)
        var timeout = Int(self.default_timeout_us)
        if timeout_us >= 0:
            timeout = timeout_us
        if timeout <= 0:
            timeout = Int(EC_TIMEOUT_RET_US)
        var n = self.sock.recv(
            self.rx_frame.unsafe_ptr(), EC_MAX_FRAME, timeout
        )
        if n <= 0:
            self.core.frames_lost += UInt64(1)
            return (False, UInt16(0))
        var off = EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN
        if n <= off:
            return (False, UInt16(0))
        var parsed = datagram_parse(
            self.rx_frame.unsafe_ptr().as_imm(), n, off
        )
        if parsed[0] == 0:
            return (False, UInt16(0))
        var dg = parsed[1]
        if dg.index != UInt8(0) or dg.cmd != cmd:
            return (False, UInt16(0))
        self.core.working_counter = dg.working_counter
        if rdata_len > 0 and Int(dg.data_len) >= rdata_len:
            unsafe_memmove(
                dest=rdata,
                src=self.rx_frame.unsafe_ptr().unsafe_offset(
                    dg.data_offset
                ).as_imm(),
                count=rdata_len,
            )
        return (dg.working_counter > UInt16(0), dg.working_counter)

    def _call_read(
        mut self,
        cmd: UInt8,
        address: UInt32,
        rdata: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        var zeros = unsafe_stack_allocation[EC_MAX_DATAGRAM_DATA, UInt8]()
        if length > 0 and length <= EC_MAX_DATAGRAM_DATA:
            unsafe_memset(ptr=zeros, value=UInt8(0), count=length)
        var res = self.call(
            cmd,
            address,
            zeros.as_imm(),
            length,
            rdata,
            length,
            timeout_us,
        )
        return res[0]

    def _call_write(
        mut self,
        cmd: UInt8,
        address: UInt32,
        wdata: ImmPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        var dummy = Array[UInt8, 1](fill=UInt8(0))
        var res = self.call(
            cmd,
            address,
            wdata,
            length,
            dummy.unsafe_ptr(),
            0,
            timeout_us,
        )
        return res[0]

    def read_reg(
        mut self,
        adp: UInt16,
        ado: UInt16,
        dst: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """APRD: lectura de registro ESC por dirección de posición."""
        return self._call_read(
            EcCmd.aprd.code(),
            _reg_addr(adp, ado),
            dst,
            length,
            timeout_us,
        )

    def write_reg(
        mut self,
        adp: UInt16,
        ado: UInt16,
        data: ImmPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """APWR: escritura de registro ESC por dirección de posición."""
        return self._call_write(
            EcCmd.apwr.code(),
            _reg_addr(adp, ado),
            data,
            length,
            timeout_us,
        )

    def fp_read(
        mut self,
        adp: UInt16,
        ado: UInt16,
        dst: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """FPRD: lectura configurada por dirección de estación."""
        return self._call_read(
            EcCmd.fprd.code(),
            _reg_addr(adp, ado),
            dst,
            length,
            timeout_us,
        )

    def fp_write(
        mut self,
        adp: UInt16,
        ado: UInt16,
        data: ImmPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """FPWR: escritura configurada por dirección de estación."""
        return self._call_write(
            EcCmd.fpwr.code(),
            _reg_addr(adp, ado),
            data,
            length,
            timeout_us,
        )

    def broadcast_read(
        mut self,
        ado: UInt16,
        dst: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """BRD: lectura en difusión."""
        return self._call_read(
            EcCmd.brd.code(), UInt32(ado), dst, length, timeout_us
        )

    def broadcast_write(
        mut self,
        ado: UInt16,
        data: ImmPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """BWR: escritura en difusión."""
        return self._call_write(
            EcCmd.bwr.code(), UInt32(ado), data, length, timeout_us
        )

    def lrw(
        mut self,
        logical_addr: UInt32,
        buf: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """LRW: lectura/escritura lógica sobre `buf` in situ."""
        var res = self.call(
            EcCmd.lrw.code(),
            logical_addr,
            buf.as_imm(),
            length,
            buf,
            length,
            timeout_us,
        )
        return res[0]

    def lrd(
        mut self,
        logical_addr: UInt32,
        dst: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """LRD: lectura lógica."""
        return self._call_read(
            EcCmd.lrd.code(), logical_addr, dst, length, timeout_us
        )

    def lwr(
        mut self,
        logical_addr: UInt32,
        data: ImmPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """LWR: escritura lógica."""
        return self._call_write(
            EcCmd.lwr.code(), logical_addr, data, length, timeout_us
        )

    def armw(
        mut self,
        adp: UInt16,
        ado: UInt16,
        buf: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """ARMW: lectura/modificación/escritura atómica por posición."""
        var res = self.call(
            EcCmd.armw.code(),
            _reg_addr(adp, ado),
            buf.as_imm(),
            length,
            buf,
            length,
            timeout_us,
        )
        return res[0]

    def frmw(
        mut self,
        adp: UInt16,
        ado: UInt16,
        buf: MutPointer[UInt8, _],
        length: Int,
        timeout_us: Int = -1,
    ) raises HalError -> Bool:
        """FRMW: lectura/modificación/escritura atómica configurada."""
        var res = self.call(
            EcCmd.frmw.code(),
            _reg_addr(adp, ado),
            buf.as_imm(),
            length,
            buf,
            length,
            timeout_us,
        )
        return res[0]

    # ------------------------------------------------------------------
    # SII/EEPROM, Sync Managers y FMMU
    # ------------------------------------------------------------------
    def _eep_read(
        mut self, index: UInt16, word: UInt16
    ) raises HalError -> Tuple[Bool, UInt16]:
        var reg = Array[UInt8, 2](fill=UInt8(0))
        write_u16_le(reg.unsafe_ptr(), 0, word)
        if not self.write_reg(
            index, EC_REG_EEPADR, reg.unsafe_ptr(), 2
        ):
            return (False, UInt16(0))
        write_u16_le(reg.unsafe_ptr(), 0, EC_ECMD_READ)
        if not self.write_reg(
            index, EC_REG_EEPCTL, reg.unsafe_ptr(), 2
        ):
            return (False, UInt16(0))
        var deadline = _now_us() + EC_TIMEOUT_EEP_US
        while True:
            var ready = False
            if self.read_reg(
                index, EC_REG_EEPSTAT, reg.unsafe_ptr(), 2
            ):
                var st = read_u16_le(reg.unsafe_ptr().as_imm(), 0)
                ready = (st & EC_EEPSTAT_BUSY) == UInt16(0)
            if ready:
                break
            if _now_us() >= deadline:
                return (False, UInt16(0))
        if not self.read_reg(
            index, EC_REG_EEPSTAT, reg.unsafe_ptr(), 2
        ):
            return (False, UInt16(0))
        var st_final = read_u16_le(reg.unsafe_ptr().as_imm(), 0)
        if (st_final & EC_EEPSTAT_ERR) != UInt16(0):
            return (False, UInt16(0))
        if not self.read_reg(
            index, EC_REG_EEPDAT, reg.unsafe_ptr(), 2
        ):
            return (False, UInt16(0))
        return (True, read_u16_le(reg.unsafe_ptr().as_imm(), 0))

    def read_sii(
        mut self,
        index: UInt16,
        word: UInt16,
        dst: MutPointer[UInt8, _],
        words: Int,
    ) raises HalError -> Bool:
        """Lee `words` palabras del SII/EEPROM del esclavo (1..64)."""
        if words <= 0:
            return False
        for i in range(words):
            var res = self._eep_read(index, word + UInt16(i))
            if not res[0]:
                return False
            write_u16_le(dst, i * 2, res[1])
        return True

    def write_sm(
        mut self,
        index: UInt16,
        sm: Int,
        start: UInt16,
        length: UInt16,
        flags: UInt32,
    ) raises HalError -> Bool:
        """Configura y activa un Sync Manager del esclavo."""
        if sm < 0 or sm >= EC_MAX_SM:
            return False
        var base = UInt16(EC_REG_SM0 + UInt16(sm * EC_SM_LEN))
        var v = Array[UInt8, 2](fill=UInt8(0))
        write_u16_le(v.unsafe_ptr(), 0, start)
        if not self.write_reg(index, base, v.unsafe_ptr(), 2):
            return False
        write_u16_le(v.unsafe_ptr(), 0, length)
        if not self.write_reg(
            index, base + UInt16(2), v.unsafe_ptr(), 2
        ):
            return False
        var ctl = Array[UInt8, 1](fill=UInt8(0))
        ctl[0] = UInt8((flags & UInt32(0x0F)) | UInt32(1))
        if not self.write_reg(
            index, base + UInt16(4), ctl.unsafe_ptr(), 1
        ):
            return False
        var act = Array[UInt8, 1](fill=UInt8(1))
        return self.write_reg(
            index, base + UInt16(7), act.unsafe_ptr(), 1
        )

    def write_fmmu(
        mut self,
        index: UInt16,
        fmmu: Int,
        log_start: UInt32,
        length: UInt16,
        phys_start: UInt16,
        ftype: UInt8,
    ) raises HalError -> Bool:
        """Configura un FMMU del esclavo."""
        if fmmu < 0 or fmmu >= 4 or length == UInt16(0):
            return False
        var f = Array[UInt8, EC_FMMU_LEN](fill=UInt8(0))
        write_u32_le(f.unsafe_ptr(), 0, log_start)
        write_u16_le(f.unsafe_ptr(), 4, length)
        f[6] = UInt8(0)
        f[7] = UInt8(7)
        write_u16_le(f.unsafe_ptr(), 8, phys_start)
        f[10] = UInt8(0)
        f[11] = ftype
        f[12] = UInt8(1)
        var ado = UInt16(
            EC_REG_FMMU0 + UInt16(fmmu * EC_FMMU_LEN)
        )
        return self.write_reg(
            index, ado, f.unsafe_ptr(), EC_FMMU_LEN
        )

    # ------------------------------------------------------------------
    # Escaneo y configuración
    # ------------------------------------------------------------------
    def scan(mut self) raises HalError -> Int:
        """Escanea la cadena de esclavos por posición (APRD 0x0010)."""
        if not self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="maestro EtherCAT no abierto",
                device=-1,
            )
        self.core.clear()
        for i in range(EC_MAX_SLAVES):
            self.cfgs[i] = empty_slave_cfg()
        var pos = 1
        while pos <= EC_MAX_SLAVES:
            var info = Array[UInt8, 4](fill=UInt8(0))
            var addr = _reg_addr(
                UInt16(pos), EC_REG_STATION_ADDR
            )
            if not self._call_read(
                EcCmd.aprd.code(), addr, info.unsafe_ptr(), 4
            ):
                break
            var s = empty_slave()
            s.position = UInt16(pos)
            s.station_addr = read_u16_le(
                info.unsafe_ptr().as_imm(), 0
            )
            s.alias = read_u16_le(info.unsafe_ptr().as_imm(), 2)
            s.config_addr = s.station_addr
            var dl = Array[UInt8, 1](fill=UInt8(0))
            if self.read_reg(
                UInt16(pos), EC_REG_DL_STATUS, dl.unsafe_ptr(), 1
            ):
                var dlv = dl[0]
                s.dl_status = UInt16(dlv)
                var ports = UInt8(0)
                for b in range(4):
                    if (dlv & UInt8(1 << b)) != UInt8(0):
                        ports += UInt8(1)
                s.ports = ports
            var al = Array[UInt8, 6](fill=UInt8(0))
            if self.read_reg(
                UInt16(pos), EC_REG_AL_STATUS, al.unsafe_ptr(), 6
            ):
                s.al_state = al[0] & UInt8(0x0F)
                s.al_status_code = read_u16_le(
                    al.unsafe_ptr().as_imm(), 4
                )
            if not self.core.upsert_slave(s):
                break
            pos += 1
        return self.core.slave_count()

    def config_init(mut self) raises HalError -> Int:
        """Asigna direcciones, lee SII/identidad, SM y buzón de cada esclava."""
        var count = self.core.slave_count()
        if count <= 0 or not self.sock.is_open():
            return -1
        self.has_dc = False
        for i in range(count):
            var pos = UInt16(i + 1)
            var s = self.core.slaves[i].copy()
            var cfg = self.cfgs[i].copy()
            if s.station_addr == UInt16(0):
                var addr = UInt16(
                    UInt16(i + 1) + EC_NODE_OFFSET
                )
                var v = Array[UInt8, 2](fill=UInt8(0))
                write_u16_le(v.unsafe_ptr(), 0, addr)
                if self.write_reg(
                    pos, EC_REG_STATION_ADDR, v.unsafe_ptr(), 2
                ):
                    s.station_addr = addr
            s.config_addr = s.station_addr
            var sup = Array[UInt8, 2](fill=UInt8(0))
            if self.read_reg(
                pos, EC_REG_ESCSUP, sup.unsafe_ptr(), 2
            ):
                s.has_dc = (
                    read_u16_le(sup.unsafe_ptr().as_imm(), 0)
                    & UInt16(0x0004)
                ) != UInt16(0)
            if s.has_dc:
                self.has_dc = True
            var ty = Array[UInt8, 2](fill=UInt8(0))
            if self.read_reg(
                pos, EC_REG_TYPE, ty.unsafe_ptr(), 2
            ):
                var t = read_u16_le(ty.unsafe_ptr().as_imm(), 0)
                cfg.itype = t & UInt16(0x0F)
                cfg.dtype = t >> UInt16(4)
            var idb = Array[UInt8, 8](fill=UInt8(0))
            if self.read_sii(
                pos, EC_SII_MANUF, idb.unsafe_ptr(), 4
            ):
                s.vendor_id = read_u32_le(
                    idb.unsafe_ptr().as_imm(), 0
                )
                s.product_code = read_u32_le(
                    idb.unsafe_ptr().as_imm(), 4
                )
            if self.read_sii(
                pos, EC_SII_REV, idb.unsafe_ptr(), 4
            ):
                s.revision = read_u32_le(
                    idb.unsafe_ptr().as_imm(), 0
                )
                s.serial = read_u32_le(
                    idb.unsafe_ptr().as_imm(), 4
                )
            var mbxb = Array[UInt8, 6](fill=UInt8(0))
            if self.read_sii(
                pos, EC_SII_RXMBXADR, mbxb.unsafe_ptr(), 3
            ):
                cfg.mbx_wr = read_u16_le(
                    mbxb.unsafe_ptr().as_imm(), 0
                )
                cfg.mbx_rr = read_u16_le(
                    mbxb.unsafe_ptr().as_imm(), 2
                )
                cfg.mbx_proto = read_u16_le(
                    mbxb.unsafe_ptr().as_imm(), 4
                )
                s.mbx_proto = cfg.mbx_proto
            var sm = 0
            while sm < EC_MAX_SM:
                var reg = Array[UInt8, EC_SM_LEN](fill=UInt8(0))
                var ado = UInt16(
                    EC_REG_SM0 + UInt16(sm * EC_SM_LEN)
                )
                if not self.read_reg(
                    pos, ado, reg.unsafe_ptr(), EC_SM_LEN
                ):
                    break
                cfg.sm_start[sm] = read_u16_le(
                    reg.unsafe_ptr().as_imm(), 0
                )
                cfg.sm_len[sm] = read_u16_le(
                    reg.unsafe_ptr().as_imm(), 2
                )
                cfg.sm_flags[sm] = UInt32(reg[4])
                if sm == 0:
                    cfg.sm_type[sm] = UInt8(1)
                elif sm == 1:
                    cfg.sm_type[sm] = UInt8(2)
                elif sm == 2:
                    cfg.sm_type[sm] = EC_SMTYPE_OUTPUT
                elif sm == 3:
                    cfg.sm_type[sm] = EC_SMTYPE_INPUT
                else:
                    cfg.sm_type[sm] = EC_SMTYPE_UNUSED
                sm += 1
            if cfg.sm_len[0] == UInt16(0):
                cfg.sm_start[0] = cfg.mbx_wr
                cfg.sm_flags[0] = EC_DEFAULT_MBXSM0
            if cfg.sm_len[1] == UInt16(0):
                cfg.sm_start[1] = cfg.mbx_rr
                cfg.sm_flags[1] = EC_DEFAULT_MBXSM1
            cfg.mbx_wr = cfg.sm_start[0]
            cfg.mbx_rr = cfg.sm_start[1]
            cfg.mbx_wl = cfg.sm_len[0]
            cfg.mbx_rl = cfg.sm_len[1]
            if cfg.sm_type[2] == EC_SMTYPE_OUTPUT:
                s.o_bytes = UInt32(cfg.sm_len[2])
            else:
                s.o_bytes = UInt32(0)
            if cfg.sm_type[3] == EC_SMTYPE_INPUT:
                s.i_bytes = UInt32(cfg.sm_len[3])
            else:
                s.i_bytes = UInt32(0)
            s.o_offset = UInt32(0)
            s.i_offset = UInt32(0)
            self.cfgs[i] = cfg.copy()
            self.core.slaves[i] = s.copy()
        return count

    def config_map(mut self) raises HalError -> Bool:
        """Calcula IOMap, WKC esperado y programa FMMU/SM de proceso."""
        var count = self.core.slave_count()
        if count <= 0 or not self.sock.is_open():
            return False
        if not self.core.config_map():
            return False
        var size = Int(self.core.iomap_size)
        if size > 0:
            unsafe_memset(
                ptr=self.iomap.unsafe_ptr(), value=UInt8(0), count=size
            )
        var o_total = UInt32(0)
        var i_total = UInt32(0)
        for i in range(count):
            var s = self.core.slaves[i].copy()
            var cfg = self.cfgs[i].copy()
            if s.o_bytes != UInt32(0):
                if not self.write_fmmu(
                    UInt16(i + 1),
                    0,
                    s.o_offset,
                    UInt16(s.o_bytes),
                    cfg.sm_start[2],
                    EC_FMMU_WRITE,
                ):
                    return False
                if not self.write_sm(
                    UInt16(i + 1),
                    2,
                    cfg.sm_start[2],
                    UInt16(s.o_bytes),
                    cfg.sm_flags[2],
                ):
                    return False
                o_total += s.o_bytes
            if s.i_bytes != UInt32(0):
                if not self.write_fmmu(
                    UInt16(i + 1),
                    1,
                    s.i_offset,
                    UInt16(s.i_bytes),
                    cfg.sm_start[3],
                    EC_FMMU_READ,
                ):
                    return False
                if not self.write_sm(
                    UInt16(i + 1),
                    3,
                    cfg.sm_start[3],
                    UInt16(s.i_bytes),
                    cfg.sm_flags[3],
                ):
                    return False
                i_total += s.i_bytes
        self.o_bytes_total = o_total
        self.i_bytes_total = i_total
        return True

    # ------------------------------------------------------------------
    # Máquina de estados AL
    # ------------------------------------------------------------------
    def slave_read_al(
        mut self, index: Int
    ) raises HalError -> Tuple[Bool, UInt8, UInt16]:
        """Lee el estado AL del esclavo `index` (0..N-1) y lo actualiza."""
        if index < 0 or index >= self.core.slave_count():
            return (False, UInt8(0), UInt16(0))
        var al = Array[UInt8, 6](fill=UInt8(0))
        if not self.read_reg(
            UInt16(index + 1),
            EC_REG_AL_STATUS,
            al.unsafe_ptr(),
            6,
        ):
            return (False, UInt8(0), UInt16(0))
        var state = al[0] & UInt8(0x0F)
        var code = read_u16_le(al.unsafe_ptr().as_imm(), 4)
        var s = self.core.slaves[index].copy()
        s.al_state = state
        s.al_status_code = code
        self.core.slaves[index] = s.copy()
        return (True, state, code)

    def read_state(
        mut self, adp: UInt16
    ) raises HalError -> Tuple[Bool, UInt8, UInt16]:
        """Lee el estado AL de una dirección de posición."""
        var al = Array[UInt8, 6](fill=UInt8(0))
        if not self.read_reg(
            adp, EC_REG_AL_STATUS, al.unsafe_ptr(), 6
        ):
            return (False, UInt8(0), UInt16(0))
        return (
            True,
            al[0] & UInt8(0x0F),
            read_u16_le(al.unsafe_ptr().as_imm(), 4),
        )

    def write_state(
        mut self, adp: UInt16, state: UInt8
    ) raises HalError -> Bool:
        """Escribe el registro AL_CONTROL (con ACK si procede)."""
        var ctrl = Array[UInt8, 2](fill=UInt8(0))
        ctrl[0] = state
        return self.write_reg(
            adp, EC_REG_AL_CONTROL, ctrl.unsafe_ptr(), 2
        )

    def statecheck(
        mut self,
        adp: UInt16,
        req_state: UInt8,
        timeout_us: UInt32,
    ) raises HalError -> Bool:
        """Espera a que el esclavo alcance `req_state` dentro del plazo."""
        var deadline = _now_us() + UInt64(timeout_us)
        var want = req_state & UInt8(0x0F)
        while True:
            var res = self.read_state(adp)
            if res[0] and res[1] == want:
                return True
            if _now_us() >= deadline:
                return False

    def request_state(
        mut self,
        adp: UInt16,
        state: UInt8,
        timeout_us: UInt32,
    ) raises HalError -> Bool:
        """Solicita un estado AL y espera su confirmación."""
        var want = state & UInt8(0x0F)
        if not self.write_state(adp, want):
            return False
        var deadline = _now_us() + UInt64(timeout_us)
        while True:
            var res = self.read_state(adp)
            if res[0]:
                if res[1] == want:
                    return True
                if (res[1] & EC_STATE_ERROR) != UInt8(0):
                    _ = self.write_state(
                        adp, want | EC_STATE_ACK
                    )
            if _now_us() >= deadline:
                return False

    def request_all_states(
        mut self, state: UInt8, timeout_us: UInt32
    ) raises HalError -> Bool:
        """Solicita un estado AL a todos los esclavos por difusión."""
        var count = self.core.slave_count()
        if count <= 0 or not self.sock.is_open():
            return False
        var want = state & UInt8(0x0F)
        var ctrl = Array[UInt8, 2](fill=UInt8(0))
        ctrl[0] = want
        if not self.broadcast_write(
            EC_REG_AL_CONTROL, ctrl.unsafe_ptr(), 2
        ):
            return False
        var deadline = _now_us() + UInt64(timeout_us)
        while True:
            var ok = 0
            for i in range(count):
                var res = self.slave_read_al(i)
                if res[0]:
                    if res[1] == want:
                        ok += 1
                    elif (res[1] & EC_STATE_ERROR) != UInt8(0):
                        _ = self.write_state(
                            UInt16(i + 1), want | EC_STATE_ACK
                        )
            if ok == count:
                return True
            if _now_us() >= deadline:
                return False

    # ------------------------------------------------------------------
    # Ciclo de datos de proceso (PDO)
    # ------------------------------------------------------------------
    def send_processdata(mut self) raises HalError -> Bool:
        """Construye y envía la trama LRW con la imagen de proceso."""
        if (
            not self.sock.is_open()
            or not self.core.is_configured
            or self.core.iomap_size == UInt32(0)
            or self.core.iomap_size > UInt32(EC_MAX_DATAGRAM_DATA)
        ):
            return False
        var bcast = Array[UInt8, 6](fill=UInt8(0xFF))
        var frame_ptr = self.tx_frame.unsafe_ptr()
        _ = write_eth_header(
            frame_ptr, bcast.unsafe_ptr(), self.src_mac.unsafe_ptr()
        )
        var dg_cap = EC_MAX_FRAME - EC_ETH_HDR_LEN - EC_ECAT_HDR_LEN
        var dl = datagram_build(
            frame_ptr.unsafe_offset(
                EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN
            ),
            dg_cap,
            EcCmd.lrw.code(),
            UInt8(0),
            UInt32(0),
            self.iomap.unsafe_ptr().as_imm(),
            Int(self.core.iomap_size),
            False,
        )
        if dl == 0:
            return False
        _ = frame_header(
            frame_ptr.unsafe_offset(EC_ETH_HDR_LEN), dl
        )
        var total = EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN + dl
        if not self._send_frame(total):
            self.core.mark_lost()
            return False
        self.core.mark_tx()
        return True

    def _send_frame(self, total: Int) -> Bool:
        try:
            self.sock.send(self.tx_frame.unsafe_ptr(), total)
            return True
        except:
            return False

    def receive_processdata(
        mut self, timeout_us: Int
    ) raises HalError -> Tuple[Bool, UInt16]:
        """Espera la respuesta LRW, actualiza el IOMap y valida el WKC."""
        if (
            not self.sock.is_open()
            or not self.core.process_pending
        ):
            return (False, UInt16(0))
        var n = self.sock.recv(
            self.rx_frame.unsafe_ptr(), EC_MAX_FRAME, timeout_us
        )
        self.core.process_pending = False
        self.process_cycles += UInt64(1)
        if n <= 0:
            self.core.process_errors += UInt64(1)
            return (False, UInt16(0))
        var off = EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN
        if n <= off:
            self.core.process_errors += UInt64(1)
            return (False, UInt16(0))
        var parsed = datagram_parse(
            self.rx_frame.unsafe_ptr().as_imm(), n, off
        )
        if parsed[0] == 0:
            self.core.process_errors += UInt64(1)
            return (False, UInt16(0))
        var dg = parsed[1]
        if dg.cmd != EcCmd.lrw.code():
            self.core.process_errors += UInt64(1)
            return (False, UInt16(0))
        var expected = Int(self.core.iomap_size)
        if Int(dg.data_len) >= expected and expected > 0:
            unsafe_memmove(
                dest=self.iomap.unsafe_ptr(),
                src=self.rx_frame.unsafe_ptr().unsafe_offset(
                    dg.data_offset
                ).as_imm(),
                count=expected,
            )
        var ok = self.core.process_data_complete(dg.working_counter)
        return (ok, dg.working_counter)

    def send_raw(
        mut self, datagrams: ImmPointer[UInt8, _], length: Int
    ) raises HalError -> Bool:
        """Envía datagramas ya serializados como una trama EtherCAT."""
        if (
            not self.sock.is_open()
            or length <= 0
            or length > Int(EC_LEN_MASK)
        ):
            return False
        var total = EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN + length
        if total > EC_MAX_FRAME:
            return False
        var bcast = Array[UInt8, 6](fill=UInt8(0xFF))
        var frame_ptr = self.tx_frame.unsafe_ptr()
        _ = write_eth_header(
            frame_ptr, bcast.unsafe_ptr(), self.src_mac.unsafe_ptr()
        )
        _ = frame_header(
            frame_ptr.unsafe_offset(EC_ETH_HDR_LEN), length
        )
        unsafe_memmove(
            dest=self.tx_frame.unsafe_ptr().unsafe_offset(
                EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN
            ),
            src=datagrams,
            count=length,
        )
        if not self._send_frame(total):
            self.core.frames_lost += UInt64(1)
            return False
        self.core.frames_sent += UInt64(1)
        return True

    def recv_raw(
        mut self,
        dst: MutPointer[UInt8, _],
        cap: Int,
        timeout_us: Int,
    ) raises HalError -> Int:
        """Recibe una trama cruda y devuelve los datagramas (sin cabeceras)."""
        if not self.sock.is_open() or cap <= 0:
            return 0
        var n = self.sock.recv(
            self.rx_frame.unsafe_ptr(), EC_MAX_FRAME, timeout_us
        )
        if n <= 0:
            return 0
        var off = EC_ETH_HDR_LEN + EC_ECAT_HDR_LEN
        if n <= off:
            return 0
        var dgr_len = n - off
        if dgr_len > cap:
            dgr_len = cap
        if dgr_len > 0:
            unsafe_memmove(
                dest=dst,
                src=self.rx_frame.unsafe_ptr().unsafe_offset(off).as_imm(),
                count=dgr_len,
            )
        return dgr_len

    # ------------------------------------------------------------------
    # Diagnóstico
    # ------------------------------------------------------------------
    def slave_count(self) -> Int:
        """Número de esclavos detectados."""
        return self.core.slave_count()

    def slave(self, index: Int) -> Tuple[Bool, EcSlave]:
        """Copia del esclavo por orden de tabla."""
        return self.core.slave(index)

    def find_by_position(
        self, position: UInt16
    ) -> Tuple[Bool, EcSlave]:
        """Busca un esclavo por su posición en la cadena."""
        return self.core.find_by_position(position)

    def iomap_size(self) -> Int:
        """Tamaño de la imagen de proceso en bytes."""
        return Int(self.core.iomap_size)

    def iomap_copy(self, dst: MutPointer[UInt8, _], cap: Int) -> Int:
        """Copia la imagen de proceso completa a `dst`."""
        if cap <= 0:
            return 0
        var size = Int(self.core.iomap_size)
        if size > cap:
            size = cap
        if size > 0:
            unsafe_memmove(
                dest=dst,
                src=self.iomap.unsafe_ptr().as_imm(),
                count=size,
            )
        return size

    def iomap_write(
        mut self, src: ImmPointer[UInt8, _], length: Int
    ) -> Int:
        """Copia `length` bytes (salidas) al inicio del IOMap."""
        if length <= 0:
            return 0
        var size = Int(self.core.iomap_size)
        var n = length
        if n > size:
            n = size
        if n > 0:
            unsafe_memmove(
                dest=self.iomap.unsafe_ptr(), src=src, count=n
            )
        return n

    def working_counter(self) -> UInt16:
        """Último working counter observado."""
        return self.core.working_counter

    def expected_wkc(self) -> UInt16:
        """Working counter esperado según el mapa de proceso."""
        return self.core.expected_wkc

    def frames_sent(self) -> UInt64:
        """Tramas enviadas."""
        return self.core.frames_sent

    def frames_lost(self) -> UInt64:
        """Tramas perdidas por timeout o error de envío."""
        return self.core.frames_lost

    def process_errors(self) -> UInt64:
        """Errores del ciclo de proceso."""
        return self.core.process_errors

    def dc_time(self) -> UInt64:
        """Última lectura del reloj DC (ns)."""
        return self.core.get_dc_time()

    def set_dc_time(mut self, value: UInt64):
        """Guarda la última lectura del reloj DC (ns)."""
        self.core.set_dc_time(value)

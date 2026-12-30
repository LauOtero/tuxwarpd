"""Esclavo EtherTux: estado ESM, envío/recepción y filtro de destino.

El esclavo comparte el datapath L2 con el maestro (`tux_framework.net.raw_l2`) y
acepta difusión o unicast dirigido a su MAC local/LAA. No mantiene vista del
planificador TDMA: se sincroniza con el maestro por Discovery/Sync.
"""

from std.collections import Array
from std.memory import ImmPointer, MutPointer

from contracts.errors import HalError, HalErrorKind
from tux_framework.net.raw_l2 import (
    RawL2Socket,
    interface_mac,
    link_bps as l2_link_bps,
)

from tuxwarpd.core.clock import timestamp_ns
from tuxwarpd.protocols.ethertux.aalid import mac_for_id
from tuxwarpd.protocols.ethertux.esm import EtEsm
from tuxwarpd.protocols.ethertux.frame import pdu_build, pdu_parse
from tuxwarpd.protocols.ethertux.frame import write_eth_header
from tuxwarpd.protocols.ethertux.types import (
    ET_ETHERTYPE,
    ET_ETH_HDR_SIZE,
    ET_FLAG_DISCOVERY,
    ET_FLAG_EXPRESS,
    ET_FLAG_FEC,
    ET_FLAG_PREEMPTABLE,
    ET_HEADER_SIZE,
    ET_LOCAL_ID_NONE,
    ET_MAX_FLOWS,
    ET_MAX_FRAME,
    ET_MAX_PAYLOAD,
    ET_PRIORITIES,
    EtHeader,
    EtState,
    EtType,
    empty_et_header,
    empty_mac,
)


@fieldwise_init
struct EtSlaveStats(Copyable, Movable, ImplicitlyCopyable):
    """Contadores del esclavo EtherTux."""

    var frames_tx: UInt64
    var frames_rx: UInt64
    var bytes_tx: UInt64
    var bytes_rx: UInt64
    var dropped: UInt64
    var frame_errors: UInt64


def empty_slave_stats() -> EtSlaveStats:
    """Estadísticas del esclavo a cero."""
    return EtSlaveStats(
        frames_tx=UInt64(0),
        frames_rx=UInt64(0),
        bytes_tx=UInt64(0),
        bytes_rx=UInt64(0),
        dropped=UInt64(0),
        frame_errors=UInt64(0),
    )


struct EtSlave(Movable):
    """Nodo esclavo EtherTux sobre Ethernet comercial."""

    var sock: RawL2Socket
    var esm: EtEsm
    var stats: EtSlaveStats
    var src_mac: Array[UInt8, 6]
    var local_id: UInt16
    var link_bps: UInt64
    var cycle_ns: UInt64
    var seq: Array[UInt32, ET_MAX_FLOWS + 1]
    var tx_frame: Array[UInt8, ET_MAX_FRAME]
    var rx_frame: Array[UInt8, ET_MAX_FRAME]

    def __init__(
        out self,
        link_bps: UInt64 = 1_000_000_000,
        cycle_ns: UInt64 = 1_000_000,
    ):
        self.sock = RawL2Socket()
        self.esm = EtEsm.create()
        self.stats = empty_slave_stats()
        self.src_mac = empty_mac()
        self.local_id = ET_LOCAL_ID_NONE
        self.link_bps = (
            link_bps if link_bps != UInt64(0) else UInt64(1_000_000_000)
        )
        self.cycle_ns = (
            cycle_ns if cycle_ns != UInt64(0) else UInt64(1_000_000)
        )
        self.seq = Array[UInt32, ET_MAX_FLOWS + 1](fill=UInt32(0))
        self.tx_frame = Array[UInt8, ET_MAX_FRAME](fill=UInt8(0))
        self.rx_frame = Array[UInt8, ET_MAX_FRAME](fill=UInt8(0))

    def is_open(self) -> Bool:
        """True si el puerto L2 está abierto."""
        return self.sock.is_open()

    def open(
        mut self,
        ifname: String,
        link_bps: UInt64 = 0,
        cycle_ns: UInt64 = 0,
        promiscuous: Bool = True,
    ) raises HalError:
        """Abre `ifname` como esclavo EtherTux (EtherType 0x88B5)."""
        if self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="esclavo EtherTux ya está abierto",
                device=-1,
            )
        self.sock.open(ifname, ET_ETHERTYPE, promiscuous)
        if not interface_mac(ifname, self.src_mac.unsafe_ptr()):
            self.sock.close()
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="no se pudo leer la MAC de " + ifname,
                device=-1,
            )
        var bps = l2_link_bps(ifname)
        if link_bps != UInt64(0):
            bps = link_bps
        if bps != UInt64(0):
            self.link_bps = bps
        if cycle_ns != UInt64(0):
            self.cycle_ns = cycle_ns
        if self.local_id != ET_LOCAL_ID_NONE:
            _ = mac_for_id(self.local_id, self.src_mac.unsafe_ptr())

    def close(mut self):
        """Cierra el puerto L2."""
        self.sock.close()

    def set_local_id(mut self, id: UInt16):
        """Fija el ID local del esclavo y deriva su MAC LAA."""
        self.local_id = id
        if id != ET_LOCAL_ID_NONE:
            _ = mac_for_id(id, self.src_mac.unsafe_ptr())

    def get_local_id(self) -> UInt16:
        """ID local del esclavo (`ET_LOCAL_ID_NONE` si no hay)."""
        return self.local_id

    def state(self) -> EtState:
        """Estado ET-ESM actual del esclavo."""
        return self.esm.current()

    def set_state(mut self, target: EtState) raises HalError:
        """Solicita una transición ET-ESM validada."""
        self.esm.request(target)

    def stats_snapshot(self) -> EtSlaveStats:
        """Copia de los contadores del esclavo."""
        return self.stats.copy()

    def reset_stats(mut self):
        """Pone a cero los contadores del esclavo."""
        self.stats = empty_slave_stats()

    def _build_and_send(
        mut self,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        payload: ImmPointer[UInt8, _],
        len: Int,
        paced: Bool,
        deadline_ns: UInt64,
    ) raises HalError:
        if not self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="esclavo EtherTux no abierto",
                device=-1,
            )
        if len < 0 or len > ET_MAX_PAYLOAD:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="trama EtherTux inválida",
                device=-1,
            )
        if priority >= UInt8(ET_PRIORITIES):
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="prioridad EtherTux inválida",
                device=-1,
            )
        var h = empty_et_header()
        h.type = pdu_type.code()
        h.priority = priority
        h.state = self.esm.current().code()
        h.flow_id = flow_id
        var idx = Int(flow_id)
        if idx < ET_MAX_FLOWS + 1:
            self.seq[idx] += UInt32(1)
            h.seq_num = self.seq[idx]
        h.tx_timestamp = timestamp_ns()
        h.wkc = UInt16(0)
        h.flow_count = UInt8(1)
        if priority == UInt8(0):
            h.flags = h.flags | ET_FLAG_EXPRESS
        else:
            h.flags = h.flags | ET_FLAG_PREEMPTABLE
        if pdu_type == EtType.fec:
            h.flags = h.flags | ET_FLAG_FEC
        if pdu_type == EtType.discovery:
            h.flags = h.flags | ET_FLAG_DISCOVERY
        var bcast = Array[UInt8, 6](fill=UInt8(0xFF))
        var frame_ptr = self.tx_frame.unsafe_ptr()
        _ = write_eth_header(
            frame_ptr, bcast.unsafe_ptr(), self.src_mac.unsafe_ptr()
        )
        var body = pdu_build(
            frame_ptr.unsafe_offset(ET_ETH_HDR_SIZE),
            ET_MAX_FRAME - ET_ETH_HDR_SIZE,
            h,
            payload,
            len,
        )
        if body == 0:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="PDU EtherTux inválida",
                device=-1,
            )
        var total = ET_ETH_HDR_SIZE + body
        if paced:
            self.sock.send_at(frame_ptr, total, deadline_ns)
        else:
            self.sock.send(frame_ptr, total)
        self.stats.frames_tx += UInt64(1)
        self.stats.bytes_tx += UInt64(len)

    def send(
        mut self,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        payload: ImmPointer[UInt8, _],
        len: Int,
    ) raises HalError:
        """Envía una PDU en difusión."""
        self._build_and_send(
            priority, pdu_type, flow_id, payload, len, False, UInt64(0)
        )

    def send_at(
        mut self,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        payload: ImmPointer[UInt8, _],
        len: Int,
        deadline_ns: UInt64,
    ) raises HalError:
        """Envía con pacing `SO_TXTIME` si el backend lo permite."""
        self._build_and_send(
            priority, pdu_type, flow_id, payload, len, True, deadline_ns
        )

    def recv(
        mut self,
        dst: MutPointer[UInt8, _],
        cap: Int,
        timeout_us: Int,
    ) raises HalError -> Tuple[Bool, EtHeader, Int]:
        """Recibe una PDU dirigida al esclavo o en difusión."""
        if not self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="esclavo EtherTux no abierto",
                device=-1,
            )
        if cap < 0:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="capacidad de recepción inválida",
                device=-1,
            )
        var n = self.sock.recv(
            self.rx_frame.unsafe_ptr(), ET_MAX_FRAME, timeout_us
        )
        if n <= 0:
            return (False, empty_et_header(), 0)
        if n < ET_ETH_HDR_SIZE + ET_HEADER_SIZE:
            self.stats.frame_errors += UInt64(1)
            return (False, empty_et_header(), 0)
        if (
            self.rx_frame[12] != UInt8(0x88)
            or self.rx_frame[13] != UInt8(0xB5)
        ):
            self.stats.frame_errors += UInt64(1)
            return (False, empty_et_header(), 0)
        var is_broadcast = True
        for i in range(6):
            if self.rx_frame[i] != UInt8(0xFF):
                is_broadcast = False
                break
        var is_for_me = is_broadcast
        if not is_for_me:
            is_for_me = True
            for i in range(6):
                if self.rx_frame[i] != self.src_mac[i]:
                    is_for_me = False
                    break
        if not is_for_me:
            self.stats.dropped += UInt64(1)
            return (False, empty_et_header(), 0)
        var parsed_ok = True
        var h = empty_et_header()
        var payload_offset = 0
        var pl_len = 0
        try:
            var parsed = pdu_parse(
                self.rx_frame.unsafe_ptr().unsafe_offset(
                    ET_ETH_HDR_SIZE
                ).as_imm(),
                n - ET_ETH_HDR_SIZE,
            )
            h = parsed.header
            payload_offset = parsed.payload_offset
            pl_len = parsed.payload_len
        except:
            parsed_ok = False
        if not parsed_ok or pl_len > cap:
            self.stats.frame_errors += UInt64(1)
            return (False, empty_et_header(), 0)
        for i in range(pl_len):
            dst.unsafe_store(
                i,
                self.rx_frame[ET_ETH_HDR_SIZE + payload_offset + i],
            )
        self.stats.frames_rx += UInt64(1)
        self.stats.bytes_rx += UInt64(pl_len)
        return (True, h, pl_len)

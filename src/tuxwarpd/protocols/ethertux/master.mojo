"""Maestro EtherTux: ciclo de vida, envío/recepción, nodos y estadísticas.

Camino de envío: filtro ET-ESM -> admisión QoS (con LAPM) -> ventana TDMA
(planificador opcional) -> cabecera + PDU con CRC-32C -> socket L2 crudo
(`tux_framework.net.raw_l2`) con pacing `SO_TXTIME` opcional -> duplicación FRM
P0/P1. Todo el estado es fijo (sin asignación dinámica en el camino caliente).
"""   

from std.collections import Array
from std.memory import ImmPointer, MutPointer, unsafe_memmove

from contracts.errors import HalError, HalErrorKind
from tux_framework.crc.hw import CrcPlan
from tux_framework.net.raw_l2 import (
    RawL2Socket,
    interface_mac,
    link_bps as l2_link_bps,
)

from tuxwarpd.core.clock import timestamp_ns
from tuxwarpd.hardware.hwaccel import hardware_crc_plan
from tuxwarpd.protocols.ethertux.aalid import (
    AalidAdmission,
    AalidConfig,
    EtAalid,
    candidate,
    id_from_mac,
    mac_for_id,
)
from tuxwarpd.protocols.ethertux.esm import (
    EtEsm,
    allows_traffic,
)
from tuxwarpd.protocols.ethertux.fec import encode as fec_encode, mode_dims
from tuxwarpd.protocols.ethertux.frame import (
    pdu_build_plan,
    pdu_parse_plan,
    write_eth_header,
)
from tuxwarpd.protocols.ethertux.frm import (
    EtFrm,
    alternate_flow,
    should_duplicate,
)
from tuxwarpd.protocols.ethertux.mbx import (
    EtMailbox,
    MbxConfig,
    build_data,
    parse_ack,
)
from tuxwarpd.protocols.ethertux.qos import (
    Qos,
    QosAdmission,
    QosConfig,
)
from tuxwarpd.protocols.ethertux.sched import EtScheduler
from tuxwarpd.protocols.ethertux.sync import (
    EtSync,
    SyncConfig,
    parse_report,
)
from tuxwarpd.protocols.ethertux.topology import (
    EtTopology,
    TopologyConfig,
)
from tuxwarpd.protocols.ethertux.types import (
    ET_ETHERTYPE,
    ET_ETH_HDR_SIZE,
    ET_FLAG_DISCOVERY,
    ET_FLAG_EXPRESS,
    ET_FLAG_FEC,
    ET_FLAG_FRM,
    ET_FLAG_PREEMPTABLE,
    ET_HEADER_SIZE,
    ET_LOCAL_ID_NONE,
    ET_MAX_FLOWS,
    ET_MAX_FRAME,
    ET_MAX_NODES,
    ET_MAX_PAYLOAD,
    ET_PRIORITIES,
    EtFecMode,
    EtHeader,
    EtState,
    EtSyncStatus,
    EtType,
    empty_et_header,
    empty_mac,
    et_priority_from_code,
)

comptime ET_NODE_HASH_SLOTS: Int = 256
comptime ET_NODE_HASH_PROBES: Int = 8
comptime ET_FEC_MAX_PARITY_BLOCKS: Int = 8


@fieldwise_init
struct EtPeer(Copyable, Movable):
    """Nodo EtherTux observado por el maestro (MAC, latido y RTT)."""

    var id: UInt16
    var mac: Array[UInt8, 6]
    var last_seen_ns: UInt64
    var clock_offset_ns: Int
    var rtt_ns: UInt32
    var missed_cycles: UInt32
    var lost: Bool


def empty_peer() -> EtPeer:
    """Nodo EtherTux vacío."""
    return EtPeer(
        id=UInt16(0),
        mac=empty_mac(),
        last_seen_ns=UInt64(0),
        clock_offset_ns=0,
        rtt_ns=UInt32(0),
        missed_cycles=UInt32(0),
        lost=False,
    )


@fieldwise_init
struct EtMasterStats(Copyable, Movable, ImplicitlyCopyable):
    """Contadores del maestro EtherTux."""

    var frames_tx: UInt64
    var frames_rx: UInt64
    var bytes_tx: UInt64
    var bytes_rx: UInt64
    var dropped: UInt64
    var backpressure: UInt64
    var fec_blocks: UInt64
    var frame_errors: UInt64
    var duplicates_tx: UInt64
    var wkc_mismatches: UInt64
    var sync_out_of_sync: UInt64
    var mbx_retries: UInt64
    var local_id_dropped: UInt64


def empty_master_stats() -> EtMasterStats:
    """Estadísticas del maestro a cero."""
    return EtMasterStats(
        frames_tx=UInt64(0),
        frames_rx=UInt64(0),
        bytes_tx=UInt64(0),
        bytes_rx=UInt64(0),
        dropped=UInt64(0),
        backpressure=UInt64(0),
        fec_blocks=UInt64(0),
        frame_errors=UInt64(0),
        duplicates_tx=UInt64(0),
        wkc_mismatches=UInt64(0),
        sync_out_of_sync=UInt64(0),
        mbx_retries=UInt64(0),
        local_id_dropped=UInt64(0),
    )


struct EtMaster(Movable):
    """Maestro EtherTux sobre Ethernet comercial (EtherType 0x88B5)."""

    var sock: RawL2Socket
    var qos: Qos
    var esm: EtEsm
    var sched: EtScheduler
    var topo: EtTopology
    var sync_mon: EtSync
    var mbx: EtMailbox
    var frm: EtFrm
    var aalid: EtAalid
    var stats: EtMasterStats
    var peers: Array[EtPeer, ET_MAX_NODES]
    var node_hash: Array[UInt8, ET_NODE_HASH_SLOTS]
    var peer_count: Int
    var seq: Array[UInt32, ET_MAX_FLOWS + 1]
    var src_mac: Array[UInt8, 6]
    var local_id: UInt16
    var link_bps: UInt64
    var cycle_ns: UInt64
    var fec_mode: EtFecMode
    var block_seq: UInt32
    var last_wkc: UInt16
    var has_sched: Bool
    var has_esm: Bool
    var has_topo: Bool
    var has_sync: Bool
    var has_mbx: Bool
    var has_frm: Bool
    var has_aalid: Bool
    var tx_frame: Array[UInt8, ET_MAX_FRAME]
    var rx_frame: Array[UInt8, ET_MAX_FRAME]
    var aux: Array[UInt8, ET_MAX_PAYLOAD]
    var fec_parity: Array[
        UInt8, ET_MAX_PAYLOAD * ET_FEC_MAX_PARITY_BLOCKS
    ]
    var crc_plan: CrcPlan

    def __init__(
        out self,
        link_bps: UInt64 = 1_000_000_000,
        cycle_ns: UInt64 = 1_000_000,
    ):
        self.sock = RawL2Socket()
        self.qos = Qos.create_default(link_bps)
        self.esm = EtEsm.create()
        self.sched = EtScheduler(cycle_ns, link_bps)
        self.topo = EtTopology()
        self.sync_mon = EtSync()
        self.mbx = EtMailbox()
        self.frm = EtFrm()
        self.aalid = EtAalid()
        self.stats = empty_master_stats()
        self.peers = Array[EtPeer, ET_MAX_NODES](fill=empty_peer())
        self.node_hash = Array[UInt8, ET_NODE_HASH_SLOTS](
            fill=UInt8(0)
        )
        self.peer_count = 0
        self.seq = Array[UInt32, ET_MAX_FLOWS + 1](fill=UInt32(0))
        self.src_mac = empty_mac()
        self.local_id = ET_LOCAL_ID_NONE
        self.link_bps = (
            link_bps if link_bps != UInt64(0) else UInt64(1_000_000_000)
        )
        self.cycle_ns = (
            cycle_ns if cycle_ns != UInt64(0) else UInt64(1_000_000)
        )
        self.fec_mode = EtFecMode.off
        self.block_seq = UInt32(0)
        self.last_wkc = UInt16(0)
        self.has_sched = False
        self.has_esm = False
        self.has_topo = False
        self.has_sync = False
        self.has_mbx = False
        self.has_frm = False
        self.has_aalid = False
        self.tx_frame = Array[UInt8, ET_MAX_FRAME](fill=UInt8(0))
        self.rx_frame = Array[UInt8, ET_MAX_FRAME](fill=UInt8(0))
        self.aux = Array[UInt8, ET_MAX_PAYLOAD](fill=UInt8(0))
        self.fec_parity = Array[
            UInt8, ET_MAX_PAYLOAD * ET_FEC_MAX_PARITY_BLOCKS
        ](fill=UInt8(0))
        self.crc_plan = hardware_crc_plan()

    # ------------------------------------------------------------------
    # Ciclo de vida
    # ------------------------------------------------------------------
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
        """Abre `ifname` como EtherTux (EtherType 0x88B5)."""
        if self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="maestro EtherTux ya está abierto",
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
        if link_bps != UInt64(0):
            self.link_bps = link_bps
        if cycle_ns != UInt64(0):
            self.cycle_ns = cycle_ns
        self.sched = EtScheduler(self.cycle_ns, self.link_bps)
        if self.local_id != ET_LOCAL_ID_NONE:
            _ = mac_for_id(self.local_id, self.src_mac.unsafe_ptr())

    def open_auto(mut self, ifname: String) raises HalError:
        """Abre detectando la velocidad del enlace (1 Gbps si no se puede)."""
        var bps = l2_link_bps(ifname)
        if bps == UInt64(0):
            bps = UInt64(1_000_000_000)
        self.open(ifname, bps, UInt64(0), True)

    def close(mut self):
        """Cierra el puerto L2."""
        self.sock.close()

    # ------------------------------------------------------------------
    # Configuración de módulos
    # ------------------------------------------------------------------
    def set_qos(mut self, cfg: QosConfig):
        """Aplica la configuración QoS."""
        self.qos.configure(cfg)

    def set_fec(mut self, mode: EtFecMode):
        """Selecciona el modo FEC (off/light/robust)."""
        self.fec_mode = mode

    def set_link_bps(mut self, link_bps: UInt64):
        """Actualiza la tasa del enlace para el presupuesto TDMA."""
        if link_bps == UInt64(0):
            return
        self.link_bps = link_bps
        self.sched.set_link_bps(link_bps)

    def enable_esm(mut self):
        """Activa la aplicación del filtro ET-ESM al tráfico."""
        self.has_esm = True

    def set_state(mut self, target: EtState) raises HalError:
        """Solicita una transición ET-ESM."""
        self.esm.request(target)

    def enable_scheduler(mut self):
        """Activa el control de ventana TDMA en el envío."""
        self.has_sched = True

    def set_scheduler_windows(
        mut self,
        control_ns: UInt64,
        deterministic_ns: UInt64,
        rate_ns: UInt64,
        best_effort_ns: UInt64,
    ) raises HalError:
        """Configura las cuatro ventanas del superframe."""
        self.sched.set_windows(
            control_ns, deterministic_ns, rate_ns, best_effort_ns
        )

    def add_slot(
        mut self,
        priority: UInt8,
        node: UInt16,
        frame_bytes: UInt16,
        offset_ns: UInt32,
    ) -> Bool:
        """Añade una ranura al superframe TDMA."""
        return self.sched.add_slot(priority, node, frame_bytes, offset_ns)

    def enable_topology(mut self, cfg: TopologyConfig):
        """Activa el registro de nodos y la verificación ET-WKC."""
        self.topo.configure(cfg)
        self.has_topo = True

    def enable_sync(mut self, cfg: SyncConfig):
        """Activa el monitor ET-Sync de informes de desviación."""
        self.sync_mon.configure(cfg)
        self.has_sync = True

    def enable_mbx(mut self, cfg: MbxConfig):
        """Activa el mailbox ET-MBX."""
        self.mbx.configure(cfg)
        self.has_mbx = True

    def enable_frm(mut self):
        """Activa la redundancia lógica de flujo (FRM)."""
        self.has_frm = True

    def enable_local_ids(mut self, cfg: AalidConfig):
        """Activa la autoridad de admisión de IDs locales (AALID)."""
        self.aalid.configure(cfg)
        self.has_aalid = True

    def set_local_id(mut self, id: UInt16):
        """Fija el ID local del maestro y deriva su MAC LAA."""
        self.local_id = id
        if id != ET_LOCAL_ID_NONE:
            _ = mac_for_id(id, self.src_mac.unsafe_ptr())

    def get_local_id(self) -> UInt16:
        """ID local del maestro (`ET_LOCAL_ID_NONE` si no hay)."""
        return self.local_id

    def last_wkc_seen(self) -> UInt16:
        """ET-WKC de la última trama recibida."""
        return self.last_wkc

    def stats_snapshot(self) -> EtMasterStats:
        """Copia de los contadores del maestro."""
        return self.stats.copy()

    def reset_stats(mut self):
        """Pone a cero los contadores del maestro."""
        self.stats = empty_master_stats()

    # ------------------------------------------------------------------
    # Envío
    # ------------------------------------------------------------------
    def _fill_header(
        mut self,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        state: EtState,
        now: UInt64,
        flow_count: UInt8,
        block_id: UInt16,
    ) -> EtHeader:
        var h = empty_et_header()
        h.type = pdu_type.code()
        h.priority = self.qos.effective_priority(priority)
        h.state = state.code()
        h.flow_id = flow_id
        var idx = Int(flow_id)
        if idx < ET_MAX_FLOWS + 1:
            self.seq[idx] += UInt32(1)
            h.seq_num = self.seq[idx]
        h.tx_timestamp = now
        h.wkc = UInt16(0)
        h.block_id = block_id
        h.flow_count = flow_count
        if priority == UInt8(0):
            h.flags = h.flags | ET_FLAG_EXPRESS
        else:
            h.flags = h.flags | ET_FLAG_PREEMPTABLE
        if pdu_type == EtType.fec:
            h.flags = h.flags | ET_FLAG_FEC
        if pdu_type == EtType.discovery:
            h.flags = h.flags | ET_FLAG_DISCOVERY
        return h

    def _transmit_pdu(
        mut self,
        dest_id: UInt16,
        h: EtHeader,
        payload: ImmPointer[UInt8, _],
        len: Int,
        paced: Bool,
        deadline_ns: UInt64,
    ) raises HalError:
        var dst_mac = Array[UInt8, 6](fill=UInt8(0xFF))
        if dest_id != ET_LOCAL_ID_NONE:
            _ = mac_for_id(dest_id, dst_mac.unsafe_ptr())
        var frame_ptr = self.tx_frame.unsafe_ptr()
        _ = write_eth_header(
            frame_ptr, dst_mac.unsafe_ptr(), self.src_mac.unsafe_ptr()
        )
        var body = pdu_build_plan(
            frame_ptr.unsafe_offset(ET_ETH_HDR_SIZE),
            ET_MAX_FRAME - ET_ETH_HDR_SIZE,
            h,
            payload,
            len,
            self.crc_plan,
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

    def _send_frame_ex(
        mut self,
        dest_id: UInt16,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        payload: ImmPointer[UInt8, _],
        len: Int,
        flow_count: UInt8,
        paced: Bool,
        deadline_ns: UInt64,
        block_id: UInt16,
    ) raises HalError -> QosAdmission:
        if not self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="maestro EtherTux no abierto",
                device=-1,
            )
        if len < 0 or len > ET_MAX_PAYLOAD or flow_count == UInt8(0):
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
        var state = EtState.op
        if self.has_esm:
            state = self.esm.current()
        if not allows_traffic(
            state, pdu_type, et_priority_from_code(priority)
        ):
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="tráfico no permitido por ET-ESM",
                device=-1,
            )
        var now = timestamp_ns()
        var wire = ET_ETH_HDR_SIZE + ET_HEADER_SIZE + len
        var admission = self.qos.admit(priority, wire, now)
        if admission != QosAdmission.admitted:
            if admission == QosAdmission.dropped:
                self.stats.dropped += UInt64(1)
            else:
                self.stats.backpressure += UInt64(1)
            return admission
        if self.has_sched and not self.sched.can_transmit(priority, now):
            self.stats.backpressure += UInt64(1)
            return QosAdmission.backpressure
        var h = self._fill_header(
            priority, pdu_type, flow_id, state, now, flow_count, block_id
        )
        self._transmit_pdu(dest_id, h, payload, len, paced, deadline_ns)
        if (
            self.has_frm
            and flow_count == UInt8(1)
            and should_duplicate(et_priority_from_code(priority))
        ):
            var dup = h
            dup.flow_id = alternate_flow(flow_id)
            dup.flags = h.flags | ET_FLAG_FRM
            self._transmit_pdu(
                dest_id, dup, payload, len, paced, deadline_ns
            )
            self.stats.duplicates_tx += UInt64(1)
            self.frm.note_tx(True)
        return QosAdmission.admitted

    def send(
        mut self,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        payload: ImmPointer[UInt8, _],
        len: Int,
    ) raises HalError -> QosAdmission:
        """Envía una PDU en difusión (aplica ESM, QoS y ventana TDMA)."""
        return self._send_frame_ex(
            ET_LOCAL_ID_NONE,
            priority,
            pdu_type,
            flow_id,
            payload,
            len,
            UInt8(1),
            False,
            UInt64(0),
            UInt16(0),
        )

    def send_to(
        mut self,
        dest_id: UInt16,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        payload: ImmPointer[UInt8, _],
        len: Int,
    ) raises HalError -> QosAdmission:
        """Envía a un destino unicast por ID local (o difusión si NONE)."""
        return self._send_frame_ex(
            dest_id,
            priority,
            pdu_type,
            flow_id,
            payload,
            len,
            UInt8(1),
            False,
            UInt64(0),
            UInt16(0),
        )

    def send_at(
        mut self,
        priority: UInt8,
        pdu_type: EtType,
        flow_id: UInt8,
        payload: ImmPointer[UInt8, _],
        len: Int,
        deadline_ns: UInt64,
    ) raises HalError -> QosAdmission:
        """Envía con pacing `SO_TXTIME` si el backend lo permite."""
        return self._send_frame_ex(
            ET_LOCAL_ID_NONE,
            priority,
            pdu_type,
            flow_id,
            payload,
            len,
            UInt8(1),
            True,
            deadline_ns,
            UInt16(0),
        )

    def send_aggregated(
        mut self,
        priority: UInt8,
        flow_id: UInt8,
        flow_ids: ImmPointer[UInt8, _],
        offsets: ImmPointer[UInt32, _],
        lengths: ImmPointer[UInt16, _],
        data: ImmPointer[UInt8, _],
        count: Int,
    ) raises HalError -> QosAdmission:
        """Agrega `count` flujos en una sola PDU (`FlowCount > 1`)."""
        if count < 2 or count > 255:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="FlowAgg requiere 2..255 flujos",
                device=-1,
            )
        var pos = 0
        for i in range(count):
            var l = Int(lengths.unsafe_load(i))
            var off = Int(offsets.unsafe_load(i))
            var written = build_entry(
                self.aux.unsafe_ptr().unsafe_offset(pos),
                flow_ids.unsafe_load(i),
                data.unsafe_offset(off),
                l,
            )
            if written == 0 or pos + written > ET_MAX_PAYLOAD:
                raise HalError(
                    kind=HalErrorKind.invalid_argument,
                    detail="carga FlowAgg excede ET_MAX_PAYLOAD",
                    device=-1,
                )
            pos += written
        return self._send_frame_ex(
            ET_LOCAL_ID_NONE,
            priority,
            EtType.data,
            flow_id,
            self.aux.unsafe_ptr(),
            pos,
            UInt8(count),
            False,
            UInt64(0),
            UInt16(0),
        )

    def begin_mailbox(
        mut self, channel: UInt8, total_bytes: UInt32, firmware: Bool
    ) -> Bool:
        """Inicia una transferencia ET-MBX en un canal lógico."""
        if not self.has_mbx:
            return False
        return self.mbx.begin(channel, total_bytes, firmware)

    def send_mailbox(
        mut self,
        channel: UInt8,
        data: ImmPointer[UInt8, _],
        length: Int,
        p4_occupancy: UInt64,
    ) raises HalError -> QosAdmission:
        """Envía el siguiente segmento de ET-MBX (P4 o P5 por ocupación)."""
        if not self.has_mbx:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="ET-MBX no habilitado",
                device=-1,
            )
        if length <= 0:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="datos de mailbox vacíos",
                device=-1,
            )
        var seg = self.mbx.next_segment(channel)
        if not seg[0]:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="canal de mailbox sin transferencia activa",
                device=-1,
            )
        var info = seg[1]
        var off = Int(info.offset)
        var seg_len = Int(info.length)
        if off >= length:
            seg_len = 0
        elif off + seg_len > length:
            seg_len = length - off
        var plen = build_data(
            channel,
            info.seq,
            info.index,
            info.total_segments,
            info.firmware,
            data.unsafe_offset(off),
            seg_len,
            self.aux.unsafe_ptr(),
            ET_MAX_PAYLOAD,
        )
        if plen == 0:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="MailboxData no cabe en la trama",
                device=-1,
            )
        var priority = self.mbx.effective_priority(p4_occupancy)
        return self._send_frame_ex(
            ET_LOCAL_ID_NONE,
            priority,
            EtType.mailbox_data,
            UInt8(255),
            self.aux.unsafe_ptr(),
            plen,
            UInt8(1),
            False,
            UInt64(0),
            UInt16(0),
        )

    def send_fec_block(
        mut self,
        priority: UInt8,
        flow_id: UInt8,
        data: ImmPointer[UInt8, _],
        block_len: Int,
    ) raises HalError -> Bool:
        """Envía un bloque FEC completo (`k` datos + `n-k` paridad)."""
        if self.fec_mode == EtFecMode.off:
            raise HalError(
                kind=HalErrorKind.not_supported,
                detail="FEC desactivado en el maestro",
                device=-1,
            )
        var dims = mode_dims(self.fec_mode)
        var k = dims[0]
        var n = dims[1]
        if block_len <= 0 or block_len > ET_MAX_PAYLOAD:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="tamaño de bloque FEC inválido",
                device=-1,
            )
        var parity_blocks = n - k
        if (
            parity_blocks * block_len
            > ET_MAX_PAYLOAD * ET_FEC_MAX_PARITY_BLOCKS
        ):
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="paridad FEC excede el búfer fijo",
                device=-1,
            )
        if not fec_encode(
            k, n, data, self.fec_parity.unsafe_ptr(), block_len
        ):
            return False
        var base = UInt16((self.block_seq & UInt32(0xFF)) << UInt32(8))
        for i in range(k):
            var adm = self._send_frame_ex(
                ET_LOCAL_ID_NONE,
                priority,
                EtType.data,
                flow_id,
                data.unsafe_offset(i * block_len),
                block_len,
                UInt8(1),
                False,
                UInt64(0),
                base | UInt16(i),
            )
            if adm != QosAdmission.admitted:
                return False
        for j in range(parity_blocks):
            var adm = self._send_frame_ex(
                ET_LOCAL_ID_NONE,
                priority,
                EtType.fec,
                flow_id,
                self.fec_parity.unsafe_ptr().unsafe_offset(j * block_len),
                block_len,
                UInt8(1),
                False,
                UInt64(0),
                base | UInt16(k + j),
            )
            if adm != QosAdmission.admitted:
                return False
        self.block_seq += UInt32(1)
        self.stats.fec_blocks += UInt64(1)
        return True

    # ------------------------------------------------------------------
    # Recepción
    # ------------------------------------------------------------------
    def recv(
        mut self,
        dst: MutPointer[UInt8, _],
        cap: Int,
        timeout_us: Int,
    ) raises HalError -> Tuple[Bool, EtHeader, Int]:
        """Recibe una PDU y copia su carga útil en `dst`.

        Devuelve `(True, cabecera, payload_len)` o `(False, vacía, 0)` si no
        hay trama antes del plazo. Aplica filtro de destino local, dedup FRM,
        ET-WKC, ET-Sync y ACK de ET-MBX.
        """
        if not self.sock.is_open():
            raise HalError(
                kind=HalErrorKind.device_fault,
                detail="maestro EtherTux no abierto",
                device=-1,
            )
        if cap < 0:
            raise HalError(
                kind=HalErrorKind.invalid_argument,
                detail="capacidad de recepción inválida",
                device=-1,
            )
        for attempt in range(8):
            var wait = timeout_us if attempt == 0 else 0
            var n = self.sock.recv(
                self.rx_frame.unsafe_ptr(), ET_MAX_FRAME, wait
            )
            if n <= 0:
                return (False, empty_et_header(), 0)
            if n < ET_ETH_HDR_SIZE:
                self.stats.frame_errors += UInt64(1)
                continue
            if self.local_id != ET_LOCAL_ID_NONE:
                if (self.rx_frame[0] & UInt8(0x01)) == UInt8(0):
                    var self_mac = Array[UInt8, 6](fill=UInt8(0))
                    _ = mac_for_id(
                        self.local_id, self_mac.unsafe_ptr()
                    )
                    var same = True
                    for i in range(6):
                        if self.rx_frame[i] != self_mac[i]:
                            same = False
                            break
                    if not same:
                        self.stats.local_id_dropped += UInt64(1)
                        continue
            var body_len = n - ET_ETH_HDR_SIZE
            var parsed_ok = True
            var h = empty_et_header()
            var payload_offset = 0
            var pl_len = 0
            try:
                var parsed = pdu_parse_plan(
                    self.rx_frame.unsafe_ptr().unsafe_offset(
                        ET_ETH_HDR_SIZE
                    ).as_imm(),
                    body_len,
                    self.crc_plan,
                )
                h = parsed.header
                payload_offset = parsed.payload_offset
                pl_len = parsed.payload_len
            except:
                parsed_ok = False
            if not parsed_ok:
                self.stats.frame_errors += UInt64(1)
                continue
            if pl_len > cap:
                self.stats.frame_errors += UInt64(1)
                continue
            var src_off = 6
            var src_ptr = self.rx_frame.unsafe_ptr().unsafe_offset(src_off)
            var payload_ptr = self.rx_frame.unsafe_ptr().unsafe_offset(
                ET_ETH_HDR_SIZE + payload_offset
            )
            var now = timestamp_ns()
            var src_mac = Array[UInt8, 6](fill=UInt8(0))
            for i in range(6):
                src_mac[i] = self.rx_frame[src_off + i]
            if (
                self.has_aalid
                and (self.stats.frames_rx & UInt64(63)) == UInt64(0)
            ):
                var id_res = id_from_mac(src_ptr.as_imm())
                if id_res[0]:
                    _ = self.aalid.heartbeat(
                        src_ptr.as_imm(), now // UInt64(1_000_000)
                    )
            var idx = self._touch_node(src_mac, now)
            var node_id = UInt16(0)
            if idx >= 0:
                node_id = UInt16(idx + 1)
            self.last_wkc = h.wkc
            if self.has_frm and node_id != UInt16(0):
                var is_new = self.frm.note_rx(
                    UInt32(node_id),
                    h.seq_num,
                    (h.flags & ET_FLAG_FRM) != UInt8(0),
                )
                if not is_new:
                    continue
            if self.has_topo:
                if not self.topo.on_frame(src_mac, h, now):
                    self.stats.wkc_mismatches += UInt64(1)
            if (
                self.has_sync
                and node_id != UInt16(0)
                and h.type == EtType.sync_report.code()
            ):
                var offset = 0
                var report_ok = True
                try:
                    offset = parse_report(
                        payload_ptr.as_imm(), pl_len
                    )
                except:
                    report_ok = False
                if report_ok:
                    var stt = self.sync_mon.process_report(
                        Int(node_id), offset, now
                    )
                    if stt == EtSyncStatus.out_of_sync:
                        self.stats.sync_out_of_sync += UInt64(1)
            if self.has_mbx and h.type == EtType.mailbox_ack.code():
                var ack_ok = True
                var ack_ch = UInt8(0)
                var ack_seq = UInt16(0)
                var ack_accepted = False
                try:
                    var ack = parse_ack(payload_ptr.as_imm(), pl_len)
                    ack_ch = ack.channel
                    ack_seq = ack.seq
                    ack_accepted = ack.accepted
                except:
                    ack_ok = False
                if ack_ok:
                    _ = self.mbx.on_ack(
                        ack_ch, ack_seq, ack_accepted, now
                    )
            if pl_len > 0:
                unsafe_memmove(
                    dest=dst,
                    src=self.rx_frame.unsafe_ptr().unsafe_offset(
                        ET_ETH_HDR_SIZE + payload_offset
                    ).as_imm(),
                    count=pl_len,
                )
            self.stats.frames_rx += UInt64(1)
            self.stats.bytes_rx += UInt64(pl_len)
            return (True, h, pl_len)
        return (False, empty_et_header(), 0)

    # ------------------------------------------------------------------
    # Nodos, heartbeat y sincronización
    # ------------------------------------------------------------------
    def _touch_node(
        mut self, mac: Array[UInt8, 6], now: UInt64
    ) -> Int:
        var h0 = UInt32(candidate(mac.unsafe_ptr().as_imm())) & UInt32(
            ET_NODE_HASH_SLOTS - 1
        )
        var free_slot = -1
        for p in range(ET_NODE_HASH_PROBES):
            var h = (h0 + UInt32(p)) & UInt32(ET_NODE_HASH_SLOTS - 1)
            var slot = self.node_hash[Int(h)]
            if slot == UInt8(0):
                if free_slot < 0:
                    free_slot = Int(h)
                break
            var idx = Int(slot) - 1
            var same = True
            for j in range(6):
                if self.peers[idx].mac[j] != mac[j]:
                    same = False
                    break
            if same:
                self.peers[idx].last_seen_ns = now
                self.peers[idx].missed_cycles = UInt32(0)
                self.peers[idx].lost = False
                return idx
        if self.peer_count >= ET_MAX_NODES:
            return -1
        if free_slot < 0:
            for i in range(ET_NODE_HASH_SLOTS):
                if self.node_hash[i] == UInt8(0):
                    free_slot = i
                    break
            if free_slot < 0:
                return -1
        var idx = self.peer_count
        var peer = empty_peer()
        peer.id = UInt16(idx + 1)
        peer.mac = mac.copy()
        peer.last_seen_ns = now
        self.peers[idx] = peer.copy()
        self.node_hash[free_slot] = UInt8(idx + 1)
        self.peer_count += 1
        return idx

    def node_count(self) -> Int:
        """Número de nodos observados."""
        return self.peer_count

    def peer(self, index: Int) -> Tuple[Bool, EtPeer]:
        """Copia del nodo por índice de tabla."""
        if index < 0 or index >= self.peer_count:
            return (False, empty_peer())
        return (True, self.peers[index].copy())

    def accepts_destination(
        self, mac: ImmPointer[UInt8, _]
    ) -> Bool:
        """True si el destino es difusión/multicast o la MAC local."""
        if (mac.unsafe_load(0) & UInt8(0x01)) != UInt8(0):
            return True
        if self.local_id == ET_LOCAL_ID_NONE:
            return True
        var self_mac = Array[UInt8, 6](fill=UInt8(0))
        _ = mac_for_id(self.local_id, self_mac.unsafe_ptr())
        for i in range(6):
            if mac.unsafe_load(i) != self_mac[i]:
                return False
        return True

    def admit_node(
        mut self,
        mac: ImmPointer[UInt8, _],
        nonce: UInt32,
        now_ms: UInt64,
    ) -> AalidAdmission:
        """Resuelve el ID local de una MAC (requiere AALID habilitado)."""
        return self.aalid.admit(mac, nonce, now_ms)

    def expire_local_ids(mut self, now_ms: UInt64) -> UInt32:
        """Libera IDs sin heartbeat dentro del tiempo de gracia."""
        if not self.has_aalid:
            return UInt32(0)
        return self.aalid.expire(now_ms)

    def heartbeat(mut self, now_ns: UInt64) -> UInt32:
        """Marca caídos los nodos sin latido en 3 superframes."""
        if self.has_topo:
            return self.topo.tick(now_ns, self.cycle_ns)
        var limit = self.cycle_ns * UInt64(3)
        var newly_lost = UInt32(0)
        for i in range(self.peer_count):
            if (
                self.peers[i].lost
                or self.peers[i].last_seen_ns == UInt64(0)
            ):
                continue
            var last = self.peers[i].last_seen_ns
            if now_ns > last and now_ns - last > limit:
                var pid = self.peers[i].id
                self.peers[i].lost = True
                newly_lost += UInt32(1)
                if self.has_sched:
                    _ = self.sched.remove_node(pid)
        return newly_lost

    def rtt_sync(
        mut self, mac: ImmPointer[UInt8, _], rtt_ns: UInt32
    ) -> Bool:
        """Sincroniza el reloj del nodo por RTT (offset ≈ −RTT/2)."""
        for i in range(self.peer_count):
            var same = True
            for j in range(6):
                if self.peers[i].mac[j] != mac.unsafe_load(j):
                    same = False
                    break
            if same:
                self.peers[i].rtt_ns = rtt_ns
                self.peers[i].clock_offset_ns = -Int(rtt_ns // UInt32(2))
                return True
        return False

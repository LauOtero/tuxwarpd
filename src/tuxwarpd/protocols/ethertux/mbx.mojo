"""Mailbox EtherTux: segmentación, ACK/NACK, reintentos y backoff."""

from std.collections import Array
from std.format import Writable, Writer
from std.memory import ImmPointer, MutPointer, unsafe_memmove

from contracts.errors import HalError, HalErrorKind
from tux_framework.wire.pdu_codec import read_u16_le, write_u16_le
from tuxwarpd.protocols.ethertux.types import (
    ET_MBX_ACK_SIZE,
    ET_MBX_BACKOFF_BASE_US,
    ET_MBX_CHANNELS,
    ET_MBX_DATA_HDR_SIZE,
    ET_MBX_SEGMENT_BYTES,
    EtMbxState,
)


@fieldwise_init
struct MbxConfig(Copyable, Movable, ImplicitlyCopyable):
    """Configuración del mailbox EtherTux."""

    var max_retries: UInt8
    var segment_bytes: UInt16
    var p4_degrade_percent: UInt8


def default_mbx_config() -> MbxConfig:
    """Valores por defecto: 3 reintentos, 512 B por segmento, P4 70%."""
    return MbxConfig(
        max_retries=UInt8(3),
        segment_bytes=UInt16(ET_MBX_SEGMENT_BYTES),
        p4_degrade_percent=UInt8(70),
    )


@fieldwise_init
struct MbxChannelStatus(Copyable, Movable, ImplicitlyCopyable):
    """Estado observable de un canal de mailbox."""

    var state: EtMbxState
    var seq: UInt16
    var segment: UInt16
    var total_segments: UInt16
    var retries: UInt8
    var firmware: Bool


def empty_mbx_status() -> MbxChannelStatus:
    """Canal de mailbox inactivo."""
    return MbxChannelStatus(
        state=EtMbxState.idle,
        seq=UInt16(0),
        segment=UInt16(0),
        total_segments=UInt16(0),
        retries=UInt8(0),
        firmware=False,
    )


@fieldwise_init
struct SegmentInfo(Copyable, Movable, ImplicitlyCopyable):
    """Descripción del siguiente segmento a transmitir."""

    var seq: UInt16
    var index: UInt16
    var total_segments: UInt16
    var offset: UInt32
    var length: UInt16
    var firmware: Bool
    var retry: Bool


@fieldwise_init
struct MbxAck(Copyable, Movable, ImplicitlyCopyable):
    """ACK/NACK de mailbox (4 bytes en el wire)."""

    var channel: UInt8
    var seq: UInt16
    var accepted: Bool


@fieldwise_init
struct MbxData(Copyable, Movable, ImplicitlyCopyable):
    """Segmento de datos de mailbox parseado (cabecera 8 B + payload)."""

    var channel: UInt8
    var seq: UInt16
    var index: UInt16
    var total_segments: UInt16
    var firmware: Bool
    var payload_offset: Int
    var payload_len: Int


enum MbxAckResult(Equatable, ImplicitlyCopyable, Writable):
    """Efecto de procesar un ACK en el canal."""

    case ignored
    case advanced
    case done
    case retry_scheduled
    case failed

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .ignored:
                writer.write("ignored")
            case .advanced:
                writer.write("advanced")
            case .done:
                writer.write("done")
            case .retry_scheduled:
                writer.write("retry_scheduled")
            case .failed:
                writer.write("failed")


struct EtMailbox(Movable):
    """Gestor de 8 canales de mailbox con ACK, reintentos y backoff."""

    var config: MbxConfig
    var channels: Array[MbxChannelStatus, ET_MBX_CHANNELS]
    var total_bytes: Array[UInt32, ET_MBX_CHANNELS]
    var retry_pending: Array[UInt8, ET_MBX_CHANNELS]
    var retry_at_ns: Array[UInt64, ET_MBX_CHANNELS]
    var last_index: Array[UInt16, ET_MBX_CHANNELS]
    var last_len: Array[UInt16, ET_MBX_CHANNELS]
    var seq_counter: UInt16

    def __init__(out self):
        self.config = default_mbx_config()
        self.channels = Array[MbxChannelStatus, ET_MBX_CHANNELS](
            fill=empty_mbx_status()
        )
        self.total_bytes = Array[UInt32, ET_MBX_CHANNELS](fill=UInt32(0))
        self.retry_pending = Array[UInt8, ET_MBX_CHANNELS](fill=UInt8(0))
        self.retry_at_ns = Array[UInt64, ET_MBX_CHANNELS](fill=UInt64(0))
        self.last_index = Array[UInt16, ET_MBX_CHANNELS](fill=UInt16(0))
        self.last_len = Array[UInt16, ET_MBX_CHANNELS](fill=UInt16(0))
        self.seq_counter = UInt16(0)

    def configure(mut self, cfg: MbxConfig):
        """Aplica configuración del mailbox (no reinicia canales activos)."""
        self.config = cfg

    def get_status(self, channel: UInt8) -> MbxChannelStatus:
        """Estado del canal (idle si el índice es inválido)."""
        if channel >= UInt8(ET_MBX_CHANNELS):
            return empty_mbx_status()
        return self.channels[Int(channel)]

    def begin(
        mut self, channel: UInt8, total_bytes: UInt32, firmware: Bool
    ) -> Bool:
        """Inicia una transferencia segmentada por `channel`."""
        if channel >= UInt8(ET_MBX_CHANNELS):
            return False
        var seg_size = UInt32(self.config.segment_bytes)
        if seg_size == UInt32(0):
            seg_size = UInt32(ET_MBX_SEGMENT_BYTES)
        var total_segments = UInt32(1)
        if total_bytes > UInt32(0):
            total_segments = (total_bytes + seg_size - UInt32(1)) // seg_size
            if total_segments == UInt32(0):
                total_segments = UInt32(1)
        self.seq_counter += UInt16(1)
        if self.seq_counter == UInt16(0):
            self.seq_counter = UInt16(1)
        var st = empty_mbx_status()
        st.state = EtMbxState.sending
        st.seq = self.seq_counter
        st.segment = UInt16(0)
        st.total_segments = UInt16(total_segments)
        st.retries = UInt8(0)
        st.firmware = firmware
        self.channels[Int(channel)] = st
        self.total_bytes[Int(channel)] = total_bytes
        self.retry_pending[Int(channel)] = UInt8(0)
        self.retry_at_ns[Int(channel)] = UInt64(0)
        return True

    def next_segment(
        mut self, channel: UInt8
    ) -> Tuple[Bool, SegmentInfo]:
        """Emite el siguiente segmento o reintenta el último si toca."""
        if channel >= UInt8(ET_MBX_CHANNELS):
            return (
                False,
                SegmentInfo(
                    seq=UInt16(0),
                    index=UInt16(0),
                    total_segments=UInt16(0),
                    offset=UInt32(0),
                    length=UInt16(0),
                    firmware=False,
                    retry=False,
                ),
            )
        var idx = Int(channel)
        var st = self.channels[idx]
        if (
            st.state == EtMbxState.idle
            or st.state == EtMbxState.done
            or st.state == EtMbxState.failed
        ):
            return (
                False,
                SegmentInfo(
                    seq=UInt16(0),
                    index=UInt16(0),
                    total_segments=UInt16(0),
                    offset=UInt32(0),
                    length=UInt16(0),
                    firmware=False,
                    retry=False,
                ),
            )
        if self.retry_pending[idx] != UInt8(0):
            self.retry_pending[idx] = UInt8(0)
            st.state = EtMbxState.wait_ack
            self.channels[idx] = st
            var ridx = self.last_index[idx]
            var roff = UInt32(ridx) * UInt32(self.config.segment_bytes)
            return (
                True,
                SegmentInfo(
                    seq=st.seq,
                    index=ridx,
                    total_segments=st.total_segments,
                    offset=roff,
                    length=self.last_len[idx],
                    firmware=st.firmware,
                    retry=True,
                ),
            )
        if st.state != EtMbxState.sending:
            return (
                False,
                SegmentInfo(
                    seq=UInt16(0),
                    index=UInt16(0),
                    total_segments=UInt16(0),
                    offset=UInt32(0),
                    length=UInt16(0),
                    firmware=False,
                    retry=False,
                ),
            )
        var seg_index = st.segment
        var offset = UInt32(seg_index) * UInt32(self.config.segment_bytes)
        var total = self.total_bytes[idx]
        var remaining: UInt32 = UInt32(0)
        if total > offset:
            remaining = total - offset
        var length = self.config.segment_bytes
        if UInt32(length) > remaining:
            length = UInt16(remaining)
        self.last_index[idx] = seg_index
        self.last_len[idx] = length
        st.state = EtMbxState.wait_ack
        self.channels[idx] = st
        return (
            True,
            SegmentInfo(
                seq=st.seq,
                index=seg_index,
                total_segments=st.total_segments,
                offset=offset,
                length=length,
                firmware=st.firmware,
                retry=False,
            ),
        )

    def on_ack(
        mut self,
        channel: UInt8,
        seq: UInt16,
        accepted: Bool,
        now_ns: UInt64,
    ) -> MbxAckResult:
        """Procesa un ACK/NACK y avanza, reprograma o falla el canal."""
        if channel >= UInt8(ET_MBX_CHANNELS):
            return MbxAckResult.ignored
        var idx = Int(channel)
        var st = self.channels[idx]
        if st.state != EtMbxState.wait_ack or st.seq != seq:
            return MbxAckResult.ignored
        if accepted:
            st.retries = UInt8(0)
            self.retry_pending[idx] = UInt8(0)
            if UInt32(st.segment) + UInt32(1) >= UInt32(st.total_segments):
                st.state = EtMbxState.done
                self.channels[idx] = st
                return MbxAckResult.done
            st.segment += UInt16(1)
            st.state = EtMbxState.sending
            self.channels[idx] = st
            return MbxAckResult.advanced
        if st.retries < UInt8(255):
            st.retries += UInt8(1)
        if UInt32(st.retries) >= UInt32(self.config.max_retries):
            st.state = EtMbxState.failed
            self.retry_pending[idx] = UInt8(0)
            self.channels[idx] = st
            return MbxAckResult.failed
        var shift = UInt32(st.retries) - UInt32(1)
        var factor = UInt64(1) << UInt64(shift)
        var backoff_ns = (
            ET_MBX_BACKOFF_BASE_US * factor * UInt64(1_000)
        )
        self.retry_at_ns[idx] = now_ns + backoff_ns
        self.retry_pending[idx] = UInt8(1)
        self.channels[idx] = st
        return MbxAckResult.retry_scheduled

    def retry_due(self, channel: UInt8, now_ns: UInt64) -> Bool:
        """True si un reintento está pendiente y ha vencido el backoff."""
        if channel >= UInt8(ET_MBX_CHANNELS):
            return False
        var idx = Int(channel)
        if self.channels[idx].state != EtMbxState.wait_ack:
            return False
        if self.retry_pending[idx] == UInt8(0):
            return False
        return now_ns >= self.retry_at_ns[idx]

    def effective_priority(self, p4_occupancy: UInt64) -> UInt8:
        """Degrada P4→P5 cuando la ocupación P4 supera el umbral."""
        if p4_occupancy > UInt64(self.config.p4_degrade_percent):
            return UInt8(5)
        return UInt8(4)


def build_ack(
    channel: UInt8, seq: UInt16, accepted: Bool, dst: MutPointer[UInt8, _]
) -> Int:
    """Serializa un MailboxAck de 4 bytes."""
    dst.unsafe_store(0, channel)
    write_u16_le(dst, 1, seq)
    dst.unsafe_store(3, UInt8(1) if accepted else UInt8(0))
    return ET_MBX_ACK_SIZE


def parse_ack(
    inp: ImmPointer[UInt8, _], n: Int
) raises HalError -> MbxAck:
    """Parsea un MailboxAck de 4 bytes."""
    if n < ET_MBX_ACK_SIZE:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="MailboxAck truncado",
            device=-1,
        )
    return MbxAck(
        channel=inp.unsafe_load(0),
        seq=read_u16_le(inp, 1),
        accepted=inp.unsafe_load(3) != UInt8(0),
    )


def build_data(
    channel: UInt8,
    seq: UInt16,
    index: UInt16,
    total_segments: UInt16,
    firmware: Bool,
    payload: ImmPointer[UInt8, _],
    payload_len: Int,
    dst: MutPointer[UInt8, _],
    dst_cap: Int,
) -> Int:
    """Serializa un MailboxData (cabecera 8 B + payload); 0 si no cabe."""
    if payload_len < 0:
        return 0
    var total = ET_MBX_DATA_HDR_SIZE + payload_len
    if dst_cap < total:
        return 0
    dst.unsafe_store(0, channel)
    write_u16_le(dst, 1, seq)
    write_u16_le(dst, 3, index)
    write_u16_le(dst, 5, total_segments)
    dst.unsafe_store(7, UInt8(1) if firmware else UInt8(0))
    if payload_len > 0:
        unsafe_memmove(
            dest=dst.unsafe_offset(ET_MBX_DATA_HDR_SIZE),
            src=payload,
            count=payload_len,
        )
    return total


def parse_data(
    inp: ImmPointer[UInt8, _], n: Int
) raises HalError -> MbxData:
    """Parsea un MailboxData (cabecera 8 B + payload)."""
    if n < ET_MBX_DATA_HDR_SIZE:
        raise HalError(
            kind=HalErrorKind.invalid_argument,
            detail="MailboxData truncado",
            device=-1,
        )
    return MbxData(
        channel=inp.unsafe_load(0),
        seq=read_u16_le(inp, 1),
        index=read_u16_le(inp, 3),
        total_segments=read_u16_le(inp, 5),
        firmware=inp.unsafe_load(7) != UInt8(0),
        payload_offset=ET_MBX_DATA_HDR_SIZE,
        payload_len=n - ET_MBX_DATA_HDR_SIZE,
    )

"""Tipos y constantes de dominio de tuxwarpd (Mojo 1.3 sobre tux-framework)."""

from std.collections import Array
from std.format import Writable, Writer

comptime VERSION: String = "0.1.0"
comptime VERSION_MAJOR: Int = 0
comptime VERSION_MINOR: Int = 1
comptime VERSION_PATCH: Int = 0
comptime ABI_VERSION: UInt32 = 0x000100
comptime CACHE_LINE_BYTES: Int = 64
comptime LATENCY_TARGET_NS: UInt64 = 10_000
comptime MAX_CPUS: Int = 128
comptime MAX_NICS: Int = 16
comptime MAX_EVENTS: Int = 1_048_576
comptime EVENT_PAYLOAD_BYTES: Int = 56


enum BenchmarkMode(Equatable, ImplicitlyCopyable, Writable):
    """Modos de ejecución del benchmark integrado."""

    case latency
    case throughput
    case jitter
    case stress
    case wcet
    case irq_smi
    case af_xdp
    case eventcount

    def code(self) -> UInt8:
        """Código numérico estable compatible con `benchmark_mode_t`."""
        match self:
            case .latency:
                return UInt8(0)
            case .throughput:
                return UInt8(1)
            case .jitter:
                return UInt8(2)
            case .stress:
                return UInt8(3)
            case .wcet:
                return UInt8(4)
            case .irq_smi:
                return UInt8(5)
            case .af_xdp:
                return UInt8(6)
            case .eventcount:
                return UInt8(7)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .latency:
                writer.write("latency")
            case .throughput:
                writer.write("throughput")
            case .jitter:
                writer.write("jitter")
            case .stress:
                writer.write("stress")
            case .wcet:
                writer.write("wcet")
            case .irq_smi:
                writer.write("irq_smi")
            case .af_xdp:
                writer.write("af_xdp")
            case .eventcount:
                writer.write("eventcount")


enum Platform(Equatable, ImplicitlyCopyable, Writable):
    """Plataforma destino detectada (SBC/SoC o x86-64 RT)."""

    case rpi4
    case rpi5
    case jetson_nano
    case jetson_orin
    case intel_nuc
    case orange_pi5
    case rock5b
    case x86_64_rt
    case generic

    def code(self) -> UInt8:
        """Código numérico estable compatible con `platform_t`."""
        match self:
            case .rpi4:
                return UInt8(0)
            case .rpi5:
                return UInt8(1)
            case .jetson_nano:
                return UInt8(2)
            case .jetson_orin:
                return UInt8(3)
            case .intel_nuc:
                return UInt8(4)
            case .orange_pi5:
                return UInt8(5)
            case .rock5b:
                return UInt8(6)
            case .x86_64_rt:
                return UInt8(7)
            case .generic:
                return UInt8(8)

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .rpi4:
                writer.write("rpi4")
            case .rpi5:
                writer.write("rpi5")
            case .jetson_nano:
                writer.write("jetson_nano")
            case .jetson_orin:
                writer.write("jetson_orin")
            case .intel_nuc:
                writer.write("intel_nuc")
            case .orange_pi5:
                writer.write("orange_pi5")
            case .rock5b:
                writer.write("rock5b")
            case .x86_64_rt:
                writer.write("x86_64_rt")
            case .generic:
                writer.write("generic")


enum ProtocolKind(Equatable, ImplicitlyCopyable, Writable):
    """Protocolo de enlace L2 soportado por tuxwarpd."""

    case ethercat
    case ethertux

    def code(self) -> UInt8:
        """Código de protocolo de `protocol.h` (0=EtherCAT, 1=EtherTux)."""
        match self:
            case .ethercat:
                return UInt8(0)
            case .ethertux:
                return UInt8(1)

    def wire_code(self) -> UInt8:
        """Código de protocolo del ABI SHM (1=EtherCAT, 2=EtherTux)."""
        match self:
            case .ethercat:
                return UInt8(1)
            case .ethertux:
                return UInt8(2)

    def ethertype(self) -> UInt16:
        """EtherType IEEE 802.3 asociado."""
        match self:
            case .ethercat:
                return UInt16(0x88A4)
            case .ethertux:
                return UInt16(0x88B5)

    def name(self) -> String:
        """Nombre canónico del protocolo."""
        match self:
            case .ethercat:
                return String("ethercat")
            case .ethertux:
                return String("ethertux")

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.name())


enum ProtocolSpec(Equatable, ImplicitlyCopyable, Writable):
    """Especificación configurable de protocolo para una NIC."""

    case auto
    case ethercat
    case ethertux
    case hybrid

    def resolve(self, fallback: ProtocolKind) -> ProtocolKind:
        """Resuelve el protocolo efectivo (auto/hybrid usan el fallback)."""
        match self:
            case .auto:
                return fallback
            case .ethercat:
                return ProtocolKind.ethercat
            case .ethertux:
                return ProtocolKind.ethertux
            case .hybrid:
                return fallback

    def is_hybrid(self) -> Bool:
        """True si la NIC multiplexa ambos protocolos por EtherType."""
        return self == ProtocolSpec.hybrid

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .auto:
                writer.write("auto")
            case .ethercat:
                writer.write("ethercat")
            case .ethertux:
                writer.write("ethertux")
            case .hybrid:
                writer.write("hybrid")


enum TopologyMode(Equatable, ImplicitlyCopyable, Writable):
    """Política de reparto de CPUs entre protocolos."""

    case unified
    case isolated_per_protocol

    def write_to(self, mut writer: Some[Writer]):
        match self:
            case .unified:
                writer.write("unified")
            case .isolated_per_protocol:
                writer.write("isolated_per_protocol")


@fieldwise_init
struct EventRecord(Copyable, Movable):
    """Evento del runtime (`event_t` lógico: 56 B de payload útil)."""

    var sequence: UInt64
    var timestamp_ns: UInt64
    var cpu_id: UInt32
    var data: Array[UInt8, EVENT_PAYLOAD_BYTES]


def empty_event_record() -> EventRecord:
    """Evento nulo con secuencia y payload en cero."""
    return EventRecord(
        sequence=UInt64(0),
        timestamp_ns=UInt64(0),
        cpu_id=UInt32(0),
        data=Array[UInt8, EVENT_PAYLOAD_BYTES](fill=UInt8(0)),
    )


@fieldwise_init
struct Metrics(Copyable, Movable, ImplicitlyCopyable):
    """Métricas del benchmark integrado (`metrics_t`)."""

    var total_events: UInt64
    var total_cycles: UInt64
    var min_latency_ns: UInt64
    var max_latency_ns: UInt64
    var avg_latency_ns: UInt64
    var stddev_ns: UInt64
    var cpu_usage_percent: Float64
    var cache_miss_rate: Float64
    var memory_bandwidth_mbps: UInt64
    var wcet_ns: UInt64
    var best_case_ns: UInt64
    var p50_ns: UInt64
    var p99_ns: UInt64
    var p999_ns: UInt64
    var p9999_ns: UInt64
    var latency_spikes: UInt64


def empty_metrics() -> Metrics:
    """Métricas inicializadas a cero."""
    return Metrics(
        total_events=UInt64(0),
        total_cycles=UInt64(0),
        min_latency_ns=UInt64(0),
        max_latency_ns=UInt64(0),
        avg_latency_ns=UInt64(0),
        stddev_ns=UInt64(0),
        cpu_usage_percent=Float64(0.0),
        cache_miss_rate=Float64(0.0),
        memory_bandwidth_mbps=UInt64(0),
        wcet_ns=UInt64(0),
        best_case_ns=UInt64(0),
        p50_ns=UInt64(0),
        p99_ns=UInt64(0),
        p999_ns=UInt64(0),
        p9999_ns=UInt64(0),
        latency_spikes=UInt64(0),
    )


def i64_to_u64(value: Int) -> UInt64:
    """Convierte un entero con signo a su imagen de 64 bits (dos's complement)."""
    if value >= 0:
        return UInt64(value)
    return (~UInt64(-value)) + UInt64(1)


def u64_to_i64(value: UInt64) -> Int:
    """Interpreta una palabra de 64 bits sin signo como entero con signo."""
    if value <= UInt64(0x7FFFFFFFFFFFFFFF):
        return Int(value)
    return -Int((~value) + UInt64(1))

"""Телеметрия OpenTelemetry: метрики и трейсы уходят в OTEL Collector по OTLP gRPC.

Коллектор отдаёт метрики Prometheus, а трейсы пересылает в Jaeger. Если
переменная OTEL_EXPORTER_OTLP_ENDPOINT не задана или пакеты не установлены,
приложение работает как раньше — телеметрия просто выключается.
"""

import logging
import os

logger = logging.getLogger("voiceapi")

SERVICE_NAME = os.getenv("OTEL_SERVICE_NAME", "voiceapi")
OTLP_ENDPOINT = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "")

_tracer = None
_request_counter = None


class _NoopSpan:
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False

    def set_attribute(self, *_args, **_kwargs):
        pass


def span(name: str):
    """Контекстный менеджер трейс-спана; без телеметрии ничего не делает."""
    if _tracer is None:
        return _NoopSpan()
    return _tracer.start_as_current_span(name)


def count_request(endpoint: str) -> None:
    """Инкремент счётчика app.requests.total с меткой эндпоинта."""
    if _request_counter is not None:
        _request_counter.add(1, {"endpoint": endpoint})


def init_telemetry(app) -> bool:
    """Поднимает провайдеры трейсов и метрик и инструментирует FastAPI."""
    global _tracer, _request_counter

    if not OTLP_ENDPOINT:
        logger.info("OTEL_EXPORTER_OTLP_ENDPOINT не задан, телеметрия отключена")
        return False

    try:
        from opentelemetry import metrics, trace
        from opentelemetry.exporter.otlp.proto.grpc.metric_exporter import OTLPMetricExporter
        from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
        from opentelemetry.instrumentation.fastapi import FastAPIInstrumentor
        from opentelemetry.sdk.metrics import MeterProvider
        from opentelemetry.sdk.metrics.export import PeriodicExportingMetricReader
        from opentelemetry.sdk.resources import Resource
        from opentelemetry.sdk.trace import TracerProvider
        from opentelemetry.sdk.trace.export import BatchSpanProcessor
    except ImportError as exc:
        logger.warning("Пакеты OpenTelemetry не установлены, телеметрия отключена: %s", exc)
        return False

    resource = Resource.create({"service.name": SERVICE_NAME})

    tracer_provider = TracerProvider(resource=resource)
    tracer_provider.add_span_processor(
        BatchSpanProcessor(OTLPSpanExporter(endpoint=OTLP_ENDPOINT, insecure=True))
    )
    trace.set_tracer_provider(tracer_provider)
    _tracer = trace.get_tracer(SERVICE_NAME)

    reader = PeriodicExportingMetricReader(
        OTLPMetricExporter(endpoint=OTLP_ENDPOINT, insecure=True),
        export_interval_millis=10000,
    )
    metrics.set_meter_provider(MeterProvider(resource=resource, metric_readers=[reader]))
    meter = metrics.get_meter(SERVICE_NAME)
    _request_counter = meter.create_counter(
        "app.requests.total",
        unit="1",
        description="Количество обработанных запросов",
    )

    FastAPIInstrumentor.instrument_app(app)

    # Инструментация исходящих запросов необязательна: без пакета requests
    # метрики и трейсы самого приложения должны работать по-прежнему.
    try:
        from opentelemetry.instrumentation.requests import RequestsInstrumentor

        RequestsInstrumentor().instrument()
    except ImportError:
        logger.info("Инструментация requests пропущена: пакет не установлен")

    logger.info("Телеметрия включена, OTLP endpoint: %s", OTLP_ENDPOINT)
    return True

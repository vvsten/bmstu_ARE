"""Телеметрия OpenTelemetry: метрики и трейсы уходят в OTEL Collector по OTLP gRPC.

Коллектор отдаёт метрики Prometheus, а трейсы пересылает в Jaeger. Если
переменная OTEL_EXPORTER_OTLP_ENDPOINT не задана или пакеты не установлены,
приложение работает как раньше — телеметрия просто выключается.
"""

import json
import logging
import os
import time
import uuid

logger = logging.getLogger("voiceapi")

SERVICE_NAME = os.getenv("OTEL_SERVICE_NAME", "voiceapi")
OTLP_ENDPOINT = os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT", "")
# Свой идентификатор у каждого процесса: за балансировщиком работает
# несколько экземпляров, и ряды метрик нужно различать.
INSTANCE_ID = os.getenv("SERVICE_INSTANCE_ID", str(uuid.uuid4()))

_tracer = None
_request_counter = None


class JsonFormatter(logging.Formatter):
    """JSON-строка на запись: базовые поля плюс всё, что передано в extra.

    Filebeat и grok-фильтр Logstash ожидают @timestamp в ISO 8601 UTC:
    формат по умолчанию, с запятой перед миллисекундами, Elasticsearch
    датой не считает.
    """

    converter = time.gmtime
    default_time_format = "%Y-%m-%dT%H:%M:%S"
    default_msec_format = "%s.%03dZ"

    # Поля самой записи logging, которые в документ не попадают.
    _SKIP = frozenset(
        vars(logging.LogRecord("", 0, "", 0, "", None, None)).keys()
    ) | {"message", "asctime", "taskName"}

    def format(self, record: logging.LogRecord) -> str:
        payload = {
            "@timestamp": self.formatTime(record),
            "logger": record.name,
            "level": record.levelname,
            "message": record.getMessage(),
            # Плоское имя: точки Elasticsearch разворачивает в объект, и поле
            # конфликтует со строковым service, которое добавляет Filebeat.
            "service_instance_id": INSTANCE_ID,
        }
        for key, value in vars(record).items():
            if key not in self._SKIP and not key.startswith("_"):
                payload[key] = value
        if record.exc_info:
            payload["error"] = self.formatException(record.exc_info)
        return json.dumps(payload, ensure_ascii=False)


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


def count_transcription() -> None:
    """Инкремент app_requests_total. Вызывается только после успешного
    распознавания: проверки /health и /ready в счётчик не входят."""
    if _request_counter is not None:
        _request_counter.add(1)


def current_trace_id() -> str:
    """Идентификатор текущей трассы для сопоставления журнала и Jaeger."""
    if _tracer is None:
        return ""
    from opentelemetry import trace

    ctx = trace.get_current_span().get_span_context()
    return format(ctx.trace_id, "032x") if ctx.is_valid else ""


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

    resource = Resource.create(
        {
            "service.name": SERVICE_NAME,
            # Плоское имя: точки Elasticsearch разворачивает в объект, и поле
            # конфликтует со строковым service, которое добавляет Filebeat.
            "service_instance_id": INSTANCE_ID,
        }
    )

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
        "app_requests_total",
        unit="1",
        description="Количество успешно обработанных аудиофайлов",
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

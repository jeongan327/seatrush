"""gunicorn 설정. Small(1 vCPU) 기준: 워커 3 × 스레드 4."""

import multiprocessing
import os

from prometheus_client import multiprocess

# 다른 web 의 Nginx 가 대체 경로로 붙을 수 있게 모든 인터페이스에서 받는다(ufw 가 web 블록만 허용)
bind = os.environ.get("GUNICORN_BIND", "0.0.0.0:8000")
workers = int(os.environ.get("WEB_CONCURRENCY", multiprocessing.cpu_count() * 2 + 1))
worker_class = "gthread"
threads = int(os.environ.get("GUNICORN_THREADS", "4"))
timeout = 30
graceful_timeout = 20
keepalive = 5
# 접근 로그는 Nginx 가 남긴다. 부하 중 journald 부담을 줄인다.
accesslog = None
errorlog = "-"


def child_exit(server, worker):  # noqa: ARG001  (gunicorn hook signature)
    multiprocess.mark_process_dead(worker.pid)

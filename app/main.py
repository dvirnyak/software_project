import logging
import os
import time
from pathlib import Path

from flask import Flask, jsonify, request
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

app = Flask(__name__)

LOG_DIR = Path("/app/logs")
LOG_FILE = LOG_DIR / "app.log"
CONFIG_DIR = Path(os.environ.get("CONFIG_DIR", "/app/config"))

LOG_REQUESTS = Counter("log_requests_total", "Total /log calls")
LOG_SUCCESS = Counter("log_success_total", "Successful log writes")
LOG_FAILURE = Counter("log_failure_total", "Failed log writes")
LOG_DURATION = Histogram("log_request_duration_seconds", "Log request processing time")


def load_config():
    cfg = {
        "welcome": os.environ.get("WELCOME_MESSAGE", "Welcome to the custom app"),
        "port": int(os.environ.get("PORT", "8080")),
        "log_level": os.environ.get("LOG_LEVEL", "INFO"),
    }
    props = CONFIG_DIR / "app.properties"
    if props.exists():
        for line in props.read_text().splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, value = line.split("=", 1)
            key, value = key.strip(), value.strip()
            if key == "welcome":
                cfg["welcome"] = value
            elif key == "port":
                cfg["port"] = int(value)
            elif key == "log_level":
                cfg["log_level"] = value
    return cfg


CONFIG = load_config()
logging.basicConfig(level=getattr(logging, CONFIG["log_level"], logging.INFO))
LOG_DIR.mkdir(parents=True, exist_ok=True)


@app.get("/")
def welcome():
    return CONFIG["welcome"]


@app.get("/status")
def status():
    return jsonify({"status": "ok"})


@app.post("/log")
def write_log():
    LOG_REQUESTS.inc()
    start = time.perf_counter()
    try:
        data = request.get_json(force=True, silent=True) or {}
        message = data.get("message", "")
        if not message:
            LOG_FAILURE.inc()
            return jsonify({"ok": False, "error": "empty message"}), 400
        with LOG_FILE.open("a", encoding="utf-8") as f:
            f.write(message + "\n")
        app.logger.info("logged: %s", message)
        LOG_SUCCESS.inc()
        return jsonify({"ok": True})
    except OSError:
        LOG_FAILURE.inc()
        return jsonify({"ok": False, "error": "write failed"}), 500
    finally:
        LOG_DURATION.observe(time.perf_counter() - start)


@app.get("/logs")
def read_logs():
    if not LOG_FILE.exists():
        return ""
    return LOG_FILE.read_text(encoding="utf-8")


@app.get("/metrics")
def metrics():
    return generate_latest(), 200, {"Content-Type": CONTENT_TYPE_LATEST}


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=CONFIG["port"])

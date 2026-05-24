import json
import logging
import os
from pathlib import Path

from flask import Flask, jsonify, request

app = Flask(__name__)

LOG_DIR = Path("/app/logs")
LOG_FILE = LOG_DIR / "app.log"
CONFIG_DIR = Path(os.environ.get("CONFIG_DIR", "/app/config"))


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
    data = request.get_json(force=True, silent=True) or {}
    message = data.get("message", "")
    with LOG_FILE.open("a", encoding="utf-8") as f:
        f.write(message + "\n")
    app.logger.info("logged: %s", message)
    return jsonify({"ok": True})


@app.get("/logs")
def read_logs():
    if not LOG_FILE.exists():
        return ""
    return LOG_FILE.read_text(encoding="utf-8")


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=CONFIG["port"])

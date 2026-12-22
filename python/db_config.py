from __future__ import annotations

import configparser
import os
from pathlib import Path
from getpass import getpass

ROOT = Path(__file__).resolve().parent.parent
CONFIG_FILE = ROOT / "config.ini"


def load_db_config() -> dict:
    parser = configparser.ConfigParser()
    if CONFIG_FILE.exists():
        parser.read(CONFIG_FILE, encoding="utf-8")
    section = parser["postgresql"] if parser.has_section("postgresql") else {}

    defaults = {
        "host": "localhost",
        "port": "5432",
        "dbname": "bank_drift",
        "user": "postgres",
        "password": "",
    }
    config = {key: str(section.get(key, value)).strip()
              for key, value in defaults.items()}

    env_names = {
        "host": "PGHOST", "port": "PGPORT", "dbname": "PGDATABASE",
        "user": "PGUSER", "password": "PGPASSWORD",
    }
    for key, env_name in env_names.items():
        if os.getenv(env_name):
            config[key] = os.environ[env_name]

    missing = [key for key in ("dbname", "user") if not config[key]]
    if missing:
        raise RuntimeError(
            f"Не заполнены параметры {', '.join(missing)} в {CONFIG_FILE}."
        )

    if not config["password"]:
        config["password"] = getpass(
            f"Пароль PostgreSQL для пользователя {config['user']} "
            f"(ввод не отображается; для сохранения укажите его в config.ini): "
        )

    return config


def connect():
    import psycopg2
    return psycopg2.connect(**load_db_config())

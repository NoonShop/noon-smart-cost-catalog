"""Configuration from environment variables only (GitHub Secrets / server env).
Nothing secret is ever stored in the code or printed."""
from __future__ import annotations

import os

from .odoo_client import OdooConfig


class ConfigError(RuntimeError):
    pass


def _require(name: str) -> str:
    value = os.environ.get(name, "").strip()
    if not value:
        raise ConfigError(f"متغير البيئة {name} غير موجود — أضفه في GitHub Secrets")
    return value


def odoo_config() -> OdooConfig:
    return OdooConfig(
        url=_require("ODOO_URL"),
        db=_require("ODOO_DB"),
        login=_require("ODOO_LOGIN"),
        api_key=_require("ODOO_API_KEY"),
        protocol=os.environ.get("ODOO_PROTOCOL", "auto").strip() or "auto",
    )


def database_url() -> str:
    return _require("DATABASE_URL")

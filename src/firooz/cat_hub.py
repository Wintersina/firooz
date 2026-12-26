"""Tells the desktop cat overlay what is happening in Discord.

The overlay polls GET /events?after=<seq>. It listens on localhost unless
CAT_HUB_HOST says otherwise, and never exposes names, messages or guilds.
"""
from __future__ import annotations

import logging
import os
import time
from collections import deque
from typing import Any

from aiohttp import web

logger = logging.getLogger("firooz.cat")

DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 8765


class CatHub:
    def __init__(self) -> None:
        # Starting from the clock keeps seq rising across bot restarts, so a
        # running overlay never has to notice that the bot went away.
        self._seq = int(time.time() * 1000)
        self._events: deque[dict[str, Any]] = deque(maxlen=50)
        self._runner: web.AppRunner | None = None

    def publish(self, kind: str, **data: int) -> None:
        self._seq += 1
        self._events.append({"seq": self._seq, "kind": kind, **data})

    def since(self, after: int | None) -> dict[str, Any]:
        """Events newer than after. A first call (None) replays nothing."""
        events = [] if after is None else [e for e in self._events if e["seq"] > after]
        return {"seq": self._seq, "events": events}

    def make_app(self) -> web.Application:
        app = web.Application()
        app.router.add_get("/events", self._handle_events)
        return app

    async def _handle_events(self, request: web.Request) -> web.Response:
        raw = request.query.get("after")
        try:
            after = int(raw) if raw is not None else None
        except ValueError:
            raise web.HTTPBadRequest(text="after must be a number")
        return web.json_response(self.since(after))

    async def start(self) -> None:
        host = os.environ.get("CAT_HUB_HOST", DEFAULT_HOST)
        port = int(os.environ.get("CAT_HUB_PORT", DEFAULT_PORT))
        self._runner = web.AppRunner(self.make_app(), access_log=None)
        await self._runner.setup()
        try:
            await web.TCPSite(self._runner, host, port).start()
            logger.info("Cat overlay hub on http://%s:%d", host, port)
        except OSError as exc:
            # The in-channel cats still work without the overlay.
            logger.warning("Cat overlay hub could not start on %s:%d: %s", host, port, exc)
            await self.stop()

    async def stop(self) -> None:
        if self._runner is not None:
            await self._runner.cleanup()
            self._runner = None

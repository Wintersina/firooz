from __future__ import annotations

import asyncio
from unittest.mock import AsyncMock, MagicMock

import pytest
from aiohttp.test_utils import TestClient, TestServer

from firooz.cat_hub import CatHub
from firooz.cogs import cat as cat_module
from firooz.cogs.cat import ASSETS, GIFS, MAX_CHANNELS, CatCog, pick_channels


def _channel(can_send: bool = True, author_can_see: bool = True) -> MagicMock:
    channel = MagicMock()
    channel.sent = []

    async def send(*args: object, **kwargs: object) -> MagicMock:
        message = MagicMock(delete=AsyncMock())
        if "file" in kwargs:
            channel.sent.append(message)
        return message

    channel.send = AsyncMock(side_effect=send)
    channel.bot_perms = MagicMock(view_channel=True, send_messages=can_send, attach_files=True)
    channel.author_perms = MagicMock(view_channel=author_can_see, send_messages=True)
    return channel


def _ctx(channels: list[MagicMock]) -> MagicMock:
    ctx = MagicMock()
    ctx.guild.id = 1
    ctx.guild.text_channels = channels
    ctx.channel = channels[0]
    ctx.send = AsyncMock()
    for channel in channels:
        channel.permissions_for = lambda who, c=channel: (
            c.bot_perms if who is ctx.guild.me else c.author_perms
        )
    return ctx


@pytest.fixture
def cog(monkeypatch: pytest.MonkeyPatch) -> CatCog:
    monkeypatch.setattr(cat_module, "ROUND_SECONDS", 0.01)
    return CatCog(MagicMock(), CatHub())


def test_every_gif_exists() -> None:
    for gif in GIFS:
        assert (ASSETS / f"{gif}.gif").stat().st_size > 0


def test_pick_channels_skips_unusable_and_private() -> None:
    here, ok = _channel(), _channel()
    ctx = _ctx([here, ok, _channel(can_send=False), _channel(author_can_see=False)])
    assert pick_channels(ctx.guild, ctx.author, here) == [here, ok]


def test_pick_channels_is_capped() -> None:
    channels = [_channel() for _ in range(20)]
    ctx = _ctx(channels)
    assert len(pick_channels(ctx.guild, ctx.author, channels[0])) == MAX_CHANNELS


async def test_catstop_removes_every_cat_message(cog: CatCog) -> None:
    channels = [_channel(), _channel()]
    ctx = _ctx(channels)
    await cog.unleash.callback(cog, ctx, 30)
    task = cog.takeovers[1]
    await asyncio.sleep(0.05)
    await cog.catstop.callback(cog, ctx)
    await asyncio.gather(task, return_exceptions=True)

    for channel in channels:
        assert len(channel.sent) > 1
        for message in channel.sent:
            message.delete.assert_awaited_once()
    assert cog.takeovers == {}


async def test_instant_catstop_does_not_get_stuck(cog: CatCog) -> None:
    ctx = _ctx([_channel()])
    await cog.unleash.callback(cog, ctx, 30)
    task = cog.takeovers[1]
    await cog.catstop.callback(cog, ctx)
    await asyncio.gather(task, return_exceptions=True)
    assert cog.takeovers == {}


async def test_takeover_ends_by_itself(cog: CatCog, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(cat_module, "MIN_SECONDS", 0)
    channel = _channel()
    await cog._takeover(1, [channel], 0.05)  # type: ignore[arg-type]
    assert channel.sent
    for message in channel.sent:
        message.delete.assert_awaited_once()


async def test_second_unleash_is_refused_then_cools_down(cog: CatCog) -> None:
    ctx = _ctx([_channel()])
    await cog.unleash.callback(cog, ctx, 30)
    task = cog.takeovers[1]
    await cog.unleash.callback(cog, ctx, 30)
    assert "already loose" in ctx.send.call_args[0][0]
    await asyncio.sleep(0.02)
    task.cancel()
    await asyncio.gather(task, return_exceptions=True)
    await cog.unleash.callback(cog, ctx, 30)
    assert "napping" in ctx.send.call_args[0][0]
    assert cog.takeovers == {}


async def test_hub_serves_only_new_events() -> None:
    hub = CatHub()
    hub.publish("pet")
    async with TestClient(TestServer(hub.make_app())) as client:
        first = await (await client.get("/events")).json()
        assert first["events"] == []
        hub.publish("unleash", seconds=30, cats=8)
        new = await (await client.get("/events", params={"after": first["seq"]})).json()
        assert [e["kind"] for e in new["events"]] == ["unleash"]
        assert (await client.get("/events", params={"after": "x"})).status == 400

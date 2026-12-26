from __future__ import annotations

import asyncio
import logging
import random
import time
from pathlib import Path

import discord
from discord.ext import commands

from firooz.cat_hub import CatHub

logger = logging.getLogger("firooz.cat")

ASSETS = Path(__file__).resolve().parents[3] / "assets" / "cat" / "zaytoon" / "gifs"
GIFS = (
    "run_right", "run_left", "sleep", "yawn", "lick", "wash", "scratch", "bat", "meow", "roll",
)

MIN_SECONDS = 10
MAX_SECONDS = 60
MAX_CHANNELS = 4
OVERLAY_CATS = 8
ROUND_SECONDS = 6
COOLDOWN_SECONDS = 120

PET_LINES = (
    "purrs like a tiny engine.",
    "allows it. For now.",
    "leans in, then bites you a little.",
    "shows you his belly. It is a trap.",
)
FEED_LINES = (
    "inhales it and acts like it was never fed.",
    "sniffs it, walks away, comes back, eats it.",
    "is now your best friend for four minutes.",
    "would like to speak to the chef.",
)


def cat_file(gif: str) -> discord.File:
    return discord.File(ASSETS / f"{gif}.gif", filename=f"zaytoon_{gif}.gif")


def pick_channels(
    guild: discord.Guild, author: discord.Member, current: discord.abc.Messageable,
) -> list[discord.abc.Messageable]:
    """The current channel plus random ones that both the cat and the author can post in."""
    others = []
    for channel in guild.text_channels:
        if channel == current:
            continue
        mine = channel.permissions_for(guild.me)
        theirs = channel.permissions_for(author)
        if (
            mine.view_channel and mine.send_messages and mine.attach_files
            and theirs.view_channel and theirs.send_messages
        ):
            others.append(channel)
    return [current, *random.sample(others, min(len(others), MAX_CHANNELS - 1))]


class CatCog(commands.Cog, name="Cat"):
    """Zaytoon wanders the channels, and the desktop overlay if it is running."""

    def __init__(self, bot: commands.Bot, hub: CatHub) -> None:
        self.bot = bot
        self.hub = hub
        self.takeovers: dict[int, asyncio.Task[None]] = {}
        self._ready_at: dict[int, float] = {}

    async def cog_load(self) -> None:
        await self.hub.start()

    async def cog_unload(self) -> None:
        tasks = list(self.takeovers.values())
        for task in tasks:
            task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        await self.hub.stop()

    @commands.command(name="unleash")  # type: ignore[arg-type]
    @commands.guild_only()
    async def unleash(self, ctx: commands.Context[commands.Bot], seconds: int = 30) -> None:
        """Zaytoon takes over the server. Try: !unleash 60"""
        assert ctx.guild is not None
        guild_id = ctx.guild.id
        if guild_id in self.takeovers:
            await ctx.send("The cats are already loose. `!catstop` calls them off.")
            return
        wait = self._ready_at.get(guild_id, 0.0) - time.monotonic()
        if wait > 0:
            await ctx.send(f"The cats are napping. Try again in {int(wait) + 1}s.")
            return

        seconds = max(MIN_SECONDS, min(MAX_SECONDS, seconds))
        channels = pick_channels(ctx.guild, ctx.author, ctx.channel)  # type: ignore[arg-type]
        task = asyncio.create_task(self._takeover(guild_id, channels, seconds))
        self.takeovers[guild_id] = task
        # Not in _takeover's finally: a task cancelled before it starts never gets there.
        task.add_done_callback(lambda _: self.takeovers.pop(guild_id, None))
        self.hub.publish("unleash", seconds=seconds, cats=OVERLAY_CATS)
        await ctx.send(f"🐈 **The cats are out.** {seconds} seconds. Good luck.")
        logger.info("[#%s] %s unleashed cats for %ds", ctx.channel, ctx.author, seconds)

    @commands.command(name="catstop")  # type: ignore[arg-type]
    @commands.guild_only()
    async def catstop(self, ctx: commands.Context[commands.Bot]) -> None:
        """Call the cats off."""
        assert ctx.guild is not None
        task = self.takeovers.get(ctx.guild.id)
        if task is None:
            await ctx.send("No cats on the loose.")
            return
        task.cancel()
        self.hub.publish("stop")
        await ctx.send("The cats wander off like it was their idea.")

    @commands.command(name="pet")  # type: ignore[arg-type]
    async def pet(self, ctx: commands.Context[commands.Bot]) -> None:
        """Pet Zaytoon."""
        self.hub.publish("pet")
        await self._reply(ctx, "roll", random.choice(PET_LINES))

    @commands.command(name="feed")  # type: ignore[arg-type]
    async def feed(self, ctx: commands.Context[commands.Bot]) -> None:
        """Feed Zaytoon."""
        self.hub.publish("feed")
        await self._reply(ctx, "lick", random.choice(FEED_LINES))

    @commands.command(name="callcat")  # type: ignore[arg-type]
    async def callcat(self, ctx: commands.Context[commands.Bot]) -> None:
        """Call Zaytoon to this channel."""
        self.hub.publish("call")
        await self._reply(ctx, random.choice(("run_right", "run_left")), "came running.")

    async def _reply(self, ctx: commands.Context[commands.Bot], gif: str, line: str) -> None:
        try:
            await ctx.send(f"*Zaytoon {line}*", file=cat_file(gif))
        except discord.Forbidden:
            await ctx.send(f"*Zaytoon {line}* (Give me **Attach Files** and you'll see it.)")

    async def _takeover(
        self, guild_id: int, channels: list[discord.abc.Messageable], seconds: int,
    ) -> None:
        """Move a cat around each channel, then remove every cat message."""
        cats: dict[int, discord.Message] = {}
        try:
            ends = time.monotonic() + seconds
            while (left := ends - time.monotonic()) > 0:
                await asyncio.gather(
                    *(self._move_cat(i, channel, cats) for i, channel in enumerate(channels))
                )
                await asyncio.sleep(min(ROUND_SECONDS, max(0.0, left)))
        finally:
            self._ready_at[guild_id] = time.monotonic() + COOLDOWN_SECONDS
            await asyncio.gather(*(self._remove(m) for m in cats.values()))

    async def _move_cat(
        self, slot: int, channel: discord.abc.Messageable, cats: dict[int, discord.Message],
    ) -> None:
        old = cats.get(slot)
        try:
            # silent: a cat should never ping anyone's phone
            cats[slot] = await channel.send(
                file=cat_file(random.choice(GIFS)), silent=True,
            )
        except discord.HTTPException as exc:
            logger.warning("Cat could not enter #%s: %s", channel, exc)
            return
        if old is not None:
            await self._remove(old)

    async def _remove(self, message: discord.Message) -> None:
        try:
            await message.delete()
        except discord.HTTPException as exc:
            logger.warning("Could not remove a cat message: %s", exc)


async def setup(bot: commands.Bot) -> None:
    await bot.add_cog(CatCog(bot, CatHub()))

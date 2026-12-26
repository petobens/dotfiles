"""Defer Postgres MCP tunnel setup and AWS login until a database tool runs."""

import asyncio
import json
import os
import sys
from typing import NoReturn

from postgres_mcp import main, server

tunnel = sys.argv.pop(1)
db = server.db_connection
get_sql_driver = server.get_sql_driver
tunnel_task: asyncio.Task[None] | None = None


async def skip_startup_connect(connection_url: str | None = None) -> NoReturn:
    """Save the connection URL without contacting AWS during startup."""
    db.connection_url = connection_url
    # Later connections use the original method again
    del db.pool_connect
    raise ValueError("The connection opens on the first query")


async def open_tunnel() -> None:
    """Keep the first unlock's settings for reconnects, even if AWS fails."""
    proc = await asyncio.create_subprocess_exec(
        tunnel, "--open", stdout=asyncio.subprocess.PIPE
    )
    settings, _ = await proc.communicate()
    if settings:
        os.environ.update(json.loads(settings))
    if proc.returncode:
        raise ValueError("Could not open the Internal Data tunnel")


async def open_tunnel_first() -> server.SqlDriver | server.SafeSqlDriver:
    """Open the tunnel before tools start their 30-second query timeout.

    Otherwise a slow browser login would make the first query time out.
    """
    global tunnel_task  # noqa: PLW0603 - one tunnel per MCP server
    if not db.is_valid:
        # Share one unlock attempt, even if it fails or one query is cancelled
        if tunnel_task is None or tunnel_task.done():
            tunnel_task = asyncio.create_task(open_tunnel())
        await asyncio.shield(tunnel_task)
    return await get_sql_driver()


db.pool_connect = skip_startup_connect  # ty: ignore[invalid-assignment]
server.get_sql_driver = open_tunnel_first  # ty: ignore[invalid-assignment]
sys.exit(main())

"""Read-only wire test against the running Omarchy shell, including an install preview."""

import asyncio
import os
import sys
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client


async def main():
    script = (
        Path(sys.argv[1])
        if len(sys.argv) > 1
        else Path(__file__).resolve().parents[1] / "plugin/server.py"
    )
    # Keep this read-only test on the invoking desktop even with other sessions.
    keys = ("WAYLAND_DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "XDG_RUNTIME_DIR")
    server = StdioServerParameters(
        command=sys.executable,
        args=["-B", str(script)],
        env={key: os.environ[key] for key in keys if key in os.environ},
    )
    async with (
        stdio_client(server) as (read, write),
        ClientSession(read, write) as client,
    ):
        await client.initialize()
        tools = await client.list_tools()
        assert {tool.name for tool in tools.tools} == {"browse", "manage_plugin"}

        async def call(name, **args):
            data = await client.call_tool(name, args)
            assert not data.isError, data.content
            assert data.structuredContent is not None
            return data.structuredContent

        local = await call("browse", scope="installed", limit=1)
        listed = await call("browse", scope="install", query="clock", limit=1)
        row = listed["rows"][0]
        preview = await call("manage_plugin", action="install", plugin_id=row["id"])
        assert preview["revision"] == row["revision"] and preview["before"] is None
        assert (
            await client.call_tool(
                "manage_plugin",
                {"action": "install", "plugin_id": "../oops", "apply": True},
            )
        ).isError
        print(
            f"MCP discovery, {local['total']} local plugins, {listed['total']} clock results, preview and ID rejection passed."
        )


if __name__ == "__main__":
    asyncio.run(main())

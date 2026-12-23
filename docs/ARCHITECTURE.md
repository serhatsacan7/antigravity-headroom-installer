# How it works, and where it stops

Checked against Headroom 0.46.0.

```
Antigravity agent
   |  calls a tool (MCP over stdio)
   v
headroom mcp serve            started by Antigravity from ~/.gemini/config/mcp_config.json
   |-- headroom_compress      compresses inside this process, keeps the original in a local store
   |-- headroom_retrieve      returns the original by hash: local store first, then the proxy
   |-- headroom_stats         this session's numbers, plus the proxy's if it answers
   v
Headroom proxy, 127.0.0.1:8787   kept running by a LaunchAgent, or your existing one

Antigravity model requests ----> Google    (never pass through any of the above)
```

## What each part does

- **MCP server.** Antigravity starts it. Compression happens here, not in the proxy.
- **Proxy.** For these tools it is a second place to look for originals and a source of statistics. Compression keeps working without it. If other tools on your Mac, such as Claude Code, send their traffic through the same proxy, `headroom_stats` includes their numbers.
- **Rules in `GEMINI.md`.** They tell the agent when to call the tools and when not to. They are instructions, not enforcement.

## Limits

- **The agent decides.** Nothing is compressed unless it calls the tool. How often it follows the rules has not been measured.
- **Calling the tool costs tokens.** The agent passes the full content as an argument, and that text stays in the conversation. A gain is only possible when the compressed version replaces the original in later work, such as a notes file or a handoff.
- **Small or irregular content may not shrink.** Headroom then returns it unchanged.
- **Originals expire.** By default after about an hour. After that, read the source again.
- **Total Antigravity token use has not been benchmarked.** See the [verification evidence](VERIFICATION_EVIDENCE.md) for what was checked and what is pending.

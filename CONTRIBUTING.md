# Contributing

Bug reports, setup reports, documentation fixes and pull requests are welcome.

## Useful right now

The README lists what is [not tested](README.md#not-tested). Reports on these help most:

- The LaunchAgent after a logout or restart
- macOS 14 and older
- Headroom versions other than the ones in the compatibility table
- How often the Antigravity agent actually follows the rules in `GEMINI.md`
- Total token use on the same task, with and without the tools

A report that something did not help is as useful as one that it did.

## Reporting a problem

Open a bug report and include the output of `./doctor.sh`. Remove anything private first: it prints local paths, which contain your user name. Never paste `mcp_config.json` unredacted, because other MCP servers may keep API keys there.

Problems in Headroom itself belong in the [Headroom repository](https://github.com/headroomlabs-ai/headroom/issues).

## Changing the code

You need macOS and Python 3.8+. There are no other dependencies for the main test suite.

```zsh
python3 tests/run_tests.py                     # temporary HOME folders, fake launchctl and headroom
python3 tests/run_tests.py language            # only tests whose name contains "language"
tests/integration.sh ~/.local/bin/headroom     # real launchd and headroom, separate label and port
```

Neither command touches your own Antigravity or Headroom setup.

| Path | Contents |
|---|---|
| `install.sh`, `doctor.sh`, `uninstall.sh` | The three commands |
| `lib/common.zsh` | Shared shell code, versions and paths |
| `lib/config.py` | Edits to `mcp_config.json` and `GEMINI.md`, and the health checks |
| `templates/` | The agent rules, in English and Turkish |

For a pull request:

- Open an issue first if the change is large.
- Add or update a test when behaviour changes.
- Say what you ran, and what you did not test.
- Keep these guarantees: other MCP servers and user text are never changed, a failed install rolls back, and uninstall removes only what was added.
- Do not claim token savings without a measurement others can repeat.

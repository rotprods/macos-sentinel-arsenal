# MCP Zombie Killer

Reports orphaned `node`/`mcp` processes that run too long and consume too much CPU.

## What it does

- Scans for processes matching `node`, `mcp`, `mcp-server`, `npm`, or `npx`.
- Targets processes older than 4 hours and using at least 5% CPU.
- Only logs and notifies by default. The LaunchAgent runs in this mode.
- With `--apply`, sends `TERM`, waits 2 seconds, then `KILL` if the same process is still alive.

## Protected processes

Add one text per line to `~/.local/share/sentinel-arsenal/zombie-allowlist.txt`. A process whose command contains that text is never signalled. Use plain ASCII text: for a path with accents, use the part without them. The script stops if it cannot read or use the list. Lines starting with `#` are ignored.

```bash
echo "my-agent/server.js" >> ~/.local/share/sentinel-arsenal/zombie-allowlist.txt
./scripts/mcp-zombie-killer.sh            # report
./scripts/mcp-zombie-killer.sh --apply    # terminate
```

## Tuning

Set environment variables in the LaunchAgent plist or in your shell:

- `MAX_CPU` — minimum CPU percentage (default `5.0`).
- `MAX_AGE_MIN` — minimum age in minutes (default `240`).

## Logs

```bash
tail -f ~/.local/share/sentinel-arsenal/logs/mcp-zombie-killer.log
```

# WorkstationSetup

Single-host (WSL/Linux) Mode L setup for the FinnancialDaemon stack:
loopback-only services on `127.0.0.1:8701-8708` (decision
D-2026-12-26-29), CLIs on PATH via `~/.local/bin` symlinks (D-31),
daemon supervision with nohup + pidfiles, no systemd (D-32), and a
local PostgreSQL+TimescaleDB (D-27).

## Layout

    setup.sh                  installer (preflight + link + config + render)
    scripts/finn-supervisor.sh  start|stop|status the daemons
    README.md                 this file

## Quickstart

    ./setup.sh --check        # dry run: preflight only, writes nothing
    ./setup.sh                # real run
    scripts/finn-supervisor.sh start
    scripts/finn-supervisor.sh status
    scripts/finn-supervisor.sh stop

## What `setup.sh` does

1. Preflight: `id` (refuses root), `python3` on PATH, and ports
   8701-8708 free on `127.0.0.1` (busy ports abort the run).
2. Symlinks the component venv CLIs into `~/.local/bin`:
   `eventhub`, `datafeeder`, `newsfeeder` (their repos' `.venv/bin`),
   plus `finn` and `analysts` (`Analysts/.venv/bin`). Component checkouts
   live under `$FINN_REPO_ROOT` (default
   `/home/<user>/FinnancialDaemon`).
3. Writes `$FINN_HOME/config.json` (`FINN_HOME` defaults to `~/.finn`)
   with `mode: "L"` and loopback bases; an existing differing file is
   never overwritten. Also creates `$FINN_HOME/{secrets,run,logs}`
   (`secrets` mode 700).
4. References the local PostgreSQL+TimescaleDB install (D-27):
   `InfraSetup` branch `origin/postgres-timescaledb-setup`, scripts
   `postgres/install_ubuntu.sh`, `configure.sh`, `create_db.sh`.
   Soft check only; it never installs anything.
5. Renders the Operator workspace with
   `Analysts/deploy/render_operator.sh DEST FINN_BIN FINN_HOME`
   (DEST defaults to `$FINN_HOME/operator`; conflicts are refused
   unless the render script is given `--force`).

`./setup.sh --check` runs the same preflight and prints every action
it would take without writing anything (the render step runs with its
own `--check`). Exit 0 means the real run would proceed.

## Ports (mode L, loopback only)

| Port | Service          | Port | Service    |
|------|------------------|------|------------|
| 8701 | NewsFeeder       | 8705 | Screener   |
| 8702 | EventHub notify  | 8706 | Desk       |
| 8714 | local hub (priv) |      |            |
| 8703 | DataFeeder       | 8707 | Registrar  |
| 8704 | EventHub         | 8708 | Predictor  |

`localhub` (8714) is the private EventHub instance in this single-host
range; `eventhub` (8704) is the hub. Both come from the EventHub venv.

## Supervisor

`scripts/finn-supervisor.sh {start|stop|status}` manages the daemons
that have a local venv (`localhub`, `eventhub`, `newsfeeder`,
`datafeeder`) via `nohup ... run` with pidfiles in `$FINN_HOME/run` and
logs in `$FINN_HOME/logs`. Start order is localhub, eventhub,
newsfeeder, datafeeder; stop is reversed. `status` exits 0 when all
are running, 3 otherwise. Stop sends SIGTERM and waits (never
SIGKILL); a daemon that ignores it is reported and left alone.

## Tests

    bash -n setup.sh scripts/finn-supervisor.sh
    shellcheck setup.sh scripts/finn-supervisor.sh   # if installed
    ./setup.sh --check                               # rc 0, writes nothing

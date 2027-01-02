"""Runs MT5's Strategy Tester from the command line. MT5 must be closed first.

    python tools/backtest/run_mt5.py news             export news history
    python tools/backtest/run_mt5.py unit             run the unit tests inside MT5
    python tools/backtest/run_mt5.py assistant        test the risk assistant on real MT5 trades
    python tools/backtest/run_mt5.py smoke            all strategies, 2022, real limits
    python tools/backtest/run_mt5.py bars             export 1-minute prices for cr_model.py
    python tools/backtest/run_mt5.py grid A           every setting of A (or B, C, D)
    python tools/backtest/run_mt5.py final  --use A [--set Input=value ...]
    python tools/backtest/run_mt5.py holdout --use A [--set ...]     ONCE only

Add --ticks to use real ticks (slow) instead of 1-minute prices, and --dry-run
to see the files without starting MT5. MT5 logs in to its last account by
itself. Tests do not place orders on that account.
"""
import argparse
import csv
import os
import subprocess
import sys
import tempfile
import time
from datetime import date, datetime
from pathlib import Path

import protocol as P
from analyse import COMMON, load, parse_settings

REPO = Path(__file__).resolve().parents[2]
TERMINAL = Path(r"C:\Program Files\MetaTrader 5\terminal64.exe")
RUNS = REPO / "results" / "runs.csv"
NEWS = COMMON.parent / "ForexEA_news_history.csv"
MARKETS = 8                  # in ExportBars.mq5
EXPORT_FROM = {5: date(2018, 1, 1), 7: date(2018, 1, 1)}     # indices have only daily bars before, which stalls the tester


def data_folder():
    """The MT5 data folder that belongs to TERMINAL."""
    root = Path(os.environ["APPDATA"]) / "MetaQuotes/Terminal"
    for origin in root.glob("*/origin.txt"):
        text = origin.read_bytes().decode("utf-16").strip()
        if Path(text) == TERMINAL.parent:
            return origin.parent
    raise SystemExit("MT5 data folder not found")


def terminal_running():
    out = subprocess.run(["tasklist", "/FI", "IMAGENAME eq terminal64.exe", "/NH"], capture_output=True, text=True)
    return "terminal64.exe" in out.stdout.lower()


def number(v):
    return str(int(v)) if float(v).is_integer() else str(v)


def set_file(label, use, overrides, sweep, point=None):
    values = {"InpSignalsOnly": "false", "InpTestLabel": label, "InpCommissionPerLot": P.COMMISSION_PER_LOT}
    values.update({name: "true" if s in use else "false" for s, name in P.SWITCH.items()})
    lines = []
    if sweep:
        # Seen without the total halt, so each year's trades do not depend on earlier years
        values.update({"InpThrottleDdPct": 49, "InpHaltDdPct": 50})
        for name, (start, step, stop) in P.GRIDS[use].items():
            if point:
                values[name] = number(point[name])
                continue
            lines.append(f"{name}={number(start)}||{number(start)}||{number(step)}||{number(stop)}||Y")
    for s in use:
        values.update(P.EXTRA_INPUTS.get(s, {}))
    values.update(overrides)
    lines += [f"{k}={v}" for k, v in values.items()]
    return "\r\n".join(lines) + "\r\n"


def tester_ini(set_name, period, optimise, model, deposit=10000, expert="ForexEA", chart="H1"):
    keys = {
        "Expert": "atom-forex-ea\\Experts\\" + expert, "ExpertParameters": set_name,
        "Symbol": "EURUSD", "Period": chart, "Model": model, "ExecutionMode": 0,
        "Optimization": 1 if optimise else 0, "OptimizationCriterion": 6,
        "FromDate": period[0].strftime("%Y.%m.%d"), "ToDate": period[1].strftime("%Y.%m.%d"),
        "ForwardMode": 0, "Deposit": deposit, "Currency": "USD", "Leverage": "1:30",
        "UseLocal": 1, "UseRemote": 0, "UseCloud": 0,      # cloud agents cost money
        "Visual": 0, "ShutdownTerminal": 1,
    }
    return "[Tester]\r\n" + "".join(f"{k}={v}\r\n" for k, v in keys.items())


def script_ini(script):
    return f"[StartUp]\r\nScript=atom-forex-ea\\Scripts\\{script}\r\nSymbol=EURUSD\r\nPeriod=H1\r\nShutdownTerminal=1\r\n"


def start(ini, hours):
    if terminal_running():
        raise SystemExit("MT5 is open. Close it first; this tool will not close it for you.")
    path = Path(tempfile.mkdtemp(prefix="forexea_")) / "run.ini"
    path.write_bytes(ini.encode("utf-16"))       # write_text would double the line endings
    began = time.time()
    subprocess.run([str(TERMINAL), f"/config:{path}"], timeout=hours * 3600)
    return time.time() - began


def show_logs(folder, since, words):
    """Prints matching lines from logs written since `since`."""
    for log in sorted(folder.rglob("*.log")):
        if log.stat().st_mtime < since:
            continue
        for line in log.read_bytes().decode("utf-16", "replace").splitlines():
            if any(w in line for w in words):
                print("  " + line)


def missing(points, done):
    return [p for p in points if tuple(float(v) for v in p.values()) not in done]


def holdout_used():
    """A run that produced no results showed nothing, so it does not count."""
    if not RUNS.exists():
        return False
    with RUNS.open(encoding="utf-8") as f:
        return any(r["kind"] == "holdout" and r["files"] != "0" for r in csv.DictReader(f))


def record(row):
    RUNS.parent.mkdir(exist_ok=True)
    new = not RUNS.exists()
    with RUNS.open("a", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, ["label", "kind", "use", "from", "to", "model", "overrides", "commit", "files", "minutes"])
        if new:
            w.writeheader()
        w.writerow(row)


def commit():
    def git(*a):
        return subprocess.run(["git", *a], cwd=REPO, capture_output=True, text=True).stdout.strip()
    return git("rev-parse", "--short", "HEAD") + ("+changes" if git("status", "--porcelain", "Experts", "Include") else "")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("kind", choices=["news", "unit", "assistant", "bars", "smoke", "grid", "final", "holdout"])
    ap.add_argument("strategy", nargs="?", choices=["A", "B", "C", "D"])
    ap.add_argument("--use", default="", help="strategies to switch on, e.g. A or AB")
    ap.add_argument("--set", action="append", default=[], metavar="Input=value")
    ap.add_argument("--ticks", action="store_true")
    ap.add_argument("--market", type=int, choices=range(MARKETS), help="bars: only this one, numbered as in ExportBars.mq5")
    ap.add_argument("--one-by-one", action="store_true", help="grid without parallel tests; saves memory")
    ap.add_argument("--resume", metavar="LABEL", help="run only the settings missing from an earlier --one-by-one grid")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--hours", type=float, default=12)
    a = ap.parse_args()
    data, began = data_folder(), time.time()

    if a.kind in ("news", "unit"):
        scripts = [r"Tools\ExportNews"] if a.kind == "news" else [r"Tests\TestRiskMath", r"Tests\TestStrategy"]
        for s in scripts:
            if a.dry_run:
                print(script_ini(s))
            else:
                start(script_ini(s), 1)
        if not a.dry_run:
            show_logs(data / "MQL5/Logs", began, ["(EURUSD,H1)"])
        return

    if a.kind == "assistant":
        # EURUSD fell a full cent on the first day, which trips the daily limit
        ini = tester_ini("", (date(2022, 1, 3), date(2022, 1, 8)), False, 1, 100000, r"Tests\TestAssistant")
        if a.dry_run:
            print(ini)
            return
        start(ini, 1)
        agents = data.parents[1] / "Tester" / data.name
        show_logs(agents, began, ["ok: ", "FAILED: ", "AssistantTest: ", "critical", "OnInit returns"])
        return

    if a.kind == "bars":
        # Stops before the holdout. A first run downloads up to 20 MB a year per market
        first, last = (a.market, a.market) if a.market is not None else (0, MARKETS - 1)
        settings = f"InpMarket={first}||{first}||1||{last}||{'Y' if last > first else 'N'}\r\n"
        period = (EXPORT_FROM.get(a.market, P.DEV[0]), P.DEV[1])
        ini = tester_ini("bars.set", period, last > first, 2, expert=r"Tests\ExportBars", chart="M1")
        if a.dry_run:
            print(ini + "\n" + settings)
            return
        profile = data / "MQL5/Profiles/Tester"
        profile.mkdir(parents=True, exist_ok=True)
        (profile / "bars.set").write_bytes(settings.encode("utf-16"))
        start(ini, 1)
        for f in sorted((COMMON.parent / "ForexEA_bars").glob("*.bin")):
            if f.stat().st_mtime >= began:
                print(f"{f.stem}: {f.stat().st_size // 40} bars")
        return

    if a.kind == "grid" and not a.strategy:
        ap.error("grid needs A, B, C or D")
    if a.kind in ("final", "holdout") and (not a.use or set(a.use) - set("ABCD")):
        ap.error(f"{a.kind} needs --use with A, B, C and/or D")
    if a.kind == "holdout" and holdout_used():
        raise SystemExit("The holdout has already been opened (results/runs.csv). It is good for one use only.")
    if not NEWS.exists() and not a.dry_run:
        raise SystemExit("No news history yet: run `run_mt5.py news` first")
    overrides = dict(s.split("=", 1) for s in a.set)
    for name in overrides:
        if f" {name} " not in (REPO / "Include/ForexEA/Config.mqh").read_text(encoding="utf-8"):
            ap.error(f"unknown input {name}")

    use = {"grid": a.strategy, "smoke": "ABC"}.get(a.kind, a.use)
    if a.kind == "smoke" and a.use:
        use = a.use
    period = {"smoke": (P.DEV[0].replace(year=2022), P.DEV[1].replace(year=2022)), "holdout": P.HOLDOUT}.get(a.kind, P.dev_period(use))
    label = f"{a.kind}-{use}-{datetime.now():%Y%m%d-%H%M%S}"
    if a.resume:
        if a.kind != "grid" or not a.resume.startswith(f"grid-{use}-"):
            ap.error("--resume needs `grid` with the same strategy")
        label, a.one_by_one = a.resume, True
    model, sweep = 4 if a.ticks else 1, a.kind == "grid"
    deposit = max(P.DEPOSIT.get(s, 10000) for s in use)
    # D loads 8 markets, too much memory for a dozen tests at once: one at a time
    points = P.grid_points(use) if sweep and a.one_by_one else [None]
    if a.resume:
        points = missing(points, {parse_settings(load(f).settings)[1] for f in COMMON.glob(f"{label}__*.csv")})
        if not points:
            raise SystemExit("Nothing is missing")
    jobs = [(set_file(label, use, overrides, sweep, pt), tester_ini(label + ".set", period, sweep and pt is None, model, deposit)) for pt in points]
    settings, ini = jobs[0]
    if a.dry_run:
        print(ini + "\n" + settings)
        return
    if terminal_running():
        raise SystemExit("MT5 is open. Close it first; this tool will not close it for you.")
    profile = data / "MQL5/Profiles/Tester"
    profile.mkdir(parents=True, exist_ok=True)

    row = {"label": label, "kind": a.kind, "use": use, "from": period[0], "to": period[1], "model": model,
           "overrides": " ".join(a.set), "commit": commit()}
    files, minutes = "started", 0
    try:
        for settings, ini in jobs:
            (profile / (label + ".set")).write_bytes(settings.encode("utf-16"))
            minutes += start(ini, a.hours) / 60
            if len(jobs) > 1:
                print(f"{len(list(COMMON.glob(f'{label}__*.csv')))} done, {minutes:.1f} minutes", flush=True)
        files = len(list(COMMON.glob(f"{label}__*.csv")))
    finally:
        record({**row, "files": files, "minutes": round(minutes, 1)})     # failures are recorded too
    expected = P.grid_size(use) if sweep else 1
    print(f"{label}: {files} of {expected} result files in {minutes:.1f} minutes")
    if files != expected:
        show_logs(data / "logs", began, ["Tester", "Startup"])
        show_logs(data / "Tester", began, ["error", "failed", "No news", "could not"])
        sys.exit(1)


if __name__ == "__main__":
    main()

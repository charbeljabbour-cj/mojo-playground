"""Render the measured comparison as Markdown and a self-contained HTML chart."""

from __future__ import annotations

import argparse
import json
import statistics
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = ("Mojo", "Rust")
LABELS = {
    "health": "HTTP health",
    "history": "Conversation history",
    "conversation": "Conversation JSON",
    "page": "Rendered chat page",
    "persist-message": "Persist message + demo reply",
}
CONDITIONS = {
    "clean-project-cache": "Fresh project cache",
    "unchanged": "Unchanged build command",
    "edited-module": "Edited reply module",
}


def median(rows: list[dict[str, Any]], field: str) -> float:
    return statistics.median(row[field] for row in rows)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("--directory", type=Path, default=ROOT / "docs")
    args = parser.parse_args()
    report = json.loads(args.input.read_text())
    args.directory.mkdir(parents=True, exist_ok=True)
    snapshot = args.directory / "mojo-vs-rust.json"
    snapshot.write_text(json.dumps(report, indent=2) + "\n")
    builds: list[dict[str, Any]] = []
    runtime: list[dict[str, Any]] = []
    lines = [
        "# Mojo versus Rust: the same chat app",
        "",
        f"Measured {report['date_utc']}. These are comparisons of the current custom implementations on a shared Linux server, not a general ranking of the languages.",
        "",
        "## Build time",
        "",
        f"Wall time in seconds; median of {report['settings']['trials']} trials, with observed minimum–maximum. Toolchain installation, dependency downloads, and building the load client are excluded. Both standard libraries are already supplied by installed toolchains.",
        "",
        "| Build condition | Mojo seconds | Rust seconds |",
        "| --- | ---: | ---: |",
    ]
    for condition, label in CONDITIONS.items():
        values = []
        for language in LANGUAGES:
            rows = [
                row
                for row in report["builds"]
                if row["language"] == language and row["condition"] == condition
            ]
            seconds = median(rows, "seconds")
            low = min(row["seconds"] for row in rows)
            high = max(row["seconds"] for row in rows)
            values.append(f"{seconds:.3f} ({low:.3f}–{high:.3f})")
            builds.append(
                {
                    "condition": condition,
                    "label": label,
                    "language": language,
                    "seconds": seconds,
                    "min": low,
                    "max": high,
                }
            )
        lines.append(f"| {label} | {' | '.join(values)} |")
    lines += [
        "",
        "Each trial copies the sources to a temporary workspace. The first build starts with an empty `MODULAR_CACHE_DIR` for Mojo and a fresh Cargo target directory. It leaves OS file caches and installed compiler/stdlib files warm. The second repeats the same build command. The third edits a used reply string in `chat_demo.mojo` / Rust `demo.rs` and rebuilds. Source copies and cache-directory creation are outside the timed command. Project caches are reused between these three conditions within each trial; they are never shared across trials.",
        "",
        "The unchanged row measures different command behavior: Cargo detects no changes and skips rustc, while `mojo build` still invokes the compiler and produces an executable. The project's Python build helper can also skip unchanged Mojo builds; that helper is not timed here. The Rust release profile disables incremental compilation, uses 16 codegen units and no LTO, and otherwise follows ordinary optimized release settings. This small reference app has no external Rust crates.",
        "",
        "Mojo command: `uv run --locked mojo build -O3 -I <workspace> <workspace>/examples/chat.mojo -o <workspace>/mojo-chat` with an isolated `MODULAR_CACHE_DIR`. Rust command: `cargo build --locked --release --bin rust-chat --manifest-path <workspace>/rust/Cargo.toml --target-dir <workspace>/rust-target` with `RUSTFLAGS='-C target-cpu=native'`. Mojo's default target uses the host CPU/features. Runtime binaries use those same optimization settings.",
        "",
        "See the [Mojo build reference](https://mojolang.org/nightly/docs/cli/build/), [Cargo profiles](https://doc.rust-lang.org/cargo/reference/profiles.html), and [rustc code generation options](https://doc.rust-lang.org/rustc/codegen-options/index.html) for the compiler settings.",
        "",
        "## HTTP performance",
        "",
        "Median of trial throughput and of trial p95 latency. All responses must succeed; the load client aborts on a non-200 response or an I/O error. Ranges and individual trials are in the JSON snapshot and chart. Latency includes the complete HTTP response and reconnects after the server's 100-request keep-alive limit; the first socket per client is connected before timing starts.",
        "",
        "| Workload | Clients | Mojo req/s | Rust req/s | Rust / Mojo | Mojo p95 ms | Rust p95 ms |",
        "| --- | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for workload, label in LABELS.items():
        for concurrency in (1, 8, 32):
            pair: dict[str, dict[str, Any]] = {}
            for language in LANGUAGES:
                rows = [
                    row
                    for row in report["runtime"]
                    if row["language"] == language
                    and row["workload"] == workload
                    and row["concurrency"] == concurrency
                ]
                value: dict[str, Any] = {
                    "language": language,
                    "workload": workload,
                    "label": label,
                    "concurrency": concurrency,
                }
                for field in (
                    "requests_per_second",
                    "p50_ms",
                    "p95_ms",
                    "p99_ms",
                    "server_cpu_percent",
                    "client_cpu_percent",
                    "rss_kib",
                ):
                    value[field] = median(rows, field)
                value["min"] = min(row["requests_per_second"] for row in rows)
                value["max"] = max(row["requests_per_second"] for row in rows)
                runtime.append(value)
                pair[language] = value
            m, r = pair["Mojo"], pair["Rust"]
            lines.append(
                f"| {label} | {concurrency} | {m['requests_per_second']:,.0f} | {r['requests_per_second']:,.0f} | {r['requests_per_second'] / m['requests_per_second']:.2f}× | {m['p95_ms']:.3f} | {r['p95_ms']:.3f} |"
            )
    env, settings = report["environment"], report["settings"]
    lines += [
        "",
        "## Matching work and measurement limits",
        "",
        "Both implementations have one nonblocking Linux `poll` event loop, 128 maximum connections, 100 requests per connection, and synchronous app handlers. They share HTML templates, CSS and JavaScript. Both reload and decode the entire URL-encoded store for each application request, apply the same validation, select history in the same order, and serialize matching JSON. Page rendering reads the same two template files per request. The Rust version intentionally retains the same UI branding so response bodies match byte for byte.",
        "",
        "Writes append a user message and deterministic local demo reply, serialize the full store to a temporary file, sync that file, then atomically rename it under a file lock. Both implementations use the same sequence, including reopening the temporary file before syncing. Neither syncs the parent directory. This benchmark does not establish crash-safe production persistence.",
        "",
        f"The seed contains {settings['seed_conversations']} conversations, two messages each, and {settings['seed_bytes']:,} bytes. Every trial resets to identical seed bytes. Read trials run for {settings['read_seconds']:g} second(s); writes use exactly {settings['write_requests_per_trial']} requests per trial so both versions perform equal work within the conversation size limit. Write p95 is a small-batch statistic; the full store grows during each batch. Connection mode is `{settings['connection_mode']}`. Trials alternate server execution order.",
        "",
        f"The native Rust load client runs on CPU cores {env['client_cpus']}; each server runs alone on CPU {env['server_cpu']}. These are distinct physical cores according to Linux topology. The helper reports server and client CPU use separately. CPU counters have 10 ms-scale resolution on this host, making short write-trial percentages coarse. The client is closed loop, with one outstanding request per connection; this does not measure latency under a fixed external arrival rate, browser rendering, TLS, authentication, model inference, databases, or multi-core server scaling.",
        "",
        "Loopback, warm files, small datasets, short trials, filesystem behavior, allocation/collection choices, stdlib differences, and other activity on the shared VM all affect these figures. Results compare these implementations and toolchains. The Rust reference follows the same architecture and data operations but is not an instruction-for-instruction translation. Neither implementation has been tuned based on these measurements. Use the observed trial ranges before drawing conclusions from small differences.",
        "",
        "## Environment and validation",
        "",
        f"- Mojo: `{env['mojo']}`.",
        f"- Rust: `{env['rust']}`.",
        f"- CPU: {env['cpu']}; allowed logical CPUs {env['allowed_cpus']}.",
        f"- Platform: `{env['platform']}`; load averages at completion: {env['load_average']}.",
        f"- Accessible cgroup CPU limit values: `{sorted(set(env['cpu_quota'].values()))}` (full hierarchy in raw JSON).",
        f"- Both implementations: {next(iter(report['correctness']['contracts'].values()))}",
        f"- {len(report['correctness']['byte_identical_responses'])} response/storage byte comparisons, including Unicode, escaping, literal template markers, follow-ups, renaming, and all four demo presets.",
        "- `make format`, `make check`, `make build`, Rust formatting, Ruff and ty passed. The normal Mojo check also covers the helpdesk contract and transport regressions.",
        "",
        "Reproduce with `make compare-rust`. Then run `uv run --locked python scripts/render_language_report.py build/mojo-vs-rust.json`. Rust is optional and pinned in `benchmarks/rust-chat/rust-toolchain.toml`; uv continues to manage the primary nightly Mojo app and Python development tools. Raw data and source SHA-256 hashes: [mojo-vs-rust.json](mojo-vs-rust.json). Interactive chart: [mojo-vs-rust.html](mojo-vs-rust.html).",
        "",
    ]
    (args.directory / "mojo-vs-rust.md").write_text("\n".join(lines))
    chart = HTML.replace(
        "/*DATA*/", json.dumps({"builds": builds, "runtime": runtime, "settings": settings})
    )
    (args.directory / "mojo-vs-rust.html").write_text(chart)
    print(f"Rendered comparison in {args.directory}")


HTML = """<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><style>
:root{color-scheme:light dark}body{margin:0;color:var(--foreground,light-dark(#202126,#ececef));font:14px var(--font-sans,system-ui,sans-serif)}*{box-sizing:border-box}section{margin-bottom:22px}h3{font-size:17px;margin:0 0 10px}.muted{color:var(--muted-foreground,light-dark(#666670,#a6a6b0));font-size:12px;line-height:1.5}label{display:inline-flex;align-items:center;gap:8px;margin:0 12px 10px 0}select{font:inherit;background:var(--secondary,light-dark(#eeeeef,#303139));color:var(--foreground,light-dark(#202126,#ececef));border:1px solid var(--border,light-dark(#dddddf,#42434b));border-radius:6px;padding:5px}table{width:100%;border-collapse:collapse;font-size:12px}td,th{text-align:right;padding:7px 4px;border-bottom:1px solid var(--border,light-dark(#dddddf,#42434b));font-variant-numeric:tabular-nums}td:first-child,th:first-child{text-align:left}th{font-weight:500;color:var(--muted-foreground,light-dark(#666670,#a6a6b0))}.legend{display:flex;gap:18px;margin-bottom:12px;font-size:12px}.dot{display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:6px}.mojo{background:var(--chart-1,#eaa17c)}.rust{background:var(--chart-2,#81b9ed)}.group{margin-bottom:13px}.label{font-size:12px;margin-bottom:5px}.barrow{display:flex;gap:8px;align-items:center;margin:4px 0;height:19px}.track{flex:1;background:var(--secondary,light-dark(#eeeeef,#303139));height:13px;border-radius:3px;overflow:hidden}.bar{height:13px;border-radius:3px;min-width:1px}.value{width:80px;text-align:right;font:12px var(--font-mono,monospace)}.range{font-size:11px;color:var(--muted-foreground,light-dark(#666670,#a6a6b0))}.scroll{overflow:auto}#runtime-chart{min-height:300px}#build-chart{min-height:180px}@media(max-width:450px){td,th{padding:6px 3px;font-size:10px}.value{width:70px}}
</style></head><body><section><div class="legend"><span><i class="dot mojo"></i>Mojo nightly</span><span><i class="dot rust"></i>Rust 1.99.1</span></div><h3>Chat app throughput</h3><label>Concurrent clients <select id="clients"><option>1</option><option selected>8</option><option>32</option></select></label><label>Measure <select id="metric"><option value="requests_per_second">Requests / second</option><option value="p95_ms">p95 latency · ms</option></select></label><div id="runtime-chart"></div><div class="scroll"><table><thead><tr><th>Workload</th><th>Mojo req/s</th><th>Rust req/s</th><th>Rust / Mojo</th><th>p95 ms<br>Mojo / Rust</th></tr></thead><tbody id="rows"></tbody></table></div><p class="muted"><span id="trial-label"></span>. Hover over bars for observed throughput ranges and CPU use. <span id="mode-label"></span>, loopback, one server core; 30 stored conversations. <span id="duration-label"></span>. Writes: 48 requests per trial, including file sync. Each workload uses its own bar scale. Longer throughput bars and shorter latency bars are better.</p></section><section><h3>Build wall time</h3><div id="build-chart"></div><p class="muted">Seconds, median of <span id="build-trials"></span> trials. Empty project caches; installed toolchains and OS file caches remain warm. Unchanged Cargo builds skip rustc; mojo build still invokes the compiler. Edited-module builds change a used reply string. Hover for trial ranges.</p></section><p class="muted">Current custom implementations on a shared AMD EPYC VM. These results do not measure TLS, a real model, browser rendering, production readiness, or multi-core server scaling.</p><script>
const data=/*DATA*/;document.getElementById('trial-label').textContent='Medians of '+data.settings.trials+' trials';document.getElementById('build-trials').textContent=data.settings.trials;document.getElementById('duration-label').textContent='Read trials: '+data.settings.read_seconds+' second(s) each';document.getElementById('mode-label').textContent=data.settings.connection_mode==='keepalive'?'Keep-alive':'Fresh connections';const n=(x,d=0)=>x.toLocaleString(undefined,{maximumFractionDigits:d,minimumFractionDigits:d});
function bar(language,value,max,label,title){return `<div class="barrow" title="${title}"><div class="track"><div class="bar ${language.toLowerCase()}" style="width:${100*value/max}%"></div></div><span class="value">${label}</span></div>`}
function draw(){const c=Number(document.getElementById('clients').value),metric=document.getElementById('metric').value,rows=data.runtime.filter(x=>x.concurrency===c);let html='',table='';for(const key of [...new Set(rows.map(x=>x.workload))]){const pair=rows.filter(x=>x.workload===key),m=pair[0],r=pair[1],max=Math.max(...pair.map(x=>x[metric]));html+=`<div class="group"><div class="label">${m.label}</div>`;for(const row of pair){const title=`${row.language}: ${n(row.min)}–${n(row.max)} req/s; server CPU ${n(row.server_cpu_percent)}%; client CPU ${n(row.client_cpu_percent)}%`;html+=bar(row.language,row[metric],max,n(row[metric],metric==='p95_ms'?3:0),title)}html+='</div>';table+=`<tr><td>${m.label}</td><td>${n(m.requests_per_second)}</td><td>${n(r.requests_per_second)}</td><td>${n(r.requests_per_second/m.requests_per_second,2)}×</td><td>${n(m.p95_ms,3)} / ${n(r.p95_ms,3)}</td></tr>`}document.getElementById('runtime-chart').innerHTML=html;document.getElementById('rows').innerHTML=table}
let html='',max=Math.max(...data.builds.map(x=>x.seconds));for(const key of [...new Set(data.builds.map(x=>x.condition))]){const pair=data.builds.filter(x=>x.condition===key);html+=`<div class="group"><div class="label">${pair[0].label}</div>`;for(const row of pair)html+=bar(row.language,row.seconds,max,n(row.seconds,3)+' s',`${row.language}: ${n(row.min,3)}–${n(row.max,3)} seconds`);html+='</div>'}document.getElementById('build-chart').innerHTML=html;document.getElementById('clients').onchange=draw;document.getElementById('metric').onchange=draw;draw();
</script></body></html>"""


if __name__ == "__main__":
    main()

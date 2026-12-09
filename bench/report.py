"""Reports of the ailment defaults benchmark, in Markdown and HTML.

  report.py single <results dir> <output dir> [branch] [commit] [run url]
      One branch: an overview table, then a detailed section per build. Reads one JSON per build.
  report.py details <results dir>
      The detailed section of each build in the directory, in Markdown on stdout (for a build job's summary).
  report.py compare <output dir> <label>=<results.json> [<label>=<results.json> ...]
      Several branches side by side: an overview table, then the details per build. Reads the results.json files
      written by "single".
"""
import html
import json
import os
import statistics
import sys

AILMENT_ORDER = ["Shock", "Chill", "Scorch", "Brittle", "Sap"]


# Documents are lists of blocks, rendered to Markdown and to HTML
def heading(level, text): return ("h", level, text)
def para(text): return ("p", text)
def table(header, rows, numeric=()): return ("t", header, rows, set(numeric))


def to_markdown(blocks):
    out = []
    for b in blocks:
        if b[0] == "h":
            out += ["#" * b[1] + " " + b[2], ""]
        elif b[0] == "p":
            out += [b[1], ""]
        elif b[0] == "t":
            _, header, rows, _ = b
            clean = lambda c: str(c).replace("|", "/").replace("\n", " ")
            out.append("| " + " | ".join(clean(h) for h in header) + " |")
            out.append("|" + "---|" * len(header))
            out += ["| " + " | ".join(clean(c) for c in row) + " |" for row in rows]
            out.append("")
    return "\n".join(out) + "\n"


def to_html(title, blocks):
    parts = []
    for b in blocks:
        if b[0] == "h":
            parts.append(f"<h{b[1]}>{html.escape(b[2])}</h{b[1]}>")
        elif b[0] == "p":
            parts.append(f"<p>{html.escape(b[1])}</p>")
        elif b[0] == "t":
            _, header, rows, numeric = b
            head = "".join(f"<th>{html.escape(str(h))}</th>" for h in header)
            body = "".join(
                "<tr>" + "".join(
                    f'<td class="{"num" if i in numeric else ""}">{html.escape(str(c))}</td>' for i, c in enumerate(row)
                ) + "</tr>" for row in rows)
            parts.append(f"<table><thead><tr>{head}</tr></thead><tbody>{body}</tbody></table>")
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>{html.escape(title)}</title>
<style>
body {{ font-family: system-ui, sans-serif; margin: 2rem; color: #1f2328; max-width: 90rem; }}
table {{ border-collapse: collapse; font-size: 0.85rem; margin: 0.5rem 0 1.5rem; }}
th, td {{ border: 1px solid #d0d7de; padding: 0.3rem 0.55rem; text-align: left; vertical-align: top; }}
th {{ background: #f6f8fa; }}
td.num {{ text-align: right; font-variant-numeric: tabular-nums; }}
h2 {{ margin-top: 2.5rem; border-bottom: 1px solid #d0d7de; }}
</style></head><body>
{"".join(parts)}
</body></html>
"""


def write(out_dir, name, title, blocks):
    os.makedirs(out_dir, exist_ok=True)
    with open(os.path.join(out_dir, name + ".md"), "w", encoding="utf-8") as f:
        f.write(to_markdown(blocks))
    with open(os.path.join(out_dir, name + ".html"), "w", encoding="utf-8") as f:
        f.write(to_html(title, blocks))


# Formatting
def fmt_ratio(x): return f"x{x:.2f}" if isinstance(x, (int, float)) else "-"
def fmt_int(x): return f"{x:,}".replace(",", " ") if isinstance(x, (int, float)) else "-"


def fmt_dps(x):
    if not isinstance(x, (int, float)):
        return "-"
    for unit, div in (("B", 1e9), ("M", 1e6), ("k", 1e3)):
        if abs(x) >= div:
            return f"{x / div:.1f} {unit}"
    return f"{x:.0f}"


def fmt_ailments(values):
    if not values:
        return "none"
    return ", ".join(f"{a} {values[a]:.2f}" for a in AILMENT_ORDER if a in values)


def mode_part(record, mode, part):
    # Reports written before per-comparison details stored plain numbers here
    value = record.get(mode)
    value = value.get(part) if isinstance(value, dict) else None
    return value if isinstance(value, dict) else {}


def max_cost(stats):
    hist = stats.get("histogram") or {}
    return max((int(k) for k in hist), default=0)


def trace_of(record, part):
    return mode_part(record, "predicted", part).get("trace")


def trace_cells(trace):
    if not trace:
        return ["-", "-"]
    saved = (1 - trace["capped"] / trace["spent"]) * 100 if trace.get("spent") else 0
    return [f"-{saved:.1f} % ({trace.get('cut', 0)} cut)", f"{trace.get('dpsMax', 0) * 100:.2f} %"]


# One branch
def overview(records, with_trace):
    header = ["Build", "Main skill", "Predicted, Pinnacle", "Predicted, Uber", "Node power", "Uniques list",
              "Costliest unique (perform calls)", "Unsettled"]
    if with_trace:
        header += ["4-step stop, uniques: evaluations", "4-step stop: max DPS error"]
    rows = []
    for r in records:
        pred = mode_part(r, "predicted", "uniques")
        unsettled = mode_part(r, "predicted", "node").get("unsettled", 0) + pred.get("unsettled", 0)
        row = [f"{r['id']} {r['name']}", r["skill"], fmt_ailments((r.get("pinnacle") or {}).get("predicted")),
               fmt_ailments((r.get("uber") or {}).get("predicted")), fmt_ratio(r.get("ratioNodePower")),
               fmt_ratio(r.get("ratioUniques")), str(max_cost(pred)), str(unsettled)]
        if with_trace:
            row += trace_cells(trace_of(r, "uniques"))
        rows.append(row)
    totals = {}
    for part in ("node", "uniques"):
        typed = sum(mode_part(r, "typed", part).get("performs", 0) for r in records)
        pred = sum(mode_part(r, "predicted", part).get("performs", 0) for r in records)
        totals[part] = pred / typed if typed else None
    ratios_n = [r["ratioNodePower"] for r in records if "ratioNodePower" in r]
    ratios_u = [r["ratioUniques"] for r in records if "ratioUniques" in r]
    if records:
        rows.append(["All builds (total calls)", "", "", "", fmt_ratio(totals["node"]), fmt_ratio(totals["uniques"]), "", ""]
                    + (["", ""] if with_trace else []))
        rows.append(["Median / max per build", "", "", "",
                     f"{fmt_ratio(statistics.median(ratios_n))} / {fmt_ratio(max(ratios_n))}",
                     f"{fmt_ratio(statistics.median(ratios_u))} / {fmt_ratio(max(ratios_u))}", "", ""]
                    + (["", ""] if with_trace else []))
    return table(header, rows, numeric=(4, 5, 6, 7))


def fmt_num(x, digits=2, suffix=""):
    return f"{x:.{digits}f}{suffix}" if isinstance(x, (int, float)) else "-"


def ailment_table(r):
    rows = []
    for target in ("pinnacle", "uber"):
        t = r.get(target) or {}
        for a in AILMENT_ORDER:
            d = (t.get("ailments") or {}).get(a)
            if not d:
                continue
            rows.append([target.capitalize(), a, fmt_num(d.get("value")), fmt_num(d.get("average"), 3),
                         fmt_num((d.get("uptime") or 0) * 100, 1, " %") if isinstance(d.get("uptime"), (int, float)) else "-",
                         fmt_num(d.get("cap"), 0), fmt_num(d.get("floor")), fmt_num(d.get("hitMinimum")),
                         fmt_num(d.get("duration"), 2, " s"), fmt_num(d.get("chanceOnHit"), 0, " %"),
                         fmt_num(d.get("chanceOnCrit"), 0, " %"), fmt_num(d.get("effectMod"), 2)])
    if not rows:
        return None
    return table(["Target", "Ailment", "Predicted", "Average at the prediction", "Time affected", "Cap",
                  "Permanent floor", "Hit minimum (base)", "Duration", "Chance on hit", "Chance on crit",
                  "Effect modifier"], rows, numeric=tuple(range(2, 12)))


def histogram_text(stats):
    hist = stats.get("histogram") or {}
    return "  ".join(f"{k} calls: {hist[k]}" for k in sorted(hist, key=int)) or "-"


def details(r):
    blocks = [heading(3, f"{r['id']} {r['name']}")]
    pin, uber = r.get("pinnacle") or {}, r.get("uber") or {}
    blocks.append(para(
        f"Main skill: {r['skill']}. Pinnacle: {fmt_ailments(pin.get('predicted'))}, DPS {fmt_dps(pin.get('dps'))}, "
        f"crit chance {fmt_num(pin.get('critChance'), 1, ' %')}"
        f"{' (did not settle)' if pin.get('unsettled') else ''}; solved from scratch in "
        f"{pin.get('coldEvaluations', '-')} perform calls. Uber: {fmt_ailments(uber.get('predicted'))}, "
        f"DPS {fmt_dps(uber.get('dps'))}{' (did not settle)' if uber.get('unsettled') else ''}; solved from scratch "
        f"in {uber.get('coldEvaluations', '-')} perform calls."))
    at = ailment_table(r)
    if at:
        blocks.append(at)
    rows = []
    for mode in ("typed", "predicted"):
        for part, label in (("node", "Node power"), ("uniques", "Uniques list")):
            s = mode_part(r, mode, part)
            rows.append([mode, label, fmt_int(s.get("calls")), fmt_int(s.get("performs")),
                         f"{s['performs'] / s['calls']:.2f}" if s.get("calls") else "-", str(max_cost(s)),
                         fmt_int(s.get("solverEvaluations")), fmt_int(s.get("solves")), str(s.get("unsettled", 0)),
                         fmt_num(s.get("seconds"), 1, " s")])
    blocks.append(table(["Mode", "Measure", "Comparisons", "Perform calls", "Per comparison", "Costliest",
                         "Solver perform calls", "Solves", "Unsettled", "Time (indicative)"], rows,
                        numeric=(2, 3, 4, 5, 6, 7, 8, 9)))
    hrows = []
    for part, label in (("node", "Node power"), ("uniques", "Uniques list")):
        for mode in ("typed", "predicted"):
            hrows.append([label, mode, histogram_text(mode_part(r, mode, part))])
    blocks.append(table(["Measure", "Mode", "Comparisons by perform calls"], hrows))
    for part, label in (("node", "node power"), ("uniques", "uniques list")):
        s = mode_part(r, "predicted", part)
        costliest = s.get("costliest") or []
        if costliest:
            blocks.append(table([f"Costliest comparisons, {label}", "Perform calls"],
                                [[c["label"], str(c["cost"])] for c in costliest], numeric=(1,)))
        trace = s.get("trace")
        if trace:
            saved = (1 - trace["capped"] / trace["spent"]) * 100 if trace.get("spent") else 0
            blocks.append(para(
                f"4-step stop, {label}: {trace['spent']} -> {trace['capped']} evaluations (-{saved:.1f} %), "
                f"{trace.get('cut', 0)} solves cut short; error median {trace.get('errorMedian', 0):.3f}, max "
                f"{trace.get('errorMax', 0):.3f} point; DPS median {trace.get('dpsMedian', 0) * 100:.3f} %, 95th "
                f"percentile {trace.get('dps95', 0) * 100:.3f} %, max {trace.get('dpsMax', 0) * 100:.3f} %."))
    return blocks


def load_records(results_dir):
    records = []
    if os.path.isdir(results_dir):
        for name in sorted(os.listdir(results_dir)):
            if name.endswith(".json"):
                with open(os.path.join(results_dir, name), encoding="utf-8") as f:
                    record = json.load(f)
                # Only the result of one build has an id and a skill
                if isinstance(record, dict) and "id" in record and "skill" in record:
                    records.append(record)
    return records


def single(results_dir, out_dir, branch="", commit="", run_url=""):
    records = load_records(results_dir)
    with_trace = any(trace_of(r, "uniques") for r in records)
    title = f"Ailment defaults benchmark: {branch}"
    blocks = [heading(1, title), para(
        (f"Commit {commit[:9]}. " if commit else "") + (f"Run: {run_url}. " if run_url else "") +
        f"{len(records)} of 16 builds, against a Pinnacle boss, with every ailment checked and left empty. "
        "Costs are calls to calcs.perform, predicted divided by the same with the predicted values typed in "
        "(PoB's usual cost). Node power: Full DPS, nodes at most 5 points away. Uniques list: each unique in its "
        "first valid slot. In typed mode, the ailments the main skill cannot inflict stay checked and empty: their "
        "check is the comparison's own evaluation, so it costs nothing more but shows in the solver columns. "
        "See TEST.md on the branch for what it tests."),
        heading(2, "Overview"), overview(records, with_trace)]
    write(out_dir, "overview", title, blocks + [para(
        "The details of each build are in its job's summary, and in report.md / report.html of the bench-report "
        "artifact.")])
    blocks.append(heading(2, "Details"))
    for r in records:
        blocks += details(r)
    write(out_dir, "report", title, blocks)
    with open(os.path.join(out_dir, "results.json"), "w", encoding="utf-8") as f:
        json.dump({"branch": branch, "commit": commit, "run": run_url, "builds": records}, f, indent=1,
                  ensure_ascii=False)


# Several branches
BRANCH_ORDER = ["ailment-in-turn", "ailment-fused"]


def branch_rank(label):
    # The reference first, then the fused loop, then the others by name
    return (BRANCH_ORDER.index(label) if label in BRANCH_ORDER else len(BRANCH_ORDER), label)


def compare(out_dir, inputs):
    inputs = sorted(inputs, key=lambda pair: branch_rank(pair[0]))
    runs = []
    for label, path in inputs:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        runs.append((label, data, {r["id"]: r for r in data.get("builds", [])}))
    ids = sorted({i for _, _, by in runs for i in by})
    names = {}
    for _, _, by in runs:
        for i, r in by.items():
            names.setdefault(i, (r["name"], r["skill"]))
    title = "Ailment defaults benchmark: branches compared"
    intro = "Costs are calls to calcs.perform with the predicted ailments left empty, divided by the same with " \
            "the predicted values typed in. " + "; ".join(
                f"{label}: commit {d.get('commit', '')[:9]}" + (f", run {d['run']}" if d.get("run") else "")
                for label, d, _ in runs) + "."
    header = ["Build", "Main skill"] + [f"Node power, {label}" for label, _, _ in runs] + \
             [f"Uniques list, {label}" for label, _, _ in runs]
    rows = []
    for i in ids:
        row = [f"{i} {names[i][0]}", names[i][1]]
        row += [fmt_ratio(by.get(i, {}).get("ratioNodePower")) for _, _, by in runs]
        row += [fmt_ratio(by.get(i, {}).get("ratioUniques")) for _, _, by in runs]
        rows.append(row)
    total_row = ["All builds (total calls)", ""]
    for part in ("node", "uniques"):
        for _, _, by in runs:
            typed = sum(mode_part(r, "typed", part).get("performs", 0) for r in by.values())
            pred = sum(mode_part(r, "predicted", part).get("performs", 0) for r in by.values())
            total_row.append(fmt_ratio(pred / typed) if typed else "-")
    rows.append(total_row)
    n = len(runs)
    blocks = [heading(1, title), para(intro), heading(2, "Overview"),
              table(header, rows, numeric=tuple(range(2, 2 + 2 * n)))]

    traced = [(label, by) for label, _, by in runs if any(trace_of(r, "uniques") for r in by.values())]
    for label, by in traced:
        trows = [[f"{i} {names[i][0]}"] + trace_cells(trace_of(by[i], "uniques")) for i in ids if i in by]
        blocks += [heading(2, f"4-step stop trade-off ({label}), uniques list"),
                   table(["Build", "Evaluations", "Max DPS error"], trows, numeric=(1, 2))]

    blocks.append(heading(2, "Details per build"))
    for i in ids:
        blocks.append(heading(3, f"{i} {names[i][0]}"))
        rows = []
        for label, _, by in runs:
            r = by.get(i)
            if not r:
                continue
            for part, plabel in (("node", "Node power"), ("uniques", "Uniques list")):
                s = mode_part(r, "predicted", part)
                t = mode_part(r, "typed", part)
                rows.append([label, plabel, fmt_int(t.get("performs")), fmt_int(s.get("performs")),
                             f"{s['performs'] / s['calls']:.2f}" if s.get("calls") else "-", str(max_cost(s)),
                             str(s.get("unsettled", 0))])
        blocks.append(table(["Branch", "Measure", "Perform calls, typed", "Perform calls, predicted",
                             "Per comparison", "Costliest comparison", "Unsettled"], rows,
                            numeric=(2, 3, 4, 5, 6)))
    write(out_dir, "compare", title, blocks)


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("single", "details", "compare"):
        print(__doc__)
        sys.exit(1)
    if sys.argv[1] == "details":
        blocks = []
        for r in load_records(sys.argv[2]):
            blocks += details(r)
        sys.stdout.reconfigure(encoding="utf-8")
        sys.stdout.write(to_markdown(blocks))
    elif sys.argv[1] == "single":
        args = sys.argv[2:] + [""] * 5
        single(args[0], args[1], args[2], args[3], args[4])
    else:
        inputs = []
        for arg in sys.argv[3:]:
            label, _, path = arg.partition("=")
            if os.path.isfile(path):
                inputs.append((label, path))
        compare(sys.argv[2], inputs)


if __name__ == "__main__":
    main()

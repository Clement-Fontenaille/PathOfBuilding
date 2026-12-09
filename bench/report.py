"""Consolidate the ailment defaults benchmark results (one JSON per build) into report.md and report.html.

Usage: report.py <results dir> <output dir> [branch] [commit] [run url]
"""
import html
import json
import os
import sys


def load(results_dir):
    records = []
    for name in sorted(os.listdir(results_dir)) if os.path.isdir(results_dir) else []:
        if name.endswith(".json"):
            with open(os.path.join(results_dir, name), encoding="utf-8") as f:
                records.append(json.load(f))
    return records


def predicted_text(record):
    predicted = record.get("predicted") or {}
    if not predicted:
        return "none"
    names = {
        "conditionShockEffect": "Shock", "conditionEnemyChilledEffect": "Chill", "conditionScorchedEffect": "Scorch",
        "conditionBrittleEffect": "Brittle", "conditionSapEffect": "Sap",
    }
    return ", ".join(f"{names.get(k, k)} {v:.2f}" for k, v in sorted(predicted.items()))


def rows(records):
    out = []
    for r in records:
        typed, pred = r.get("typed") or {}, r.get("predictedMode") or {}
        trace = r.get("trace") or {}
        out.append({
            "Build": f"{r.get('id', '')} {r.get('name', '')}",
            "Main skill": r.get("skill", ""),
            "Predicted (Pinnacle)": predicted_text(r) + (" (did not settle)" if r.get("unsettledAtLoad") else ""),
            "Node power x": f"{r.get('ratioNodePower', 0):.2f}",
            "Uniques list x": f"{r.get('ratioUniques', 0):.2f}",
            "Perform calls, typed (node / uniques)": f"{typed.get('node', 0)} / {typed.get('uniques', 0)}",
            "Perform calls, predicted (node / uniques)": f"{pred.get('node', 0)} / {pred.get('uniques', 0)}",
            "Solver evaluations": str(pred.get("solverEvaluations", 0)),
            "Unsettled": str(pred.get("unsettled", 0)),
            "Trace (uniques list)": trace.get("uniques", ""),
        })
    return out


def main():
    results_dir, out_dir = sys.argv[1], sys.argv[2]
    branch = sys.argv[3] if len(sys.argv) > 3 else ""
    commit = sys.argv[4][:9] if len(sys.argv) > 4 else ""
    run_url = sys.argv[5] if len(sys.argv) > 5 else ""
    records = load(results_dir)
    table = rows(records)
    os.makedirs(out_dir, exist_ok=True)
    columns = list(table[0].keys()) if table else []
    if table and not any(row["Trace (uniques list)"] for row in table):
        columns.remove("Trace (uniques list)")

    title = f"Ailment defaults benchmark: {branch}"
    intro = (f"Commit {commit}. " if commit else "") + \
        f"{len(records)} of 16 builds measured against a Pinnacle boss. " \
        "Ratios are calls to calcs.perform with the predicted ailments left empty, divided by the same with " \
        "the predicted values typed in (PoB's usual cost). Node power: Full DPS, nodes at most 5 points away. " \
        "Uniques list: each unique in its first valid slot. See TEST.md on the branch for what it tests."

    md = [f"# {title}", "", intro, ""]
    if run_url:
        md += [f"Run: {run_url}", ""]
    if columns:
        md.append("| " + " | ".join(columns) + " |")
        md.append("|" + "---|" * len(columns))
        for row in table:
            md.append("| " + " | ".join(row[c].replace("|", "/") for c in columns) + " |")
    else:
        md.append("No results.")
    with open(os.path.join(out_dir, "report.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(md) + "\n")

    cells = "".join(f"<th>{html.escape(c)}</th>" for c in columns)
    body = "".join("<tr>" + "".join(f"<td>{html.escape(row[c])}</td>" for c in columns) + "</tr>" for row in table)
    link = f'<p><a href="{html.escape(run_url)}">Run</a></p>' if run_url else ""
    page = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><title>{html.escape(title)}</title>
<style>
body {{ font-family: system-ui, sans-serif; margin: 2rem; color: #1f2328; }}
table {{ border-collapse: collapse; font-size: 0.9rem; }}
th, td {{ border: 1px solid #d0d7de; padding: 0.35rem 0.6rem; text-align: left; vertical-align: top; }}
th {{ background: #f6f8fa; }}
td:nth-child(4), td:nth-child(5) {{ text-align: right; font-variant-numeric: tabular-nums; }}
</style></head><body>
<h1>{html.escape(title)}</h1><p>{html.escape(intro)}</p>{link}
<table><thead><tr>{cells}</tr></thead><tbody>{body}</tbody></table>
</body></html>
"""
    with open(os.path.join(out_dir, "report.html"), "w", encoding="utf-8") as f:
        f.write(page)
    with open(os.path.join(out_dir, "results.json"), "w", encoding="utf-8") as f:
        json.dump({"branch": branch, "commit": commit, "run": run_url, "builds": records}, f, indent=1, ensure_ascii=False)


if __name__ == "__main__":
    main()

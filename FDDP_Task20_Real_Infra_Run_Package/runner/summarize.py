"""summarize.py — Task 20 run package result summaries (never upgrades a result).

  summarize.py run-a OUT INCLUDE_AE79 AE_KIT_RC AUDIT_KIT_RC
  summarize.py run-b OUT NS_KIT_RC RUN_A_DIR

Run A reads the UNCHANGED Task 19 alert-engine kit's results.txt (and the
optional audit kit's) and writes summary.md / summary.json:
  * AE-65..AE-68 are copied verbatim ("AE-6x PASS|FAIL|NOT RUN — notes"); a
    gate with no line is NOT RUN; results count only in REAL INFRASTRUCTURE
    mode. AE-55 is PASS only if AE-65..AE-68 all PASS and AE-65's topic
    creation was exercised (fresh broker).
  * AE-79 is optional and reported separately: it never changes AE-55,
    NS-86 or the exit code.
  Exit code: 0 = AE-55 PASS, 1 = AE-55 FAIL, 2 = AE-55 NOT RUN.

Run B reads the NS kit's results.txt and the Run A evidence copied into
RUN_A_DIR (this package's Run A of the same launcher invocation, or a
supplied earlier Task 19 / Task 20 real-infrastructure run) and writes the
combined SUMMARY (summary.md / summary.json):
  * NS-81..NS-85 copied verbatim with their sub-checks; they count only in
    REAL INFRASTRUCTURE mode with the checkpoint tree unchanged and
    sanitization completed.
  * AE-55 is taken from RUN_A_DIR/summary.json only when that run was REAL
    INFRASTRUCTURE, its input hashes verified (input-hashes.txt "OK" for a
    pinned checkpoint) and its tree check passed.
  * NS-86 = PASS iff NS-81..NS-85 are all PASS and AE-55 is PASS. Any FAIL
    makes NS-86 FAIL; anything else leaves it NOT RUN, with the reason.
  * S-1..S-6 are supplementary and never part of any PASS.
  * r13, Task 21 Tier R (reported separately; never part of NS-86 or the exit
    code): SP-35..SP-37 copied verbatim with their sub-checks, under the same
    conditions as NS-81..NS-85. SP-38 = PASS iff SP-35..SP-37 are PASS, NS-86
    is PASS and the kit's isolation checks (SP-38i: 38.1..38.4) are PASS; any
    FAIL makes it FAIL; anything else leaves it NOT RUN. A PASS of SP-38 is
    never Slack or PagerDuty verification (contract receivers only).
  Exit code: 0 = NS-86 PASS, 1 = NS-86 FAIL, 2 = NS-86 NOT RUN.
"""

import json
import os
import re
import sys
from datetime import datetime, timezone

TASK20_CHECKPOINT = ("feature-drift-platform-task20-a2-applied-pending-verification.zip",
                     "e4ef5efd6075a1a8502908a6d97904c5468e34849f17e4bae4633bb627c0e194")
TASK19_CHECKPOINT = ("feature-drift-platform-task19-implemented-pending-verification.zip",
                     "480a9e66cd550f94e950d74d79b52239e28b3f760f03d0db897f101396e54b19")

AE_GATES = ["AE-65", "AE-66", "AE-67", "AE-68"]
NS = ["NS-81", "NS-82", "NS-83", "NS-84", "NS-85"]
SUPP = ["S-1", "S-2", "S-3", "S-4", "S-5", "S-6"]
DEFS = {
    "AE-65": "Real broker: topic creation and configuration; stream-worker publication (acks=all; advertised listeners)",
    "AE-66": "Real broker: engine group offset commit and recovery after restart",
    "AE-67": "Real broker: two-engine rebalance, no duplicate alert",
    "AE-68": "Real broker: relay recovery and drain after an outage",
    "AE-55": "Completion gate: AE-65 to AE-68 all PASS on real Kafka",
    "AE-79": "Alert audit delivery on real Kafka + MinIO (optional; reported separately; not part of NS-86)",
    "NS-81": "Real alerts.triggered -> router; the relay creates and publishes to real notifications.dispatch (4 partitions, RF 1)",
    "NS-82": "notification-dispatch group commits offsets and resumes after a worker restart; no loss, no duplicates beyond §7.4",
    "NS-83": "Broker outage during relay and dispatch -> recovery and full drain; nothing quarantined",
    "NS-84": "Signed delivery and webhook verification against a real TLS receiver on the disposable stack",
    "NS-85": "Delivery and the email verification code to a real SMTP server (Mailpit, STARTTLS required)",
    "NS-86": "Completion gate: NS-81 to NS-85 PASS and Task 19 AE-55 PASS (same or an earlier real-infrastructure run)",
    "S-1": "Tenant boundary on the real path", "S-2": "TLS control: unknown CA refused",
    "S-3": "Egress control: no override -> loopback refused", "S-4": "Transient retry on the real broker",
    "S-5": "Audit rows carry no URL, recipient, secret or code", "S-6": "Log scan: no sensitive value in any service log",
    "SP-35": "Task 21: a real alert reaches one verified Slack and one PagerDuty channel through real Kafka; 1 delivery each, §8.2 content, 0 sentinels, lags 0",
    "SP-36": "Task 21: crash re-send keeps the dedup_key; 429 with Retry-After then 2xx -> delivery on attempt 2; 0 quarantined",
    "SP-37": "Task 21: broker outage while dispatching -> full drain; 0 failed_permanent, 0 dead_lettered",
    "SP-38i": "Task 21: kit isolation checks (internal network, FDDP_ENVIRONMENT=test, 0 non-loopback connections, no credential in logs)",
    "SP-38": "Task 21 Tier R gate: SP-35 to SP-37 PASS, NS-86 PASS, isolation checks PASS (never provider verification)",
}
AE_LINE = re.compile(r"^(AE-6[5-8]) (PASS|FAIL|NOT RUN) — (.*)$")
NS_LINE = re.compile(r"^(NS-8[1-5]|S-[1-6]|SP-3[5-7]|SP-38i) (PASS|FAIL|NOT RUN) — (.*)$")
SUB_LINE = re.compile(r"^  (8[1-5]\.[0-9]|3[5-8]\.[0-9]) (PASS|FAIL|NOT RUN) — (.*)$")
T21 = ["SP-35", "SP-36", "SP-37", "SP-38i"]
# Sub-checks every criterion needs (proposal §3.2). A criterion is PASS only
# if the kit says PASS AND every one of its sub-checks is present and PASS.
REQUIRED_SUBS = {"NS-81": [f"81.{i}" for i in range(1, 8)], "NS-82": [f"82.{i}" for i in range(1, 5)],
                 "NS-83": [f"83.{i}" for i in range(1, 5)], "NS-84": [f"84.{i}" for i in range(1, 5)],
                 "NS-85": [f"85.{i}" for i in range(1, 5)],
                 "SP-35": [f"35.{i}" for i in range(1, 5)], "SP-36": [f"36.{i}" for i in range(1, 4)],
                 "SP-37": [f"37.{i}" for i in range(1, 4)], "SP-38i": [f"38.{i}" for i in range(1, 5)]}


def read(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def steps(out):
    rows = {}
    for line in read(os.path.join(out, "steps.tsv")).splitlines():
        p = line.split("\t")
        if len(p) >= 2:
            rows[p[0]] = p[1]
    return rows


def real_mode(mode):
    return "REAL INFRASTRUCTURE" in mode and not any(x in mode for x in ("SELF-TEST", "UNVERIFIED", "NOT EVIDENCE"))


def cell(s):
    return s.replace("|", "/").replace("\n", " ")


def now():
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


# ------------------------------------------------------------------ Run A ---
def ae_results(out, ae_rc):
    res = {}
    text = read(os.path.join(out, "alert-engine-kit", "results.txt"))
    mode = next((ln for ln in text.splitlines() if ln.startswith("Mode:")), "")
    for line in text.splitlines():
        m = AE_LINE.match(line.strip())
        if m:
            res[m.group(1)] = {"status": m.group(2), "evidence": m.group(3)}
    for g in AE_GATES:
        if g not in res:
            why = "the kit did not run" if ae_rc == -1 else f"the kit stopped before this gate (kit exit code {ae_rc}; see alert-engine-kit/console.log)"
            res[g] = {"status": "NOT RUN", "evidence": why}
        elif not real_mode(mode):
            res[g] = {"status": "NOT RUN", "evidence": "not produced in REAL INFRASTRUCTURE mode: " + (mode or "(no mode line)") + "; kit said: " + res[g]["status"]}
    flags = []
    if res["AE-65"]["status"] == "PASS" and "topic creation NOT RUN" in res["AE-65"]["evidence"]:
        flags.append("AE-65's topic-creation sub-check was NOT exercised (drift.metrics.computed pre-existed)")
    st = steps(out)
    if st.get("7-tree") != "OK":
        flags.append("the checkpoint tree check did not pass (7-tree " + st.get("7-tree", "missing") + ")")
    statuses = [res[g]["status"] for g in AE_GATES]
    if all(s == "PASS" for s in statuses) and not flags:
        res["AE-55"] = {"status": "PASS", "evidence": "AE-65, AE-66, AE-67 and AE-68 all PASS against the real broker (Task 20 checkpoint)"}
    elif "FAIL" in statuses:
        res["AE-55"] = {"status": "FAIL", "evidence": "failed: " + ", ".join(g for g in AE_GATES if res[g]["status"] == "FAIL")}
    else:
        res["AE-55"] = {"status": "NOT RUN", "evidence": "not all of AE-65 to AE-68 PASS: " + ", ".join(f"{g} {res[g]['status']}" for g in AE_GATES) + ("; " + "; ".join(flags) if flags else "")}
    return res, mode, flags


def ae79(out, include79, au_rc):
    text = read(os.path.join(out, "audit-kit", "results.txt"))
    n_pass = len(re.findall(r"^PASS  ", text, re.M))
    n_fail = len(re.findall(r"^FAIL  ", text, re.M))
    mode = next((ln for ln in read(os.path.join(out, "audit-kit", "console.log")).splitlines() if ln.startswith("== Audit capability verification:")), "")
    if not include79:
        return {"status": "NOT RUN", "evidence": "not requested (optional: INCLUDE_AE79=1 / -IncludeAE79)"}
    if n_fail:
        return {"status": "FAIL", "evidence": f"audit kit: {n_pass} PASS, {n_fail} FAIL (audit-kit/results.txt)"}
    if n_pass and au_rc == 0 and real_mode(mode):
        return {"status": "PASS", "evidence": f"audit kit: {n_pass} PASS, 0 FAIL (S8 not covered externally by design)"}
    if n_pass and not real_mode(mode):
        return {"status": "NOT RUN", "evidence": "not produced in REAL INFRASTRUCTURE mode: " + (mode or "(no mode line)")}
    return {"status": "NOT RUN", "evidence": "the audit kit did not complete (exit code %s)" % au_rc}


def run_a(out, include79, ae_rc, au_rc):
    res, mode, flags = ae_results(out, ae_rc)
    res["AE-79"] = ae79(out, include79, au_rc)
    st = read(os.path.join(out, "steps.tsv")).strip().splitlines()
    summary = {"package": "FDDP_Task20_Real_Infra_Run_Package", "run": "run-a", "generated_utc": now(), "mode": mode,
               "results": res, "flags": flags, "alert_engine_kit_exit_code": ae_rc,
               "audit_kit_exit_code": au_rc if include79 else None, "steps": st,
               "checkpoint": {"file": TASK20_CHECKPOINT[0], "sha256": TASK20_CHECKPOINT[1]}}
    with open(os.path.join(out, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump(summary, fh, indent=2, ensure_ascii=False)
    md = ["# Task 20 run package — Run A (Task 19 AE-55 on the Task 20 checkpoint)", "",
          f"Generated (UTC): {summary['generated_utc']}", "", f"Kit mode line: `{mode or '(none)'}`", "",
          "| Gate | Status | Definition | Evidence (verbatim from the unchanged kit) |", "|---|---|---|---|"]
    for g in ["AE-55"] + AE_GATES:
        md.append(f"| {g} | **{res[g]['status']}** | {DEFS[g]} | {cell(res[g]['evidence'])} |")
    md += ["", "AE-79 (optional, separate, never part of AE-55 or NS-86):", "",
           f"- AE-79: **{res['AE-79']['status']}** — {res['AE-79']['evidence']}", ""]
    if flags:
        md += ["## Flags", ""] + [f"- {f}" for f in flags] + [""]
    md += ["## Runner steps", "", "```text", *st, "```", ""]
    with open(os.path.join(out, "summary.md"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(md))
    for g in ["AE-55"] + AE_GATES + ["AE-79"]:
        print(f"{g}: {res[g]['status']}")
    s = res["AE-55"]["status"]
    return 0 if s == "PASS" else 1 if s == "FAIL" else 2


# ------------------------------------------------------------------ Run B ---
def ae55_from(run_a_dir):
    """AE-55 from earlier evidence: (status, evidence, source, ae79)."""
    sj = os.path.join(run_a_dir, "summary.json")
    if not os.path.isfile(sj):
        return {"status": "NOT RUN", "evidence": "no Run A evidence supplied (run-a in the same launcher invocation, or AE55_FROM=<dir> / -AE55From <dir>)"}, None
    try:
        data = json.loads(read(sj))
    except ValueError:
        return {"status": "NOT RUN", "evidence": "Run A summary.json is not valid JSON"}, None
    res = data.get("results", {})
    ae55 = res.get("AE-55", {}).get("status", "NOT RUN")
    mode = data.get("mode", "")
    hashes = read(os.path.join(run_a_dir, "input-hashes.txt"))
    pinned = None
    for name, sha in (TASK20_CHECKPOINT, TASK19_CHECKPOINT):
        if re.search(r"^" + re.escape(name) + r": OK$", hashes, re.M):
            pinned = (name, sha)
    problems = []
    if not real_mode(mode):
        problems.append("Run A mode is not REAL INFRASTRUCTURE (" + (mode or "none") + ")")
    if not pinned:
        problems.append("Run A input-hashes.txt does not show a pinned checkpoint verified OK")
    if pinned == TASK20_CHECKPOINT:
        ih = read(os.path.join(run_a_dir, "inputs.sha256"))
        if TASK20_CHECKPOINT[1] + "  " + TASK20_CHECKPOINT[0] not in ih:
            problems.append("Run A inputs.sha256 does not pin the Task 20 checkpoint SHA-256")
    tree = [ln for ln in data.get("steps", []) if ln.startswith("7-tree\t")]
    if not tree or "\tOK\t" not in tree[0] + "\t":
        problems.append("Run A checkpoint tree check not OK")
    src = f"{data.get('package', 'Task 19 package')} {data.get('run', '')} generated {data.get('generated_utc', '?')}; checkpoint {pinned[0] if pinned else '?'}".strip()
    if ae55 == "FAIL":
        return {"status": "FAIL", "evidence": "Run A AE-55 FAIL: " + res.get("AE-55", {}).get("evidence", ""), "source": src}, res.get("AE-79")
    if problems:
        return {"status": "NOT RUN", "evidence": "; ".join(problems), "source": src}, res.get("AE-79")
    if ae55 != "PASS":
        return {"status": "NOT RUN", "evidence": "Run A AE-55 " + ae55 + ": " + res.get("AE-55", {}).get("evidence", ""), "source": src}, res.get("AE-79")
    return {"status": "PASS", "evidence": "AE-65 to AE-68 PASS on real Kafka (" + src + ")", "source": src}, res.get("AE-79")


def run_b(out, ns_rc, run_a_dir):
    text = read(os.path.join(out, "notification-kit", "results.txt"))
    mode = next((ln for ln in text.splitlines() if ln.startswith("Mode:")), "")
    res, subs = {}, {}
    for line in text.splitlines():
        m = NS_LINE.match(line.strip())
        if m:
            res[m.group(1)] = {"status": m.group(2), "evidence": m.group(3)}
            continue
        m = SUB_LINE.match(line)
        if m:
            subs[m.group(1)] = {"status": m.group(2), "evidence": m.group(3)}
    for g, need in REQUIRED_SUBS.items():
        if g not in res:
            continue
        sub = [subs.get(k, {}).get("status", "NOT RUN") for k in need]
        if res[g]["status"] == "PASS" and any(x != "PASS" for x in sub):
            worst = "FAIL" if "FAIL" in sub else "NOT RUN"
            res[g] = {"status": worst, "evidence": "the kit line said PASS but not every sub-check is PASS: " +
                      ", ".join(f"{k} {x}" for k, x in zip(need, sub) if x != "PASS")}
    st = steps(out)
    flags = []
    if st.get("7-tree") != "OK":
        flags.append("checkpoint tree check: " + st.get("7-tree", "missing"))
    if st.get("8-sanitize") != "OK":
        flags.append("sanitization: " + st.get("8-sanitize", "missing"))
    for g in NS + SUPP + T21:
        if g not in res:
            why = "the kit did not run" if ns_rc == -1 else f"no result line (kit exit code {ns_rc}; see notification-kit/console.log)"
            res[g] = {"status": "NOT RUN", "evidence": why}
        elif not real_mode(mode) or flags:
            reason = ("not produced in REAL INFRASTRUCTURE mode: " + (mode or "(no mode line)")) if not real_mode(mode) else "; ".join(flags)
            res[g] = {"status": "NOT RUN", "evidence": reason + "; kit said: " + res[g]["status"]}
    ae55, ae79r = ae55_from(run_a_dir)
    res["AE-55"] = ae55
    res["AE-79"] = ae79r or {"status": "NOT RUN", "evidence": "not part of this evidence"}
    ns_status = [res[g]["status"] for g in NS]
    if all(s == "PASS" for s in ns_status) and ae55["status"] == "PASS":
        res["NS-86"] = {"status": "PASS", "evidence": "NS-81 to NS-85 PASS (Run B) and AE-55 PASS (" + ae55.get("source", "") + ")"}
    elif "FAIL" in ns_status or ae55["status"] == "FAIL":
        res["NS-86"] = {"status": "FAIL", "evidence": "failed: " + ", ".join([g for g in NS if res[g]["status"] == "FAIL"] + (["AE-55"] if ae55["status"] == "FAIL" else []))}
    else:
        res["NS-86"] = {"status": "NOT RUN", "evidence": ", ".join(f"{g} {res[g]['status']}" for g in NS + ["AE-55"] if res[g]["status"] != "PASS")}
    t21 = [res[g]["status"] for g in T21]
    if all(x == "PASS" for x in t21) and res["NS-86"]["status"] == "PASS":
        res["SP-38"] = {"status": "PASS", "evidence": "SP-35, SP-36, SP-37 and the isolation checks (SP-38i) PASS in this run; NS-86 PASS in this run. Contract receivers only: not Slack or PagerDuty verification"}
    elif "FAIL" in t21 or res["NS-86"]["status"] == "FAIL":
        res["SP-38"] = {"status": "FAIL", "evidence": "failed: " + ", ".join([g for g in T21 if res[g]["status"] == "FAIL"] + (["NS-86"] if res["NS-86"]["status"] == "FAIL" else []))}
    else:
        res["SP-38"] = {"status": "NOT RUN", "evidence": ", ".join(f"{g} {res[g]['status']}" for g in T21 + ["NS-86"] if res[g]["status"] != "PASS")}
    complete = res["NS-86"]["status"] == "PASS"
    overall = ("NS-86 PASS: Task 20 may be recorded as externally verified once the owner has reviewed this sanitized evidence. "
               "Migration deployment approvals: see the db-schema README's Deployment approval table.") if complete else \
        "Task 20 remains implemented; pending external verification."
    sl = read(os.path.join(out, "steps.tsv")).strip().splitlines()
    summary = {"package": "FDDP_Task20_Real_Infra_Run_Package", "run": "run-b", "generated_utc": now(), "overall": overall,
               "mode": mode, "results": res, "sub_checks": subs, "flags": flags, "ns_kit_exit_code": ns_rc, "steps": sl,
               "checkpoint": {"file": TASK20_CHECKPOINT[0], "sha256": TASK20_CHECKPOINT[1]}}
    with open(os.path.join(out, "summary.json"), "w", encoding="utf-8") as fh:
        json.dump(summary, fh, indent=2, ensure_ascii=False)
    md = ["# Task 20 real-infrastructure run — SUMMARY", "", f"Generated (UTC): {summary['generated_utc']}", "",
          f"**Overall:** {overall}", "", f"Run B kit mode line: `{mode or '(none: the kit did not start)'}`", "",
          "| Criterion | Status | Definition | Evidence |", "|---|---|---|---|"]
    for g in ["NS-86"] + NS + ["AE-55"]:
        md.append(f"| {g} | **{res[g]['status']}** | {DEFS[g]} | {cell(res[g]['evidence'])} |")
    md += ["", "## Sub-checks (proposal §3.2)", "", "| Check | Status | Evidence |", "|---|---|---|"]
    for k in sorted(subs, key=lambda x: (x.split(".")[0], int(x.split(".")[1]))):
        md.append(f"| {k} | {subs[k]['status']} | {cell(subs[k]['evidence'])} |")
    md += ["", "## Supplementary (never part of any PASS) and optional", "", "| Item | Status | Definition | Evidence |", "|---|---|---|---|"]
    for g in SUPP + ["AE-79"]:
        md.append(f"| {g} | {res[g]['status']} | {DEFS[g]} | {cell(res[g]['evidence'])} |")
    md += ["", "## Task 21 Tier R (r13; reported separately; never part of NS-86 or the exit code)", "",
           ("Contract receivers on the runner's loopback emulate FDDP's reading of the provider documentation (ADR-0011); "
            "nothing here is Slack or PagerDuty verification (SP-X stays BLOCKED)."), "",
           "| Criterion | Status | Definition | Evidence |", "|---|---|---|---|"]
    for g in ["SP-38"] + T21:
        md.append(f"| {g} | **{res[g]['status']}** | {DEFS[g]} | {cell(res[g]['evidence'])} |")
    md += [""]
    if flags:
        md += ["## Flags", ""] + [f"- {f}" for f in flags] + [""]
    md += ["## Runner steps (Run B)", "", "```text", *sl, "```", "",
           "## Sanitization", "", "```text", *read(os.path.join(out, "sanitize-report.txt")).strip().splitlines(), "```", ""]
    with open(os.path.join(out, "summary.md"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(md))
    for g in ["NS-86"] + NS + ["AE-55", "AE-79"] + SUPP + ["SP-38"] + T21:
        print(f"{g}: {res[g]['status']}")
    print("Overall: " + overall)
    s = res["NS-86"]["status"]
    return 0 if s == "PASS" else 1 if s == "FAIL" else 2


def main() -> int:
    if len(sys.argv) >= 6 and sys.argv[1] == "run-a":
        return run_a(sys.argv[2], sys.argv[3] == "1", int(sys.argv[4]), int(sys.argv[5]))
    if len(sys.argv) >= 5 and sys.argv[1] == "run-b":
        return run_b(sys.argv[2], int(sys.argv[3]), sys.argv[4])
    print(__doc__, file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main())

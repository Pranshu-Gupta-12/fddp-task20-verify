"""checker.py <checklists-dir> <repo-dir> <out-dir> [<audit-kit results.txt>] [<Run B summary.json>]

Turns the checklist rows into results, using what run-acceptance.sh recorded in
<out-dir> (steps.tsv, go/*.json, py/junit.xml, ts/vitest.json). `cmd:` checks are
run here, from the repo root. `job:audit-kit-Sn` comes from the audit kit's
results.txt (AE-79) when given; otherwise it is NOT RUN. r13: `job:tier-r-SP-3x`
(Task 21 Tier R, SP-35 to SP-38) comes from the Task 20 job's Run B summary.json
when given; otherwise it is NOT RUN.

Per check: PASS / FAIL / NOT RUN. Per row: FAIL if any check failed, else NOT RUN
if any did not run, else PASS; rows with a `review` check also need the owner
(REVIEW). Writes <out-dir>/RESULTS.md and results.json. Exit 1 if any row is FAIL
or NOT RUN, else 0.
"""
import glob
import json
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from collections import defaultdict

cdir, repo, out = sys.argv[1], os.path.abspath(sys.argv[2]), sys.argv[3]
kit = sys.argv[4] if len(sys.argv) > 4 and os.path.isfile(sys.argv[4]) else None
runb = sys.argv[5] if len(sys.argv) > 5 and os.path.isfile(sys.argv[5]) else None

# ---- recorded evidence ----
steps = {}
if os.path.isfile(os.path.join(out, 'steps.tsv')):
    for line in open(os.path.join(out, 'steps.tsv'), encoding='utf-8'):
        k, _, v = line.rstrip('\n').partition('\t')
        steps[k] = int(v) if v.strip().lstrip('-').isdigit() else -1

go = defaultdict(dict)  # module -> top-level test -> pass|fail|skip
for f in glob.glob(os.path.join(out, 'go', '**', '*.json'), recursive=True):
    mod = os.path.relpath(f, os.path.join(out, 'go'))[:-5].replace(os.sep, '/')
    for line in open(f, encoding='utf-8', errors='replace'):
        try:
            ev = json.loads(line)
        except ValueError:
            continue
        t, a = ev.get('Test'), ev.get('Action')
        if t and '/' not in t and a in ('pass', 'fail', 'skip'):
            prev = go[mod].get(t)
            go[mod][t] = 'fail' if 'fail' in (a, prev) else a

py = defaultdict(dict)  # project -> "file::name" -> status
# r8: one junit file per Python project.
for jname, proj in (('junit.xml', 'packages/drift-engine'), ('stats-junit.xml', 'workers/baseline-stats-worker'),
                    ('batch-junit.xml', 'workers/batch-worker'),  # Task 26
                    ('sdk-junit.xml', 'sdks/python-sdk')):  # Task 46
    jf = os.path.join(out, 'py', jname)
    if not os.path.isfile(jf):
        continue
    for tc in ET.parse(jf).iter('testcase'):
        f = tc.get('classname', '').replace('.', '/') + '.py'
        st = 'fail' if tc.find('failure') is not None or tc.find('error') is not None else 'skip' if tc.find('skipped') is not None else 'pass'
        key = f + '::' + re.sub(r'\[.*\]$', '', tc.get('name', ''))  # parametrized cases fold into their test
        prev = py[proj].get(key)
        py[proj][key] = 'fail' if 'fail' in (st, prev) else 'skip' if 'skip' in (st, prev) else st

ts = defaultdict(dict)  # project -> "file::title" -> status
vf = os.path.join(out, 'ts', 'vitest.json')
if os.path.isfile(vf):
    for fr in json.load(open(vf, encoding='utf-8')).get('testResults', []):
        path = fr.get('name', '').replace('\\', '/')
        rel = path.split('apps/web-dashboard/', 1)[-1]
        for ar in fr.get('assertionResults', []):
            st = {'passed': 'pass', 'failed': 'fail'}.get(ar.get('status'), 'skip')
            ts['apps/web-dashboard'][rel + '::' + ar.get('title', '')] = st

kitres = defaultdict(list)  # S1..S8 -> [PASS|FAIL|...]
if kit:
    for line in open(kit, encoding='utf-8', errors='replace'):
        m = re.match(r'^(PASS|FAIL|NOT COVERED|NOT RUN)\s+(S\d)\b', line)
        if m:
            kitres[m.group(2)].append(m.group(1))

tier_r = {}  # r13: SP-35..SP-38 -> {status, evidence} from the Run B summary
if runb:
    try:
        with open(runb, encoding='utf-8') as fh:
            tier_r = {k: v for k, v in json.load(fh).get('results', {}).items() if k.startswith('SP-')}
    except ValueError:
        tier_r = {}


# CHECKER_REUSE_CMD=<earlier results.json>: re-evaluate without re-running `cmd:` checks.
REUSED_CMD = {}
if os.environ.get('CHECKER_REUSE_CMD'):
    for r in json.load(open(os.environ['CHECKER_REUSE_CMD'], encoding='utf-8'))['rows']:
        for c in r['checks']:
            if c['check'].startswith('cmd:'):
                REUSED_CMD[c['check']] = (c['status'], c['detail'] + ' (recorded by CI)')

# Steps that can only be tested once the dev stack is up: if dev-stack-healthy failed,
# their failure says nothing about their own requirement, so they are NOT RUN (blocked).
NEEDS_STACK = {s: 'dev-stack-healthy' for s in (
    'dev-stack-kafka-from-host', 'dev-stack-down-keeps-volumes', 'dev-stack-minio-version', 'harness-setup', 'harness-roles', 'ts-migrate',
    'db-migrate-all', 'db-migrate-rerun', 'db-11-tables', 'db-tenant-id-columns', 'db-rls-enabled-11',
    'db-app-role', 'db-rls-isolation', 'db-tenant-status', 'db-tenant-retention',
    'db-0022-stats-columns', 'db-0022-retention-format', 'db-0022-roles', 'e2e-baseline-chain',
    'db-0024-roles', 'db-0024-grant-matrix', 'db-0024-login-probes', 'db-0024-fail-closed', 'ts-0004-writer',
    'db-0025-gateway-role', 'gateway-e2e', 'login-e2e', 'harness-assertion-key', 'db-assertions',
    'db-0027-batch-role', 'ts-0006-batch', 'batch-e2e',
    'db-0028-performance-spec', 'ts-0007-concept', 'concept-e2e',
    'db-0029-backfill', 'ts-0008-reprocess', 'backfill-e2e',
    'db-0030-concept-queue', 'concept-alert-e2e',
    'db-0031-worker-logins', 'notify-e2e',
    'db-0032-alert-engine-login',
    'db-0033-alerts-api', 'alerts-e2e',
    'db-0034-users', 'accounts-e2e',
    'db-0035-api-keys', 'apikeys-e2e',
    'db-0036-audit-log', 'auditlog-e2e',
    'db-0037-usage', 'usage-e2e',
    'db-0038-batch-upload', 'batch-upload-e2e',
    'db-0039-escalation', 'escalation-e2e',
    'db-0040-rolling-baselines', 'ts-0009-regression', 'rolling-regression-e2e',
    'db-0041-drift-exports', 'ts-0010-metrics-export', 'drift-export-e2e',
    'db-0042-model-repair', 'db-0043-health')}


def pick(names, pattern):
    """Matches for a name, a 'prefix*', or '*'."""
    if pattern == '*':
        return list(names)
    if pattern.endswith('*'):
        return [n for n in names if n.startswith(pattern[:-1])]
    return [n for n in names if n == pattern]


def verdict(statuses, what):
    if not statuses:
        return 'NOT RUN', f'{what}: no result recorded'
    if 'fail' in statuses:
        return 'FAIL', f'{what}: {statuses.count("fail")} failed'
    if 'skip' in statuses:
        return 'NOT RUN', f'{what}: {statuses.count("skip")} skipped'
    return 'PASS', f'{what}: {len(statuses)} passed'


def check(ref):
    kind = ref.split(':', 1)[0]
    if ref == 'review':
        return 'REVIEW', 'owner review'
    if kind == 'go':
        _, mod, name = ref.split(':', 2)
        ms = pick(go.get(mod, {}), name)
        return verdict([go[mod][n] for n in ms], ref)
    if kind in ('py', 'ts'):
        _, proj, rest = ref.split(':', 2)
        fpat, name = rest.split('::', 1)
        table = (py if kind == 'py' else ts).get(proj, {})
        ms = [k for k in table
              if (fpat == '*' or k.split('::', 1)[0] == fpat) and pick([k.split('::', 1)[1]], name)]
        return verdict([table[k] for k in ms], ref)
    if kind == 'job':
        sid = ref[4:]
        m = re.match(r'tier-r-(SP-3[5-8])$', sid)
        if m:
            r = tier_r.get(m.group(1))
            if not r:
                return 'NOT RUN', f'{ref}: no Task 21 Tier R result' + ('' if runb else ' (Run B summary.json not supplied)')
            st = r.get('status', 'NOT RUN')
            return (st if st in ('PASS', 'FAIL') else 'NOT RUN'), f'{ref}: {st} — ' + str(r.get('evidence', ''))[:300]
        m = re.match(r'audit-kit-(S\d)$', sid)
        if m:
            r = kitres.get(m.group(1))
            if not r:
                return 'NOT RUN', f'{ref}: no audit-kit result' + ('' if kit else ' (AE-79 results not supplied)')
            return ('FAIL' if 'FAIL' in r else 'NOT RUN' if any(x != 'PASS' for x in r) else 'PASS'), f'{ref}: {r.count("PASS")}/{len(r)} PASS'
        if sid not in steps:
            return 'NOT RUN', f'{ref}: step did not run'
        dep = NEEDS_STACK.get(sid)
        if dep and steps.get(dep, 1) != 0:
            return 'NOT RUN', f'{ref}: blocked ({dep} failed, so this step could not be tested)'
        return ('PASS' if steps[sid] == 0 else 'FAIL'), f'{ref}: exit {steps[sid]}'
    if kind == 'cmd':
        if ref in REUSED_CMD:  # offline re-evaluation: keep the result CI recorded
            return REUSED_CMD[ref]
        cmd = ref[4:].replace('\\|', '|')
        try:
            p = subprocess.run(['bash', '-c', cmd], cwd=repo, capture_output=True, text=True, timeout=900)
            return ('PASS' if p.returncode == 0 else 'FAIL'), f'cmd exit {p.returncode}' + ('' if p.returncode == 0 else ': ' + (p.stdout + p.stderr).strip()[-300:])
        except subprocess.TimeoutExpired:
            return 'FAIL', 'cmd timed out'
    return 'FAIL', f'unknown check {ref}'


rows, order = [], {'FAIL': 0, 'NOT RUN': 1, 'PASS': 2}
for path in sorted(glob.glob(os.path.join(cdir, 'Task_*.md'))):
    task = os.path.basename(path)[:-3]
    for line in open(path, encoding='utf-8'):
        if not re.match(r'^\| (T\d\d[A-Z]?-\d\d|AC-\d\d|AUD-\d\d|SP-\d\d) ', line):
            continue
        cells = [c.strip() for c in re.split(r'(?<!\\)\|', line)[1:-1]]
        rid, req, chk = cells[0], cells[1], cells[2]
        results = [(r,) + check(r) for r in re.findall(r'`([^`]+)`', chk)]
        auto = [s for _, s, _ in results if s != 'REVIEW']
        status = min(auto, key=order.get) if auto else 'REVIEW'
        if auto and len(auto) < len(results):
            status += ' + REVIEW'
        rows.append({'task': task, 'id': rid, 'requirement': req, 'status': status,
                     'checks': [{'check': r, 'status': s, 'detail': d} for r, s, d in results]})

count = defaultdict(int)
for r in rows:
    count[r['status'].split(' + ')[0]] += 1
json.dump({'summary': dict(count), 'rows': rows}, open(os.path.join(out, 'results.json'), 'w', encoding='utf-8'), indent=1)
with open(os.path.join(out, 'RESULTS.md'), 'w', encoding='utf-8') as f:
    f.write('# Tasks 0-18 (and, since r13, Task 21) acceptance results\n\n')
    f.write('Summary: ' + ', '.join(f'{k} {v}' for k, v in sorted(count.items())) + f' (rows: {len(rows)})\n\n')
    f.write('"+ REVIEW" means the automated checks gave this result and the row also needs the owner.\n\n')
    task = None
    for r in rows:
        if r['task'] != task:
            task = r['task']
            f.write(f'\n## {task}\n\n| ID | Result | Evidence |\n|---|---|---|\n')
        ev = '; '.join(f"{c['status']}: {c['detail']}" for c in r['checks']).replace('|', '\\|').replace('\n', ' ')
        f.write(f"| {r['id']} | **{r['status']}** | {ev} |\n")
print('Summary:', dict(count), 'rows:', len(rows))
sys.exit(1 if count['FAIL'] or count['NOT RUN'] else 0)

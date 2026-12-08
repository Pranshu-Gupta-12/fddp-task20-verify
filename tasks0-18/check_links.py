"""check_links.py <repo-dir>: every relative Markdown link points at a file or folder that exists.

External links (http, https, mailto) and pure #anchors are not checked; a #fragment
after a path is ignored. Links inside fenced code blocks and inline code are ignored.
Exit 0 if all resolve, 1 otherwise.
"""
import os
import re
import sys

root = os.path.abspath(sys.argv[1])
LINK = re.compile(r'(?<!!)\[[^\]]*\]\(([^)\s]+)(?:\s+"[^"]*")?\)|!\[[^\]]*\]\(([^)\s]+)\)')
bad, checked = [], 0
for d, dirs, files in os.walk(root):
    dirs[:] = [x for x in dirs if x not in ('node_modules', '.git', 'dist')]
    for f in files:
        if not f.endswith('.md'):
            continue
        p = os.path.join(d, f)
        fence = False
        for n, line in enumerate(open(p, encoding='utf-8'), 1):
            if line.lstrip().startswith(('```', '~~~')):
                fence = not fence
                continue
            if fence:
                continue
            for m in LINK.finditer(re.sub(r'`[^`]*`', '', line)):
                target = m.group(1) or m.group(2)
                if re.match(r'^[a-z][a-z0-9+.-]*:', target, re.I) or target.startswith('#'):
                    continue
                path = target.split('#', 1)[0]
                if not path:
                    continue
                checked += 1
                full = os.path.normpath(os.path.join(root, path.lstrip('/')) if path.startswith('/') else os.path.join(d, path))
                if not os.path.exists(full):
                    bad.append(f'{os.path.relpath(p, root)}:{n}: {target}')
print(f'relative links checked: {checked}; broken: {len(bad)}')
for b in bad:
    print('  ' + b)
sys.exit(1 if bad else 0)

"""library_demo.py <site> <model id> <version id> <file> (Task 46).

A customer's program: it uses the installed Python library against the running
demo and prints what it got. Only demo_e2e.py calls it, with the interpreter the
library is installed for and the key in FDDP_API_KEY.
"""
import asyncio
import http.client
import json
import sys
import time

from fddp import AsyncClient, Client, InvalidData

site, model, version, file = sys.argv[1:]
where = {"url": site, "model_id": model, "version_id": version}
row = {"features": {"amount": 120.5, "shop": "books", "online": True}, "prediction": {"is_fraud": False}}

told_to_wait = []  # one entry for every answer 429, which the library does not show
answer = http.client.HTTPConnection.getresponse


def counted(connection):
    a = answer(connection)
    if a.status == 429:
        told_to_wait.append(a.headers["Retry-After"])
    return a


http.client.HTTPConnection.getresponse = counted


async def two():
    async with AsyncClient(**where) as c:
        return await asyncio.gather(c.send(**row), c.send(**row))


with Client(**where) as c:
    receipt = c.send(**row)
    c.send_outcome(receipt, {"is_fraud": True})
    receipts = {receipt, c.send(**row, outcome={"is_fraud": False}), *asyncio.run(two())}
    try:
        c.send({"amount": "a lot", "shop": "books"}, {"is_fraud": False})
        problems = []
    except InvalidData as e:
        problems = e.problems
    start = time.monotonic()
    pending = [c.send_in_background(**row) for _ in range(3000)]
    asked = time.monotonic() - start
    receipts |= {p.result(timeout=120) for p in pending}
    sent = time.monotonic() - start
    done = c.upload_file(file)

print(json.dumps({"receipts": len(receipts), "problems": problems, "asked": asked, "sent": sent, "waits": len(told_to_wait),
                  "file": [done.accepted, done.rejected, done.problems], "answered_later": receipt}))

#!/usr/bin/env python3
"""Synthetic payments file.  gen_file.py <out> <date YYYY-MM-DD> <rows> [bad_line]
bad_line: that line number (counting the header as line 1) gets a malformed amount."""
import random, sys
out, day, rows = sys.argv[1], sys.argv[2], int(sys.argv[3])
bad = int(sys.argv[4]) if len(sys.argv) > 4 else 0
rnd = random.Random(day)
with open(out, "w") as f:
    f.write("payment_id,account,amount_cents,currency,value_date\n")
    for i in range(1, rows + 1):
        line_no = i + 1
        amount = str(rnd.randint(500, 2_500_000))
        if line_no == bad:
            amount = "1,250.00"          # a human edited the file in a spreadsheet
        cur = rnd.choice(["USD", "USD", "USD", "MXN", "EUR"])
        f.write(f"PAY-{day.replace('-', '')}-{i:05d},ACC-{rnd.randint(10000, 99999)},{amount},{cur},{day}\n")

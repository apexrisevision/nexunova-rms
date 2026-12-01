# S · Imported JV-0029 booked a construction expense as salary; corrected to match QuickBooks

**Found** 2026-12-01 by Rashid Manzoor (CFO), while reconciling NexuFinance with QuickBooks. He had already
corrected QuickBooks.
**Status** CORRECTED 2026-12-01 on his instruction, by migration `20261201a_jv0029_reclass_to_construction.sql`
(applied as 20261201080948). Dry run: `scripts/dryrun-20261201a.js`.

## What was wrong

JV-0029 (05-May-2026) is one of the vouchers imported from QuickBooks history on 2026-09-18. It booked 50,000
paid by FMH for Awami Market as Dr 70100 Salaries & Wages, with the memo "Paid to Rashid as salary April 2026".
The money was a construction expense paid for the site.

Imported vouchers cannot be edited or deleted from the screens (`nf_jv_save` / `nf_jv_delete`,
docs/AUDIT_REPORT.md CRITICAL-3). So on the same morning a plain journal voucher, JV-000033 (01-Dec-2026,
Dr 52500 / Cr 70100 50,000, not for IIF export), was posted as a temporary reversal.

## What was done

- **JV-0029 line 1 only:**
  - 70100 → **52500 Other Construction Material**;
  - party **Rashid Manzoor**;
  - memo "Construction expense paid for site construction (corrected to match QuickBooks per Rashid Manzoor, CFO, 01-Dec-2026)".
  - Line 2 (Cr 22100 FMH 50,000), the amounts, the date and the voucher number are unchanged.
- **JV-000033 deleted** through `nf_jv_delete`, with all of that function's own checks.
- **No guard or audit trigger was changed or disabled.** The leg guard has no imported-voucher lock (that lock
  lives only in the two functions), and JV-0029 has no closing day. The migration ran as Rashid's own login,
  for its transaction only. So the role check passed on his director role, and `nf_audit` names him as the actor.
- **`nf_audit` rows** 119518–119522:
  - the leg UPDATE, with before and after;
  - an explicit row with the reason "JV-0029 head corrected 70100->52500 to match QuickBooks; per CFO 01-Dec-2026";
  - the DELETE of JV-000033's two legs and its voucher.

## Numbers, verified live after the apply

| | Before | After |
|---|---|---|
| 70100 Salaries & Wages | 84,000 | 84,000 |
| 52500 Other Construction Material | 2,147,250 | 2,147,250 |
| 22100 FMH | -7,232,790 | -7,232,790 |
| Trial balance, every account (md5 of code:balance) | d699b796… | d699b796… |
| Total Dr = Cr | 505,852,143.25 | 505,802,143.25 (JV-000033's 50,000 left on both sides) |
| Posted vouchers | 664 | 663 |

JV-0029 still balances, Dr 50,000 = Cr 50,000.

## For next time

- An imported voucher is locked only at the function level. A correction to one is a migration, not a screen
  action.
- The lasting record is `nf_audit`. Do not rely on a reversal JV for that.
- 52500 is a Cost of Goods Sold head, not a cash or bank head. That is why no daily closing had to be reopened.
  A correction that touches cash or bank goes through the day it belongs to.

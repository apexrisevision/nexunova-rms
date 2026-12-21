-- APPLIED 2026-12-21 as version 20261221094007 (Rashid: "yes").
-- 20261221b: Sharose (Awami) staff -> accounts (Rashid, 21-Dec-2026: "isay accounts ya filling k features do
-- taakay saaray features hun us k pass like payment receive karna etc sab kuch").
--   * The Accounts role opens Collections, Receipt Vouchers (Record Payment), PDC, Payment Links, Ledgers, Sales,
--     Clients, Sales Agents, Reports, Documents, Transferred / Cancelled Units, and Sale Approval (Accounts prepares).
--   * Not changed: Sale Approval "Filing" (Naseer's step), her Awami project (view, 20261221a), her Print Voucher
--     tick, and her Reserve Desk access (that is her portal login, by name, not this role).
--   * Edit receipt stays owner/admin only; void follows the company's restriction, as for every Accounts login.
SELECT public._rms_actor('Rashid', 'owner');
SELECT set_config('rms.audit_reason', 'Sharose staff -> accounts (Rashid, 21-Dec-2026)', true);
UPDATE public.app_users SET role = 'accounts', updated_at = now()
 WHERE id = '0acfbd98-d948-4acc-bdcb-1a74dcc007d0' AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND role = 'staff';

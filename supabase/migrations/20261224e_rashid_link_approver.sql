-- APPLIED 2026-12-24 as version 20261224075104 (Rashid: "yes")
-- 20261224e: Rashid's own link account approved and made the approver (Rashid, 24-Dec-2026:
-- "signup kar diya hai, approve kar do"). His sign-up on the Awami link,
-- matched to his CRM row by mobile (the link account itself is separate from the CRM).
-- The applied SQL also checked his mobile number; it is left out of this copy because
-- the repo is public. The account id and company below are what decide the row.
UPDATE public.link_accounts
   SET status = 'approved', is_approver = true, decided_at = now(),
       decision_note = 'First approver, set by migration on Rashid''s word', updated_at = now()
 WHERE id = '4fc63346-a308-4bb7-a3a5-8ce8b67266fa'
   AND company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce'
   AND status = 'pending';
INSERT INTO public.link_access_log (account_id, link_id, action, note)
SELECT '4fc63346-a308-4bb7-a3a5-8ce8b67266fa', 'd8dc6234-8bff-45aa-a242-841d3bb983b9', 'approve',
       'First approver (migration 20261224e)'
 WHERE EXISTS (SELECT 1 FROM public.link_accounts WHERE id = '4fc63346-a308-4bb7-a3a5-8ce8b67266fa' AND is_approver);

-- ══ NexuFinance: the ledger login no longer reads the Unit-wise Token Ledger (20261203h) ══
-- APPLIED 03-Dec-2026 as 20261203120610, on Rashid's yes.
-- Requested by Rashid Manzoor (CFO), 03-Dec-2026: "token money ka ledger hata do" (for Sharose). Undoes 20261203f:
-- nf_get_token_register is back to accountant / director / viewer, exactly as before that migration. The ledger login keeps
-- the party list, the party balances and the party statement only.

CREATE OR REPLACE FUNCTION public.nf_get_token_register(p_company_id uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM public.nf_require_role(p_company_id, ARRAY['accountant','director','viewer']);
  PERFORM public.nf_assert_head_office(p_company_id);  -- not the site cash box login (20261118i)
  RETURN public._nf_token_ledger_body(p_company_id, p_from, p_to);
END
$function$;

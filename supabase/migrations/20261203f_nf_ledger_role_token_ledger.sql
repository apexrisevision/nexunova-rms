-- ══ NexuFinance: the ledger login also reads the Unit-wise Token Ledger (20261203f) ══
-- APPLIED 03-Dec-2026 as 20261203112419, on Rashid's yes.
-- Requested by Rashid Manzoor (CFO), 03-Dec-2026: "haan token ledger bhi khol do sharose ke liye".
-- nf_get_token_register takes the 'ledger' role (20261203a) as well; nothing else in it changes. Every other report
-- still refuses that role.

CREATE OR REPLACE FUNCTION public.nf_get_token_register(p_company_id uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM public.nf_require_role(p_company_id, ARRAY['accountant','director','viewer','ledger']);
  PERFORM public.nf_assert_head_office(p_company_id);  -- not the site cash box login (20261118i)
  RETURN public._nf_token_ledger_body(p_company_id, p_from, p_to);
END
$function$;

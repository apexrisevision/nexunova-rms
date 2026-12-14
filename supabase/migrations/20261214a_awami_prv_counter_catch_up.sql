-- 20261214a: Awami's payment-voucher counter (PRV, FY 2627) catches up with the vouchers already written.
-- PRV-2627-00095..97 were written on 12-Dec (NexuFinance receipts for GF-250/251 and Uzair Ahmad) without moving it,
-- so the next payment got 95 again and every SAF submit with a receipt (SAF-0048, 0049, 0050) stopped on
-- idx_payments_company_voucher_code. Only the counter moves; no payment, price or form changes.
UPDATE public.voucher_sequences vs
   SET seq = GREATEST(vs.seq, x.mx)
  FROM (SELECT max(substring(voucher_code FROM '^PRV-2627-(\d+)$')::int) mx
          FROM public.payments
         WHERE company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND voucher_code ~ '^PRV-2627-\d+$') x
 WHERE vs.company_id = '96d210e7-e63b-4ef0-b1d0-74e622eac7ce' AND vs.prefix = 'PRV' AND vs.year = '2627';

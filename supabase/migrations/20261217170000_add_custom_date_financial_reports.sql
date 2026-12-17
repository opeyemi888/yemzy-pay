-- Custom-date business financial reporting for Professional and Business/Enterprise.
CREATE OR REPLACE FUNCTION public.get_business_financial_report(
  p_business_id uuid,
  p_start_date date,
  p_end_date date
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid:=auth.uid();
  v_entitlement record;
  v_report_tier text;
  v_cutoff date;
  v_result jsonb;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required' USING errcode='28000'; END IF;
  IF NOT public.is_business_owner(p_business_id) THEN RAISE EXCEPTION 'Owner access required' USING errcode='42501'; END IF;
  SELECT * INTO v_entitlement FROM private.resolve_business_entitlement(p_business_id,'payroll.bulk_workspace');
  IF NOT FOUND THEN RAISE EXCEPTION 'Business subscription is not configured' USING errcode='55000'; END IF;
  v_report_tier:=v_entitlement.config->>'financial_reports';
  IF v_report_tier NOT IN ('detailed_payroll_employee_salary_monthly_annual_pdf_excel_custom_dates','executive_business_intelligence') THEN
    RAISE EXCEPTION 'Custom-date financial reports are not included in this subscription' USING errcode='42501';
  END IF;
  PERFORM private.assert_business_entitlement(p_business_id,'reports.advanced',1);
  IF p_start_date IS NULL OR p_end_date IS NULL OR p_end_date<p_start_date OR p_end_date>current_date THEN
    RAISE EXCEPTION 'Choose a valid completed date range' USING errcode='22023';
  END IF;
  v_cutoff:=private.payroll_history_cutoff(p_business_id)::date;
  IF v_cutoff IS NOT NULL AND p_start_date<v_cutoff THEN
    RAISE EXCEPTION 'The selected start date is older than this plan''s accessible financial history' USING errcode='22023';
  END IF;
  IF p_end_date-p_start_date>730 THEN RAISE EXCEPTION 'Financial reports are limited to the plan history window' USING errcode='22023'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.businesses b WHERE b.id=p_business_id AND b.currency='NGN') THEN
    RAISE EXCEPTION 'Business not found or unsupported currency' USING errcode='P0002';
  END IF;

  SELECT jsonb_build_object(
    'period',jsonb_build_object('start_date',p_start_date,'end_date',p_end_date),
    'summary',jsonb_build_object(
      'total_income_kobo',coalesce(sum(t.amount_kobo) FILTER(WHERE t.transaction_type='income' AND t.status='completed'),0),
      'total_expenses_kobo',coalesce(sum(t.amount_kobo) FILTER(WHERE t.transaction_type='expense' AND t.status='completed'),0),
      'transaction_count',count(t.id) FILTER(WHERE t.status='completed'),
      'net_kobo',coalesce(sum(t.amount_kobo) FILTER(WHERE t.transaction_type='income' AND t.status='completed'),0)
        -coalesce(sum(t.amount_kobo) FILTER(WHERE t.transaction_type='expense' AND t.status='completed'),0)
    ),
    'monthly_trend',(
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'month',to_char(g.month_start,'YYYY-MM-DD'),
        'income_kobo',coalesce(x.income_kobo,0),
        'expense_kobo',coalesce(x.expense_kobo,0),
        'net_kobo',coalesce(x.income_kobo,0)-coalesce(x.expense_kobo,0)
      ) ORDER BY g.month_start),'[]'::jsonb)
      FROM generate_series(date_trunc('month',p_start_date)::date,date_trunc('month',p_end_date)::date,interval '1 month') AS g(month_start)
      LEFT JOIN (
        SELECT date_trunc('month',transaction_date)::date AS month_start,
          sum(amount_kobo) FILTER(WHERE transaction_type='income') AS income_kobo,
          sum(amount_kobo) FILTER(WHERE transaction_type='expense') AS expense_kobo
        FROM private.business_transactions
        WHERE business_id=p_business_id AND status='completed' AND transaction_date BETWEEN p_start_date AND p_end_date
        GROUP BY date_trunc('month',transaction_date)::date
      ) x ON x.month_start=g.month_start
    ),
    'category_breakdown',(
      SELECT coalesce(jsonb_agg(jsonb_build_object('transaction_type',c.transaction_type,'category',c.category,'amount_kobo',c.amount_kobo,'transaction_count',c.transaction_count) ORDER BY c.amount_kobo DESC),'[]'::jsonb)
      FROM (
        SELECT transaction_type,category,sum(amount_kobo) AS amount_kobo,count(*) AS transaction_count
        FROM private.business_transactions
        WHERE business_id=p_business_id AND status='completed' AND transaction_date BETWEEN p_start_date AND p_end_date
        GROUP BY transaction_type,category
      ) c
    ),
    'payment_methods',(
      SELECT coalesce(jsonb_agg(jsonb_build_object('payment_method',m.payment_method,'amount_kobo',m.amount_kobo,'transaction_count',m.transaction_count) ORDER BY m.amount_kobo DESC),'[]'::jsonb)
      FROM (
        SELECT payment_method,sum(amount_kobo) AS amount_kobo,count(*) AS transaction_count
        FROM private.business_transactions
        WHERE business_id=p_business_id AND status='completed' AND transaction_type='income' AND transaction_date BETWEEN p_start_date AND p_end_date
        GROUP BY payment_method
      ) m
    ),
    'transactions',(
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id',x.id,'transaction_type',x.transaction_type,'amount_kobo',x.amount_kobo,
        'payment_method',x.payment_method,'category',x.category,'description',x.description,
        'transaction_date',x.transaction_date,'status',x.status,'created_at',x.created_at,
        'correction_of_transaction_id',x.correction_of_transaction_id
      ) ORDER BY x.transaction_date DESC,x.created_at DESC),'[]'::jsonb)
      FROM (
        SELECT * FROM private.business_transactions
        WHERE business_id=p_business_id AND transaction_date BETWEEN p_start_date AND p_end_date
        ORDER BY transaction_date DESC,created_at DESC LIMIT 500
      ) x
    )
  ) INTO v_result
  FROM private.business_transactions t
  WHERE t.business_id=p_business_id AND t.transaction_date BETWEEN p_start_date AND p_end_date;

  RETURN v_result;
END;
$function$;
REVOKE ALL ON FUNCTION public.get_business_financial_report(uuid,date,date) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_business_financial_report(uuid,date,date) TO authenticated;

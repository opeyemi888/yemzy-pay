REVOKE ALL PRIVILEGES ON TABLE
  public.business_members,
  public.businesses,
  public.employee_bank_details,
  public.employees,
  public.profiles
FROM anon, authenticated, service_role;

GRANT SELECT ON TABLE
  public.business_members,
  public.businesses,
  public.employee_bank_details,
  public.profiles
TO authenticated;

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE
  public.business_members,
  public.businesses,
  public.employee_bank_details,
  public.employees,
  public.profiles
TO service_role;

REVOKE ALL ON FUNCTION public.protect_business_verification() FROM PUBLIC, anon, authenticated, service_role;

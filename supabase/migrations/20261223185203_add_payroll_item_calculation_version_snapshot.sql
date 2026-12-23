ALTER TABLE private.payroll_items
  ADD COLUMN IF NOT EXISTS calculation_version_snapshot text NOT NULL DEFAULT 'v1';

COMMENT ON COLUMN private.payroll_items.calculation_version_snapshot IS
  'Version identifier for the payroll calculation rules used to produce this item snapshot. Bump the default in a migration when calculation rules change.';
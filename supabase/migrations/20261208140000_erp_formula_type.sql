-- ERP tables engine (FR-102 c): the Formula field type. Only the type check changes here;
-- the compiler, validation and protections follow in 20261208140001.
alter table public.erp_fields drop constraint erp_fields_type_check,
  add constraint erp_fields_type_check check (type = any (array['text', 'long_text', 'number', 'money', 'currency',
    'date', 'single_select', 'multi_select', 'checkbox', 'person', 'auto_number', 'link', 'lookup', 'rollup', 'formula']));

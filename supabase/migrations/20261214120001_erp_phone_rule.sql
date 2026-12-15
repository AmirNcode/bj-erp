-- FR-104: one phone rule. Dashes on save (erp_tidy) and a digits-only key for search / filters.
-- Both functions are checked against tests/fixtures/erp-phone-cases.json (SQL and TypeScript).

create or replace function private.erp_phone_format(p_s text) returns text
    language plpgsql immutable
    set search_path to ''
    as $$
declare v text := translate(regexp_replace(coalesce(p_s, ''), '^\s+|\s+$', '', 'g'),
                            '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
        s text := regexp_replace(v, '[ ()-]', '', 'g'); d text;
begin
  if s ~ '^(\+98|0098)[1-9][0-9]{9}$' then
    d := right(s, 10);
    return '+98-' || case when left(d, 1) = '9' then substr(d, 1, 3) || '-' || substr(d, 4, 3) || '-' || substr(d, 7)
                          else substr(d, 1, 2) || '-' || substr(d, 3, 4) || '-' || substr(d, 7) end;
  elsif s ~ '^09[0-9]{9}$' then
    return substr(s, 1, 4) || '-' || substr(s, 5, 3) || '-' || substr(s, 8);
  elsif s ~ '^0[0-9]{10}$' then
    return substr(s, 1, 3) || '-' || substr(s, 4, 4) || '-' || substr(s, 8);
  elsif s ~ '^[1-9][0-9]{9}$' then
    return substr(s, 1, 3) || '-' || substr(s, 4, 3) || '-' || substr(s, 7);
  end if;
  return v;
end $$;

create or replace function private.erp_phone_key(p_s text) returns text
    language sql immutable
    set search_path to ''
    as $$
  select regexp_replace(
    case when s ~ '^\+98' then '0' || substr(s, 4) when s ~ '^0098' then '0' || substr(s, 5) else s end,
    '[^0-9]', '', 'g')
  from (select regexp_replace(translate(coalesce(p_s, ''), '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789'),
                              '[ ()-]', '', 'g') as s) x;
$$;

revoke all on function private.erp_phone_format(text) from public, anon, authenticated;
revoke all on function private.erp_phone_key(text) from public, anon, authenticated;

create or replace function private.erp_tidy(p_type text, p_s text) RETURNS text
    LANGUAGE plpgsql IMMUTABLE
    SET search_path TO ''
    AS $_$
declare v text := regexp_replace(coalesce(p_s, ''), '^\s+|\s+$', '', 'g');
begin
  if p_type = 'email' then
    -- strict addr-spec: no ? & , = # % (they would inject mailto: parameters)
    if char_length(v) > 254 or v !~ '^[A-Za-z0-9._+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$' then return null; end if;
    return v;
  elsif p_type = 'url' then
    if v !~* '^https?://' then
      -- another scheme is refused; "host:8080" and "localhost:3000" (a digit after the colon) are host:port, not a scheme
      if v ~ '^[A-Za-z][A-Za-z0-9+.-]*:([^0-9]|$)' then return null; end if;
      v := 'https://' || v;
    end if;
    if char_length(v) > 2000 or v ~ '[[:space:]]' or v !~* '^https?://[^/?#:@[:space:]]+' then return null; end if;
    return v;
  elsif p_type = 'phone' then
    v := translate(v, '۰۱۲۳۴۵۶۷۸۹٠١٢٣٤٥٦٧٨٩', '01234567890123456789');
    if v !~ '^\+?[0-9 ()-]+$' or char_length(regexp_replace(v, '[^0-9]', '', 'g')) not between 4 and 20 then return null; end if;
    return private.erp_phone_format(v);
  end if;
  return null;
end; $_$;

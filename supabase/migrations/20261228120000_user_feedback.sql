-- User feedback (FR-106): short reports with screenshots, an admin tab, a copy for the home server.
-- Spec docs/specs/2026-12-28-user-feedback-design.md.
--
-- An item is saved or deleted whole, so its screenshots live here too. Both tables are left out of
-- every dump (BJ_DUMP_SKIP in deploy/lib/common.sh). Clearing leaves a marker (id and times) until
-- the home server confirms the clear, so its copy always hears about it.

create table private.user_feedback (
  id uuid primary key,
  company_id uuid not null references public.companies(id) on delete cascade,
  user_id uuid references public.profiles(id) on delete set null,
  personnel_no text,
  body text,
  meta jsonb,
  created_at timestamptz not null,
  saved_at timestamptz,
  exported_at timestamptz,
  fetched_at timestamptz,
  cleared_at timestamptz,
  constraint user_feedback_body check (char_length(body) between 1 and 2000),
  constraint user_feedback_content check (body is not null or cleared_at is not null),
  constraint user_feedback_saved_or_cleared check (saved_at is null or cleared_at is null)
);
create index user_feedback_company_created_idx on private.user_feedback(company_id, created_at desc);
create index user_feedback_user_idx on private.user_feedback(user_id, created_at);

create table private.user_feedback_images (
  feedback_id uuid not null references private.user_feedback(id) on delete cascade,
  position smallint not null check (position between 1 and 3),
  data bytea not null,
  primary key (feedback_id, position),
  constraint user_feedback_images_jpeg check (substring(data from 1 for 3) = '\xffd8ff'::bytea),
  constraint user_feedback_images_size check (octet_length(data) <= 409600)
);
-- JPEG does not compress further.
alter table private.user_feedback_images alter column data set storage external;

alter table private.user_feedback enable row level security;
alter table private.user_feedback_images enable row level security;
revoke all on private.user_feedback, private.user_feedback_images from public, anon, authenticated, service_role;

comment on table private.user_feedback is 'FR-106: reached only through app_submit_feedback, app_admin_feedback* and private.feedback_*. Never in a dump.';
comment on table private.user_feedback_images is 'FR-106: private screenshots, JPEG only. Never in a dump.';

-- Every function that writes takes this lock first: limits are exact, and a clear cannot cross a
-- confirmation from the home server.
create function private.feedback_lock() returns void
language sql security definer set search_path = '' as $$
  select pg_advisory_xact_lock(hashtextextended('user_feedback', 0));
$$;

-- Removes the content and the sender; the caller holds the lock. The marker must go out next.
create function private.feedback_empty(p_ids uuid[]) returns void
language sql security definer set search_path = '' as $$
  delete from private.user_feedback_images where feedback_id = any(p_ids);
  update private.user_feedback
     set body = null, meta = null, personnel_no = null, user_id = null, exported_at = null
   where id = any(p_ids) and cleared_at is not null;
$$;

create function public.app_submit_feedback(p_id uuid, p_body text, p_meta jsonb, p_images text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := auth.uid();
  v_company uuid := private.caller_company();
  v_body text;
  v_meta jsonb;
  v_images bytea[] := '{}';
  v_image text;
  v_new bigint := 0;
  v_owner uuid;
  v_now timestamptz;
begin
  if v_user is null or v_company is null then
    raise exception 'feedback: not allowed' using errcode = '42501';
  end if;

  -- Any data or constraint error becomes one fixed message: the original would quote the text.
  begin
    v_body := regexp_replace(replace(p_body, E'\r\n', E'\n'), '[\u0001-\u0008\u000b-\u001f\u007f-\u009f]', '', 'g');
    v_body := regexp_replace(v_body, '^\s+|\s+$', '', 'g');
    if p_id is null or v_body is null or char_length(v_body) not between 1 and 2000
       or coalesce(jsonb_typeof(p_meta), 'null') not in ('object', 'null')
       or coalesce(cardinality(p_images), 0) > 3 then
      raise exception using errcode = '22023';
    end if;

    select coalesce(jsonb_object_agg(k.key, left(regexp_replace(p_meta ->> k.key, '[\u0001-\u001f\u007f-\u009f]', '', 'g'), k.max)), '{}')
      into v_meta
      from (values ('page', 300), ('locale', 5), ('app_version', 64), ('user_agent', 400),
                   ('screen', 20), ('window', 20), ('display', 20)) k(key, max)
     where jsonb_typeof(p_meta -> k.key) = 'string'
       and (k.key <> 'display' or p_meta ->> 'display' in ('browser', 'standalone'));

    foreach v_image in array coalesce(p_images, '{}') loop
      -- 409,600 bytes are 546,136 base64 characters: check before decoding.
      if v_image is null or length(v_image) > 546136 then raise exception using errcode = '22023'; end if;
      v_images := v_images || decode(v_image, 'base64');
      v_new := v_new + octet_length(v_images[cardinality(v_images)]);
    end loop;

    perform private.feedback_lock();
    select user_id into v_owner from private.user_feedback where id = p_id;
    if found then
      if v_owner is distinct from v_user then raise exception using errcode = '22023'; end if;
      return; -- a repeated send of the same item
    end if;

    v_now := clock_timestamp(); -- after the lock, so no item appears later with an earlier time
    if (select count(*) from private.user_feedback
         where user_id = v_user and created_at > v_now - interval '24 hours') >= 10 then
      raise exception 'feedback: daily limit' using errcode = 'P0001';
    end if;
    if v_new > 0 and v_new + (select coalesce(sum(octet_length(i.data)), 0)
                                from private.user_feedback_images i
                                join private.user_feedback f on f.id = i.feedback_id
                               where f.company_id = v_company) > 104857600 then
      raise exception 'feedback: storage full' using errcode = 'P0001';
    end if;

    insert into private.user_feedback(id, company_id, user_id, personnel_no, body, meta, created_at)
      select p_id, v_company, v_user, p.personnel_no, v_body, v_meta, v_now
        from public.profiles p where p.id = v_user;
    insert into private.user_feedback_images(feedback_id, position, data)
      select p_id, i.n, i.data from unnest(v_images) with ordinality i(data, n);
  exception when data_exception or integrity_constraint_violation then
    raise exception 'feedback: invalid input' using errcode = '22023';
  end;
end $$;

create function public.app_admin_feedback(p_before timestamptz default null, p_limit int default 50) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_company uuid := private.require_admin();
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), 100);
begin
  return (
    with page as (
      select f.*, row_number() over (order by f.created_at desc) n
        from private.user_feedback f
       where f.company_id = v_company and f.cleared_at is null
         and (p_before is null or f.created_at < p_before)
       order by f.created_at desc
       limit v_limit + 1
    )
    select jsonb_build_object(
      'items', coalesce((select jsonb_agg(jsonb_build_object(
          'id', g.id, 'created_at', g.created_at, 'name', p.full_name, 'personnel_no', g.personnel_no,
          'body', g.body, 'meta', g.meta, 'saved', g.saved_at is not null,
          'images', (select coalesce(jsonb_agg(i.position order by i.position), '[]')
                       from private.user_feedback_images i where i.feedback_id = g.id)) order by g.n)
        from page g left join public.profiles p on p.id = g.user_id where g.n <= v_limit), '[]'),
      'newest', (select g.created_at from page g where g.n = 1),
      'next', (select g.created_at from page g
                where g.n = v_limit and exists (select 1 from page x where x.n > v_limit)),
      'unsaved', (select count(*) from private.user_feedback f
                   where f.company_id = v_company and f.cleared_at is null and f.saved_at is null),
      'image_bytes', (select coalesce(sum(octet_length(i.data)), 0)
                        from private.user_feedback_images i
                        join private.user_feedback f on f.id = i.feedback_id
                       where f.company_id = v_company))
  );
end $$;

create function public.app_admin_feedback_image(p_id uuid, p_position int) returns text
language plpgsql stable security definer set search_path = '' as $$
declare v_company uuid := private.require_admin();
begin
  return (select replace(encode(i.data, 'base64'), E'\n', '')
            from private.user_feedback_images i
            join private.user_feedback f on f.id = i.feedback_id
           where f.id = p_id and i.position = p_position
             and f.company_id = v_company and f.cleared_at is null);
end $$;

create function public.app_admin_feedback_save(p_id uuid, p_saved boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare v_company uuid := private.require_admin();
begin
  perform private.feedback_lock();
  update private.user_feedback
     set saved_at = case when p_saved then coalesce(saved_at, now()) end
   where id = p_id and company_id = v_company and cleared_at is null;
  if not found then raise exception 'not found' using errcode = 'P0002'; end if;
end $$;

create function public.app_admin_feedback_clear(p_upto timestamptz) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_company uuid := private.require_admin();
  v_ids uuid[];
begin
  if p_upto is null then raise exception 'feedback: invalid input' using errcode = '22023'; end if;
  perform private.feedback_lock();
  with cleared as (
    update private.user_feedback
       set cleared_at = now(), exported_at = null
     where company_id = v_company and cleared_at is null and saved_at is null and created_at <= p_upto
    returning id)
  select coalesce(array_agg(id), '{}') into v_ids from cleared;
  -- Items the home server has not fetched keep their content until it has (or for 7 days).
  perform private.feedback_empty(array(
    select id from private.user_feedback where id = any(v_ids) and fetched_at is not null));
  if cardinality(v_ids) > 0 then
    -- audit_log is in the backups: a count, never text.
    insert into public.audit_log(actor_id, action, entity, after)
      values (auth.uid(), 'feedback.clear', 'user_feedback', jsonb_build_object('count', cardinality(v_ids)));
  end if;
  return cardinality(v_ids);
end $$;

-- For deploy/liara/feedback-export.sh. One JSON object per row: clear markers, then unfetched items.
create function private.feedback_export(p_max_bytes int default 2000000) returns setof text
language plpgsql security definer set search_path = '' as $$
declare
  r record;
  v_row text;
  v_size bigint := 0;
  v_first boolean := true;
begin
  perform private.feedback_lock();
  for r in
    select f.*, f.body is null as marker from private.user_feedback f
     where f.body is null or f.fetched_at is null
     order by f.body is null desc, f.exported_at nulls first, f.created_at
     limit 200
  loop
    if r.marker then
      v_row := jsonb_build_object('type', 'cleared', 'id', r.id, 'cleared_at', r.cleared_at)::text;
    else
      v_row := jsonb_build_object('type', 'item', 'id', r.id, 'created_at', r.created_at, 'cleared_at', r.cleared_at,
        'personnel_no', r.personnel_no, 'body', r.body, 'meta', r.meta,
        'images', (select coalesce(jsonb_agg(replace(encode(i.data, 'base64'), E'\n', '') order by i.position), '[]')
                     from private.user_feedback_images i where i.feedback_id = r.id))::text;
    end if;
    v_size := v_size + octet_length(v_row);
    exit when v_size > p_max_bytes and not v_first;
    v_first := false;
    update private.user_feedback set exported_at = clock_timestamp() where id = r.id;
    return next v_row;
  end loop;
end $$;

-- p = [{"id": uuid, "state": "stored" | "cleared"}]. Returns how many rows changed.
create function private.feedback_ack(p jsonb) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_stored uuid[];
  v_cleared uuid[];
  v_count int;
  v_deleted int;
begin
  perform private.feedback_lock();
  select coalesce(array_agg((a ->> 'id')::uuid) filter (where a ->> 'state' = 'stored'), '{}'),
         coalesce(array_agg((a ->> 'id')::uuid) filter (where a ->> 'state' = 'cleared'), '{}')
    into v_stored, v_cleared
    from jsonb_array_elements(p) a;
  update private.user_feedback set fetched_at = now()
   where id = any(v_stored) and fetched_at is null and body is not null;
  get diagnostics v_count = row_count;
  -- Cleared between the export and this confirmation.
  perform private.feedback_empty(array(
    select id from private.user_feedback where id = any(v_stored) and cleared_at is not null and body is not null));
  delete from private.user_feedback where id = any(v_cleared) and cleared_at is not null;
  get diagnostics v_deleted = row_count;
  return v_count + v_deleted;
end $$;

-- Called after the daily backup: a cleared item does not wait for the home server longer than 7 days.
create function private.feedback_gc() returns integer
language plpgsql security definer set search_path = '' as $$
declare v_ids uuid[];
begin
  perform private.feedback_lock();
  v_ids := array(select id from private.user_feedback
                  where cleared_at < now() - interval '7 days' and body is not null);
  perform private.feedback_empty(v_ids);
  return cardinality(v_ids);
end $$;

-- Default privileges give new public functions to anon and authenticated.
revoke all on function
  public.app_submit_feedback(uuid, text, jsonb, text[]),
  public.app_admin_feedback(timestamptz, int),
  public.app_admin_feedback_image(uuid, int),
  public.app_admin_feedback_save(uuid, boolean),
  public.app_admin_feedback_clear(timestamptz)
from public, anon;
grant execute on function
  public.app_submit_feedback(uuid, text, jsonb, text[]),
  public.app_admin_feedback(timestamptz, int),
  public.app_admin_feedback_image(uuid, int),
  public.app_admin_feedback_save(uuid, boolean),
  public.app_admin_feedback_clear(timestamptz)
to authenticated;
revoke all on function
  private.feedback_lock(), private.feedback_empty(uuid[]), private.feedback_export(int),
  private.feedback_ack(jsonb), private.feedback_gc()
from public, anon, authenticated, service_role;

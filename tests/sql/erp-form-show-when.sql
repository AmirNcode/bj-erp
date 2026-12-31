-- ERP forms "show only when" (FR-107 part B): the visibility rule, what a form may save, and what a submit refuses.
-- Run ONLY in a disposable synthetic database, as supabase_admin. Starts and rolls back its own transaction.
\set ON_ERROR_STOP on
-- As in the API's sessions: an UPDATE or DELETE without WHERE is refused.
load 'safeupdate';
begin;
drop index public.user_roles_one_admin;
create temp table sl_fx(k text primary key,id uuid not null);
grant select on sl_fx to authenticated;
create function pg_temp.fx(p_key text) returns uuid language sql as $$ select id from sl_fx where k=p_key; $$;
create function pg_temp.expect(p_label text,p_actual text,p_expected text) returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'FAIL %: expected %, got %',p_label,p_expected,p_actual; end if;
  raise notice 'PASS %',p_label;
end; $$;
-- {name} becomes a fixture id.
create function pg_temp.j(s text) returns text language plpgsql as $$
declare r record;
begin
  for r in select * from sl_fx loop s:=replace(s,'{'||r.k||'}',r.id::text); end loop;
  return s;
end; $$;
create function pg_temp.login(p_key text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fx(p_key),'role','authenticated')::text,true);
end; $$;
-- A call as a person: its jsonb result, or the error detail, or {"error":"<state> <message>"}.
create function pg_temp.api(p_key text,p_sql text) returns jsonb language plpgsql as $$
declare d text; v jsonb;
begin
  perform pg_temp.login(p_key);
  execute 'set local role authenticated';
  begin execute 'select to_jsonb('||pg_temp.j(p_sql)||')' into v;
  exception when others then
    get stacked diagnostics d = pg_exception_detail;
    v:=(case when d like '{%' then d::jsonb else '{}' end)||jsonb_build_object('error',sqlstate||' '||sqlerrm);
  end;
  execute 'reset role'; return v;
end; $$;
create function pg_temp.keep(p_key text,p jsonb) returns void language plpgsql as $$
begin
  if not p ? 'id' then raise exception 'fixture % failed: %',p_key,p; end if;
  insert into sl_fx values(p_key,(p->>'id')::uuid);
end; $$;
create function pg_temp.tbl(k text) returns void language plpgsql as $$
begin
  perform pg_temp.keep(k,pg_temp.api('admin',format('public.app_erp_save_table(%L::jsonb)',pg_temp.j('{"module_id":"{M}","name_en":"'||k||'"}'))));
  insert into sl_fx select lower(k)||'_title',primary_field_id from public.erp_tables where id=pg_temp.fx(k);
end; $$;
create function pg_temp.f(k text,t text,ty text,c text default '{}') returns void language plpgsql as $$
begin
  perform pg_temp.keep(k,pg_temp.api('admin',format('public.app_erp_save_field(%L::jsonb)',
    pg_temp.j('{"table_id":"{'||t||'}","type":"'||ty||'","name_en":"'||k||'","config":'||c||'}'))));
end; $$;
create function pg_temp.i(k text,p_rest text default '') returns text language sql as $$
  select '{"t":"field","field_id":"{'||k||'}","required":false'||p_rest||'}'; $$;
create function pg_temp.w(p_ctl text,p_vals text default 'true') returns text language sql as $$
  select ',"show_when":{"field_id":"{'||p_ctl||'}","values":'||p_vals||'}'; $$;
-- a form as the admin: new when p_key is unknown
create function pg_temp.form(p_key text,p_table text,p_kind text,p_items text) returns jsonb language plpgsql as $$
declare v jsonb;
begin
  v:=pg_temp.api('admin',format('public.app_erp_save_form(%L::jsonb)',pg_temp.j(case when pg_temp.fx(p_key) is null
    then '{"table_id":"{'||p_table||'}","kind":"'||p_kind||'","name_en":"'||p_key||'","items":['||p_items||']}'
    else '{"id":"{'||p_key||'}","base_version":'||(select version from public.erp_forms where id=pg_temp.fx(p_key))||',"items":['||p_items||']}' end)));
  if v ? 'id' and pg_temp.fx(p_key) is null then perform pg_temp.keep(p_key,v); end if;
  return v;
end; $$;
create function pg_temp.sv(p_form text) returns int language sql as $$
  select t.schema_version from public.erp_tables t join public.erp_forms f on f.table_id=t.id where f.id=pg_temp.fx(p_form); $$;
create function pg_temp.ver(p_row text) returns int language sql as $$ select version from public.erp_rows where id=pg_temp.fx(p_row); $$;
create function pg_temp.submit(p_user text,p_form text,p_row text,p_cells text,p_base int default null,p_schema int default null,
    p_op uuid default null,p_new text default null) returns jsonb language sql as $$
  select pg_temp.api(p_user,format('public.app_erp_submit_form(%L,%s,%s,%L::jsonb,%L,%s,%L,%L::jsonb)',pg_temp.fx(p_form),
    (select version from public.erp_forms where id=pg_temp.fx(p_form)),coalesce(p_schema,pg_temp.sv(p_form)),p_cells,pg_temp.fx(p_row),
    coalesce(coalesce(p_base,pg_temp.ver(p_row))::text,'null'),p_op,p_new)); $$;
-- 'ok', or the reason with the field's name (and "new" for a sub-form's row)
create function pg_temp.r(p jsonb) returns text language sql as $$
  select case when p ? 'error' then concat_ws(' ',coalesce(p->>'reason',p->>'error'),(select k from sl_fx where id::text=p->>'field_id'),
    case when p ? 'new_row' then 'new' end) else 'ok' end; $$;
create function pg_temp.cell(p_row text,p_field text) returns text language sql as $$
  select coalesce((cells->(pg_temp.fx(p_field)::text))::text,'-') from public.erp_rows where id=pg_temp.fx(p_row); $$;
-- a grid save as the editor
create function pg_temp.grid(p_row text,p_cells text) returns void language plpgsql as $$
declare v jsonb;
begin
  v:=pg_temp.api('editor',format('public.app_erp_save_row(%L,%s,1000000,%L::jsonb)',pg_temp.fx(p_row),pg_temp.ver(p_row),pg_temp.j(p_cells)));
  if v ? 'error' then raise exception 'grid save failed: %',v; end if;
end; $$;
-- a row made in the grid by the editor, handed to p_user (a form-only person works on rows they created)
create function pg_temp.row(p_key text,p_user text,p_cells text) returns void language plpgsql as $$
begin
  perform pg_temp.keep(p_key,pg_temp.api('editor',format('public.app_erp_create_row(''{T}'',null,%L::jsonb)',pg_temp.j(p_cells))));
  update public.erp_rows set created_by=pg_temp.fx(p_user) where id=pg_temp.fx(p_key);
end; $$;

-- ---------------------------------------------------------------- the shared cases (lib/erp/forms.ts runs the same file)
do $$
declare c jsonb;
begin
  for c in select * from jsonb_array_elements($fx$
[
 {
  "name": "no rules",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "amount"
  ]
 },
 {
  "name": "box ticked",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "bond": true
  },
  "shown": [
   "bond",
   "amount",
   "note"
  ]
 },
 {
  "name": "box off",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "bond": false,
   "amount": {
    "a": "5",
    "c": "x"
   }
  },
  "shown": [
   "bond",
   "note"
  ]
 },
 {
  "name": "box empty",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "note"
  ]
 },
 {
  "name": "box null",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "bond": null
  },
  "shown": [
   "bond",
   "note"
  ]
 },
 {
  "name": "option chosen",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "won",
      "old-"
     ]
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      },
      {
       "id": "lost",
       "label_fa": "lost",
       "active": true
      },
      {
       "id": "old-",
       "label_fa": "old-",
       "active": false
      }
     ]
    }
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "status": "won"
  },
  "shown": [
   "status",
   "amount"
  ]
 },
 {
  "name": "another option",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "won",
      "old-"
     ]
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      },
      {
       "id": "lost",
       "label_fa": "lost",
       "active": true
      },
      {
       "id": "old-",
       "label_fa": "old-",
       "active": false
      }
     ]
    }
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "status": "lost"
  },
  "shown": [
   "status"
  ]
 },
 {
  "name": "no option",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "won",
      "old-"
     ]
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      },
      {
       "id": "lost",
       "label_fa": "lost",
       "active": true
      },
      {
       "id": "old-",
       "label_fa": "old-",
       "active": false
      }
     ]
    }
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "status"
  ]
 },
 {
  "name": "a retired option still on an old record",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "won",
      "old-"
     ]
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      },
      {
       "id": "lost",
       "label_fa": "lost",
       "active": true
      },
      {
       "id": "old-",
       "label_fa": "old-",
       "active": false
      }
     ]
    }
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "status": "old-"
  },
  "shown": [
   "status",
   "amount"
  ]
 },
 {
  "name": "retired item field is never shown",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": false,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "bond": true
  },
  "shown": [
   "bond",
   "note"
  ]
 },
 {
  "name": "broken: controller retired",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": false,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "amount",
   "note"
  ]
 },
 {
  "name": "broken: controller gone",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "amount",
   "note"
  ]
 },
 {
  "name": "broken: box became a list",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      }
     ]
    }
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "amount",
   "note"
  ]
 },
 {
  "name": "broken: list became a box",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "won",
      "old-"
     ]
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "status",
   "amount"
  ]
 },
 {
  "name": "broken: controller became text",
  "items": [
   {
    "t": "heading",
    "id": "h1",
    "text_fa": "ضمانت"
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "text",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "amount",
   "note"
  ]
 },
 {
  "name": "broken: controller not on the form",
  "items": [
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   },
   {
    "t": "field",
    "field_id": "note",
    "required": false
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   },
   {
    "id": "note",
    "type": "text",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "amount",
   "note"
  ]
 },
 {
  "name": "broken: controller has a rule itself",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "bond",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "won"
     ]
    }
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      },
      {
       "id": "lost",
       "label_fa": "lost",
       "active": true
      },
      {
       "id": "old-",
       "label_fa": "old-",
       "active": false
      }
     ]
    }
   },
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "status": "won"
  },
  "shown": [
   "status",
   "bond",
   "amount"
  ]
 },
 {
  "name": "broken: every chosen option retired",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "old-"
     ]
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      },
      {
       "id": "lost",
       "label_fa": "lost",
       "active": true
      },
      {
       "id": "old-",
       "label_fa": "old-",
       "active": false
      }
     ]
    }
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {
   "status": "won"
  },
  "shown": [
   "status",
   "amount"
  ]
 },
 {
  "name": "broken: no chosen option left in the list",
  "items": [
   {
    "t": "field",
    "field_id": "status",
    "required": false
   },
   {
    "t": "field",
    "field_id": "amount",
    "required": false,
    "show_when": {
     "field_id": "status",
     "values": [
      "gone"
     ]
    }
   }
  ],
  "fields": [
   {
    "id": "status",
    "type": "single_select",
    "active": true,
    "config": {
     "options": [
      {
       "id": "won",
       "label_fa": "won",
       "active": true
      },
      {
       "id": "lost",
       "label_fa": "lost",
       "active": true
      },
      {
       "id": "old-",
       "label_fa": "old-",
       "active": false
      }
     ]
    }
   },
   {
    "id": "amount",
    "type": "currency",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "status",
   "amount"
  ]
 },
 {
  "name": "broken: points at itself",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond"
  ]
 },
 {
  "name": "broken: field became an assignment",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "person",
    "active": true,
    "config": {
     "assign": true
    }
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "x"
  ]
 },
 {
  "name": "broken: field became link",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "link",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "x"
  ]
 },
 {
  "name": "broken: field became names",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "names",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "x"
  ]
 },
 {
  "name": "broken: field became province",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "province",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "x"
  ]
 },
 {
  "name": "broken: field became city",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "city",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "x"
  ]
 },
 {
  "name": "broken: field became auto_number",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "auto_number",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "x"
  ]
 },
 {
  "name": "broken: field became formula",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "formula",
    "active": true,
    "config": {}
   }
  ],
  "cells": {},
  "shown": [
   "bond",
   "x"
  ]
 },
 {
  "name": "an ordinary person field may hide",
  "items": [
   {
    "t": "field",
    "field_id": "bond",
    "required": false
   },
   {
    "t": "field",
    "field_id": "x",
    "required": false,
    "show_when": {
     "field_id": "bond",
     "values": true
    }
   }
  ],
  "fields": [
   {
    "id": "bond",
    "type": "checkbox",
    "active": true,
    "config": {}
   },
   {
    "id": "x",
    "type": "person",
    "active": true,
    "config": {
     "assign": false
    }
   }
  ],
  "cells": {},
  "shown": [
   "bond"
  ]
 }
]
$fx$::jsonb) loop
    perform pg_temp.expect('case: '||(c->>'name'),
      to_jsonb(private.erp_form_shown(c->'items',c->'fields',c->'cells'))::text,(c->'shown')::text);
  end loop;
end $$;

-- ---------------------------------------------------------------- fixture
do $$
declare co uuid:=gen_random_uuid(); dept uuid:=gen_random_uuid(); rid uuid; who record;
begin
  insert into public.companies(id,name) values(co,'Show-when fixture');
  insert into sl_fx values('company',co);
  insert into public.departments(id,company_id,name_fa,name_en,kind,code) values(dept,co,'آزمایش','Fixture HQ','office','SW');
  for who in select * from (values ('admin','9991507101'),('editor','9991507102'),('person','9991507103'),('stranger','9991507104')) t(k,code) loop
    insert into sl_fx values(who.k,gen_random_uuid());
    insert into auth.users(id,email) values(pg_temp.fx(who.k),who.code||'@erp-fixture.invalid');
    insert into public.profiles(id,company_id,department_id,employee_code,personnel_no,full_name,must_change_password,active)
      values(pg_temp.fx(who.k),co,dept,who.code,who.code,'Fixture '||who.k,false,true);
    insert into public.user_roles(user_id,role) values(pg_temp.fx(who.k),'employee');
  end loop;
  insert into public.user_roles(user_id,role) values(pg_temp.fx('admin'),'admin');
  for who in select * from (values ('edit_role','Show-when editor'),('form_role','Show-when form')) t(k,n) loop
    insert into public.roles(company_id,kind,name) values(co,'custom',who.n) returning id into rid;
    insert into sl_fx values(who.k,rid);
    insert into public.role_permissions values(rid,'erp','read');
  end loop;
  insert into public.user_roles(user_id,role_id) values(pg_temp.fx('editor'),pg_temp.fx('edit_role')),
    (pg_temp.fx('person'),pg_temp.fx('form_role')),(pg_temp.fx('stranger'),pg_temp.fx('form_role'));
end $$;
select pg_temp.keep('M',pg_temp.api('admin','public.app_erp_save_module(''{"name_en":"Show-when"}'')'));
select pg_temp.tbl('T');
select pg_temp.tbl('C');
select pg_temp.tbl('D');
do $$
declare t text; v jsonb;
begin
  foreach t in array array['T','C','D'] loop
    v:=pg_temp.api('admin','public.app_erp_set_access(''{'||t||'}'',''[{"role_id":"{edit_role}","level":"edit"},{"role_id":"{form_role}","level":"form"}]'')');
    if v ? 'error' then raise exception 'access: %',v; end if;
  end loop;
end $$;

select pg_temp.f('bond','T','checkbox');
select pg_temp.f('other_box','T','checkbox');
select pg_temp.f('amount','T','number');
select pg_temp.f('days','T','number');
select pg_temp.f('tag','T','single_select','{"options":[{"id":"x","name_en":"X","name_fa":"X"},{"id":"y","name_en":"Y","name_fa":"Y"}],"default":"x"}');
select pg_temp.f('kind','T','single_select','{"options":[{"id":"a","name_en":"A","name_fa":"A"},{"id":"b","name_en":"B","name_fa":"B"},{"id":"c","name_en":"C","name_fa":"C"}]}');
select pg_temp.f('note','T','text');
select pg_temp.f('log','T','text');
select pg_temp.f('who','T','person');
select pg_temp.f('boss','T','person','{"assign":true}');
select pg_temp.f('lnk','T','link','{"target_table_id":"{C}","multiple":true}');
select pg_temp.f('nm','T','names');
select pg_temp.f('prov','T','province');
select pg_temp.f('num','T','auto_number');
select pg_temp.f('cbox','C','checkbox');
select pg_temp.f('cnote','C','text');
select pg_temp.f('ctag','C','single_select','{"options":[{"id":"x","name_en":"X","name_fa":"X"}],"default":"x"}');

-- ---------------------------------------------------------------- what a form may save
do $$
declare v jsonb; x record; b text:=pg_temp.i('bond')||','||pg_temp.i('kind')||',';
begin
  for x in select * from (values
    ('a rule must be an object',          'amount',',"show_when":true'),
    ('a rule needs its field',            'amount',',"show_when":{"values":true}'),
    ('not its own field',                 'amount',pg_temp.w('amount')),
    ('a field of another table',          'amount',pg_temp.w('cbox')),
    ('a field that is no box or list',    'amount',pg_temp.w('note','["a"]')),
    ('a box takes true only',             'amount',pg_temp.w('bond','false')),
    ('a box takes no options',            'amount',pg_temp.w('bond','["a"]')),
    ('a list needs an option',            'amount',pg_temp.w('kind','[]')),
    ('a list takes no true',              'amount',pg_temp.w('kind','true')),
    ('an option that does not exist',     'amount',pg_temp.w('kind','["a","zz"]')),
    ('options are text',                  'amount',pg_temp.w('kind','[1]')),
    ('more than 50 options',              'amount',pg_temp.w('kind',(select jsonb_agg('a'::text)::text from generate_series(1,51)))),
    ('the box is not on the form',        'amount',pg_temp.w('other_box')),
    ('not a link',                        'lnk',pg_temp.w('bond')),
    ('not a name list',                   'nm',pg_temp.w('bond')),
    ('not an assignment person',          'boss',pg_temp.w('bond')),
    ('not a province',                    'prov',pg_temp.w('bond')),
    ('not an automatic number',           'num',pg_temp.w('bond'))) t(l,f,w) loop
    v:=pg_temp.api('admin',format('public.app_erp_save_form(%L::jsonb)',pg_temp.j('{"table_id":"{T}","kind":"update","name_en":"bad","items":['||b||pg_temp.i(x.f,x.w)||']}')));
    perform pg_temp.expect('refused: '||x.l,pg_temp.r(v),'bad_item '||x.f);
  end loop;
  v:=pg_temp.api('admin',format('public.app_erp_save_form(%L::jsonb)',pg_temp.j('{"table_id":"{T}","kind":"update","name_en":"bad","items":['||
    pg_temp.i('bond')||','||pg_temp.i('kind',pg_temp.w('bond'))||','||pg_temp.i('note',pg_temp.w('kind','["a"]'))||']}')));
  perform pg_temp.expect('refused: a rule on a field that has one itself',pg_temp.r(v),'bad_item note');
  v:=pg_temp.api('admin',format('public.app_erp_save_form(%L::jsonb)',pg_temp.j('{"table_id":"{T}","kind":"update","name_en":"bad","items":['||
    pg_temp.i('bond')||',{"t":"heading","id":"6f1f1c1e-0000-4000-8000-000000000001","text_fa":"x"'||pg_temp.w('bond')||'}]}')));
  perform pg_temp.expect('a heading keeps no rule',(v ? 'error' or not v::text like '%show_when%')::text,'true');
  if v ? 'id' then delete from public.erp_forms where id=(v->>'id')::uuid; end if;
end $$;

create temp table sets(k text primary key, items text);
insert into sets values
 ('fu',(select string_agg(x,',') from unnest(array[pg_temp.i('t_title'),pg_temp.i('bond'),pg_temp.i('amount',pg_temp.w('bond')),
   replace(pg_temp.i('days',pg_temp.w('bond')),'"required":false','"required":true'),pg_temp.i('tag',pg_temp.w('bond')),pg_temp.i('who',pg_temp.w('bond')),
   pg_temp.i('kind'),pg_temp.i('note',pg_temp.w('kind','["a","b"]'))]) x)),
 ('fn',(select string_agg(x,',') from unnest(array[pg_temp.i('t_title'),pg_temp.i('bond'),pg_temp.i('amount',pg_temp.w('bond')),
   replace(pg_temp.i('days',pg_temp.w('bond')),'"required":false','"required":true'),pg_temp.i('tag',pg_temp.w('bond')),
   pg_temp.i('kind'),pg_temp.i('note',pg_temp.w('kind','["a","b"]')),pg_temp.i('lnk',',"new_form":"{fc}"')]) x)),
 ('fc',(select string_agg(x,',') from unnest(array[pg_temp.i('c_title'),pg_temp.i('cbox'),pg_temp.i('cnote',pg_temp.w('cbox')),pg_temp.i('ctag',pg_temp.w('cbox'))]) x)),
 ('fp',pg_temp.i('t_title')||','||pg_temp.i('bond')||','||pg_temp.i('amount'));
select pg_temp.expect('child form saved',pg_temp.r(pg_temp.form('fc','C','create',(select items from sets where k='fc'))),'ok');
select pg_temp.expect('create form saved',pg_temp.r(pg_temp.form('fn','T','create',(select items from sets where k='fn'))),'ok');
select pg_temp.expect('update form saved',pg_temp.r(pg_temp.form('fu','T','update',(select items from sets where k='fu'))),'ok');
select pg_temp.expect('plain form saved',pg_temp.r(pg_temp.form('fp','T','update',(select items from sets where k='fp'))),'ok');
select pg_temp.expect('a filler gets the rule',(select i->'show_when' from jsonb_array_elements(pg_temp.api('person','public.app_erp_form(''{fu}'')')->'items') i
  where i->>'field_id'=pg_temp.fx('note')::text)::text,pg_temp.j('{"values": ["a", "b"], "field_id": "{kind}"}'));
select pg_temp.expect('and the rule of a sub-form',(select i->'show_when' from jsonb_array_elements(pg_temp.api('person','public.app_erp_form(''{fn}'')')#>array['subforms',pg_temp.fx('fc')::text,'items']) i
  where i->>'field_id'=pg_temp.fx('cnote')::text)::text,pg_temp.j('{"values": true, "field_id": "{cbox}"}'));

-- end race fixture

-- the version a builder loaded
create function pg_temp.save_form(p text) returns text language sql as $$
  select pg_temp.r(pg_temp.api('admin',format('public.app_erp_save_form(%L::jsonb)',pg_temp.j(p)))); $$;
select pg_temp.expect('items without a version on a form with rules',pg_temp.save_form('{"id":"{fu}","items":['||pg_temp.i('bond')||']}'),'form');
select pg_temp.expect('an older version',pg_temp.save_form('{"id":"{fu}","base_version":0,"items":['||(select items from sets where k='fu')||']}'),'form');
select pg_temp.expect('an older version on a plain form',pg_temp.save_form('{"id":"{fp}","base_version":0,"items":['||(select items from sets where k='fp')||']}'),'form');
select pg_temp.expect('no version on a plain form',pg_temp.save_form('{"id":"{fp}","items":['||(select items from sets where k='fp')||']}'),'ok');
select pg_temp.expect('moving a form with rules needs none',pg_temp.save_form('{"id":"{fu}","position":3}'),'ok');
select pg_temp.expect('the rules are still there',(select count(*)::text from public.erp_forms f,jsonb_array_elements(f.items) i where f.id=pg_temp.fx('fu') and i ? 'show_when'),'5');

-- ---------------------------------------------------------------- updating a record
select pg_temp.row('r1','person','{"{t_title}":"R1","{bond}":true,"{amount}":100,"{days}":30,"{tag}":"y","{kind}":"a","{note}":"keep"}');

select pg_temp.expect('hiding without the nulls (an old tab)',pg_temp.r(pg_temp.submit('person','fu','r1','{"{bond}":false}')),'visibility');
select pg_temp.expect('hiding with one null missing',pg_temp.r(pg_temp.submit('person','fu','r1','{"{bond}":false,"{amount}":null,"{tag}":null}')),'visibility');
select pg_temp.expect('nothing was stored',pg_temp.cell('r1','bond')||pg_temp.cell('r1','amount')||pg_temp.cell('r1','days'),'true10030');
select pg_temp.expect('a value sent for a field this hides',pg_temp.r(pg_temp.submit('person','fu','r1','{"{bond}":false,"{amount}":5,"{days}":null,"{tag}":null}')),'bad_value amount');
select pg_temp.expect('a stranger learns nothing about the record',pg_temp.submit('stranger','fu','r1','{"{bond}":false}')->>'error','42501 erp: forbidden');
select pg_temp.expect('a version that is no longer the newest, nothing else changed',pg_temp.r(pg_temp.submit('person','fu','r1','{"{t_title}":"R1b"}')),'ok');
select pg_temp.expect('hiding with every null is saved',pg_temp.r(pg_temp.submit('person','fu','r1','{"{bond}":false,"{amount}":null,"{days}":null,"{tag}":null}')),'ok');
select pg_temp.expect('the values are gone',pg_temp.cell('r1','amount')||pg_temp.cell('r1','days')||pg_temp.cell('r1','tag'),'---');
select pg_temp.expect('the other rule was left alone',pg_temp.cell('r1','note'),'"keep"');
select pg_temp.expect('history holds the old amount',(select (c.old#>>'{}')||' '||coalesce(c.new#>>'{}','none') from public.erp_changes c
  where c.entity='row' and c.row_id=pg_temp.fx('r1') and c.field_id=pg_temp.fx('amount') order by c.seq desc limit 1),'100 none');
select pg_temp.expect('a hidden field sent, even as null',pg_temp.r(pg_temp.submit('person','fu','r1','{"{t_title}":"R1c","{amount}":null}')),'bad_value amount');
select pg_temp.expect('a required field that is hidden is not asked for',pg_temp.r(pg_temp.submit('person','fu','r1','{"{t_title}":"R1c"}')),'ok');
select pg_temp.expect('shown again, it is asked for',pg_temp.r(pg_temp.submit('person','fu','r1','{"{bond}":true}')),'required');
select pg_temp.expect('shown and filled in one go',pg_temp.r(pg_temp.submit('person','fu','r1','{"{bond}":true,"{days}":10,"{amount}":7}')),'ok');
-- a list
select pg_temp.expect('a list: to another option that shows it',pg_temp.r(pg_temp.submit('person','fu','r1','{"{kind}":"b"}')),'ok');
select pg_temp.expect('a list: hiding without the null',pg_temp.r(pg_temp.submit('person','fu','r1','{"{kind}":"c"}')),'visibility');
select pg_temp.expect('a list: emptied hides too',pg_temp.r(pg_temp.submit('person','fu','r1','{"{kind}":null}')),'visibility');
select pg_temp.expect('a list: with the null',pg_temp.r(pg_temp.submit('person','fu','r1','{"{kind}":"c","{note}":null}')),'ok');
-- a value put in the grid while its box is off
select pg_temp.row('r2','person','{"{t_title}":"R2","{tag}":null}');
select pg_temp.grid('r2','{"{amount}":55}');
select pg_temp.expect('a hidden value from the grid is no obstacle',pg_temp.r(pg_temp.submit('person','fu','r2','{"{t_title}":"R2b"}')),'ok');
select pg_temp.expect('and stays',pg_temp.cell('r2','amount'),'55');
select pg_temp.expect('ticking shows it as it is',pg_temp.r(pg_temp.submit('person','fu','r2','{"{bond}":true,"{days}":1}')),'ok');
select pg_temp.expect('still there',pg_temp.cell('r2','amount'),'55');
-- someone else changed the box after this page loaded
do $$
declare v0 int:=pg_temp.ver('r2');
begin
  perform pg_temp.grid('r2','{"{bond}":false,"{amount}":null,"{days}":null}');
  perform pg_temp.expect('box changed by someone else, not sent here',pg_temp.r(pg_temp.submit('person','fu','r2','{"{t_title}":"R2c"}',v0)),'visibility');
  perform pg_temp.expect('box changed by someone else and sent here',pg_temp.r(pg_temp.submit('person','fu','r2','{"{bond}":false,"{amount}":null,"{days}":null}',v0)),'cell');
  v0:=pg_temp.ver('r2');
  perform pg_temp.grid('r2','{"{log}":"other field"}');
  perform pg_temp.expect('another field changed by someone else',pg_temp.r(pg_temp.submit('person','fu','r2','{"{t_title}":"R2d"}',v0)),'ok');
  -- a value filled after the page loaded: the null would clear what the person never saw
  perform pg_temp.grid('r2','{"{bond}":true,"{days}":1}');
  v0:=pg_temp.ver('r2');
  perform pg_temp.grid('r2','{"{amount}":500}');
  perform pg_temp.expect('a value filled meanwhile, hidden without its null',pg_temp.r(pg_temp.submit('person','fu','r2','{"{bond}":false,"{days}":null}',v0)),'visibility');
  perform pg_temp.expect('a value filled meanwhile, with an old null',pg_temp.r(pg_temp.submit('person','fu','r2','{"{bond}":false,"{days}":null,"{amount}":null}',v0)),'cell');
  perform pg_temp.expect('the new value is safe',pg_temp.cell('r2','amount'),'500');
end $$;

-- ---------------------------------------------------------------- new records
create function pg_temp.create_row(p_user text,p_key text,p_form text,p_cells text,p_op uuid default null,p_new text default null) returns text language plpgsql as $$
begin
  insert into sl_fx values(p_key,gen_random_uuid()) on conflict do nothing;
  return pg_temp.r(pg_temp.submit(p_user,p_form,p_key,p_cells,null,null,p_op,p_new));
end; $$;
select pg_temp.expect('new: a hidden default not sent as null',pg_temp.create_row('person','n1','fn','{"{t_title}":"N1"}'),'visibility');
select pg_temp.expect('new: a hidden field with a value',pg_temp.create_row('person','n1','fn','{"{t_title}":"N1","{tag}":null,"{amount}":4}'),'bad_value amount');
select pg_temp.expect('new: hidden default sent as null',pg_temp.create_row('person','n1','fn','{"{t_title}":"N1","{tag}":null}'),'ok');
select pg_temp.expect('new: no default stored',pg_temp.cell('n1','tag')||pg_temp.cell('n1','bond'),'--');
select pg_temp.expect('new: shown, the required one is asked for',pg_temp.create_row('person','n2','fn','{"{t_title}":"N2","{bond}":true,"{tag}":"x"}'),'required');
select pg_temp.expect('new: shown and filled',pg_temp.create_row('person','n2','fn','{"{t_title}":"N2","{bond}":true,"{tag}":"x","{days}":3}'),'ok');
select pg_temp.expect('new: a shown default is kept',pg_temp.cell('n2','tag'),'"x"');
do $$
declare o uuid:=gen_random_uuid(); n int;
begin
  perform pg_temp.expect('new: the first call',pg_temp.create_row('person','n3','fn','{"{t_title}":"N3","{tag}":null}',o),'ok');
  select count(*) into n from public.erp_rows where table_id=pg_temp.fx('T');
  perform pg_temp.expect('new: the same call again',pg_temp.create_row('person','n3','fn','{"{t_title}":"N3","{tag}":null}',o),'ok');
  perform pg_temp.expect('new: still one row',(select count(*)::text from public.erp_rows where table_id=pg_temp.fx('T')),n::text);
  perform pg_temp.expect('new: a used id in another call',pg_temp.create_row('person','n3','fn','{"{t_title}":"N3","{tag}":null}'),'bad_value');
end $$;

-- sub-form rows
create function pg_temp.child(p_key text,p_cells text) returns text language plpgsql as $$
begin
  insert into sl_fx values(p_key,gen_random_uuid()) on conflict do nothing;
  return '[{"id":"{'||p_key||'}","form":"{fc}","form_version":'||(select version from public.erp_forms where id=pg_temp.fx('fc'))||',"field":"{lnk}","cells":'||p_cells||'}]';
end; $$;
create function pg_temp.with_child(p_key text,p_child text,p_cells text,p_op uuid default null) returns text language sql as $$
  select pg_temp.create_row('person',p_key,'fn','{"{t_title}":"P","{tag}":null,"{lnk}":["{'||p_child||'}"]}',p_op,pg_temp.j(pg_temp.child(p_child,p_cells))); $$;
select pg_temp.child('c1','{}');
select pg_temp.expect('sub-form: a hidden default not sent as null',pg_temp.with_child('p1','c1','{"{c_title}":"C1"}'),'visibility new');
select pg_temp.expect('sub-form: a hidden field with a value',pg_temp.with_child('p1','c1','{"{c_title}":"C1","{ctag}":null,"{cnote}":"x"}'),'bad_value cnote new');
select pg_temp.expect('sub-form: nothing was stored',(select count(*)::text from public.erp_rows where table_id=pg_temp.fx('C')),'0');
do $$
declare o uuid:=gen_random_uuid();
begin
  perform pg_temp.expect('sub-form: saved',pg_temp.with_child('p1','c1','{"{c_title}":"C1","{ctag}":null}',o),'ok');
  perform pg_temp.expect('sub-form: the same call again',pg_temp.with_child('p1','c1','{"{c_title}":"C1","{ctag}":null}',o),'ok');
end $$;
select pg_temp.expect('sub-form: one row, no default',(select count(*)::text||coalesce(max(cells->>pg_temp.fx('ctag')::text),'-') from public.erp_rows where table_id=pg_temp.fx('C')),'1-');
select pg_temp.expect('sub-form: shown',pg_temp.with_child('p2','c2','{"{c_title}":"C2","{cbox}":true,"{ctag}":"x","{cnote}":"hello"}'),'ok');

-- ---------------------------------------------------------------- automations see a clearing as any other change
select pg_temp.keep('on_clear',pg_temp.api('admin',format('public.app_erp_save_automation(%L::jsonb)',pg_temp.j(
  '{"table_id":"{T}","kind":"fill","name_en":"Bond gone","trigger":{"field_id":"{amount}","values":"cleared"},"action":{"fills":[{"field_id":"{log}","from":[{"t":"fixed","value":"bond gone"}]}]}}'))));
select pg_temp.row('a1','person','{"{t_title}":"A1","{bond}":true,"{amount}":9,"{days}":2,"{tag}":null}');
select pg_temp.expect('refused first: the rule did not run',pg_temp.r(pg_temp.submit('person','fu','a1','{"{bond}":false}'))||pg_temp.cell('a1','log'),'visibility-');
select pg_temp.expect('cleared',pg_temp.r(pg_temp.submit('person','fu','a1','{"{bond}":false,"{amount}":null,"{days}":null}')),'ok');
select pg_temp.expect('the "cleared" rule ran',pg_temp.cell('a1','log'),'"bond gone"');
select pg_temp.expect('once',(select count(*)::text from public.erp_changes where row_id=pg_temp.fx('a1') and field_id=pg_temp.fx('log')),'1');
-- a kept copy in another table
select pg_temp.f('d_src','D','link','{"target_table_id":"{T}"}');
select pg_temp.f('d_amount','D','number');
select pg_temp.keep('copy',pg_temp.api('admin',format('public.app_erp_save_automation(%L::jsonb)',pg_temp.j(
  '{"table_id":"{T}","kind":"create","name_en":"Copy","trigger":{"field_id":"{kind}","values":["b"]},"action":{"target_table_id":"{D}","link_field_id":"{d_src}","fills":[{"field_id":"{d_amount}","keep":true,"from":[{"t":"field","field_id":"{amount}"}]}]}}'))));
do $$
declare v jsonb; q text;
begin
  perform pg_temp.row('a2','person','{"{t_title}":"A2","{bond}":true,"{amount}":42,"{days}":2,"{tag}":null}');
  q:=format('public.app_erp_save_row(%L,%s,1000000,%L::jsonb,null,',pg_temp.fx('a2'),pg_temp.ver('a2'),pg_temp.j('{"{kind}":"b"}'));
  v:=pg_temp.api('editor',q||'null)');
  v:=pg_temp.api('editor',q||quote_literal(v->>'token')||')');
  insert into sl_fx values('a2_copy',(v#>>'{created,0,id}')::uuid);
  perform pg_temp.expect('the copy has the amount',pg_temp.cell('a2_copy','d_amount'),'42');
  perform pg_temp.expect('clearing through the form',pg_temp.r(pg_temp.submit('person','fu','a2','{"{bond}":false,"{amount}":null,"{days}":null}')),'ok');
  perform pg_temp.expect('the copy follows',pg_temp.cell('a2_copy','d_amount'),'-');
end $$;

-- ---------------------------------------------------------------- a field that became an assignment
select pg_temp.row('s1','person',pg_temp.j('{"{t_title}":"S1","{bond}":true,"{days}":2,"{tag}":null,"{who}":"{editor}"}'));
create temp table sv0 as select pg_temp.sv('fu') as v;
select pg_temp.expect('person field turned into an assignment',pg_temp.r(pg_temp.api('admin',format('public.app_erp_save_field(%L::jsonb)',
  pg_temp.j('{"id":"{who}","table_id":"{T}","type":"person","name_en":"who","config":{"assign":true}}')))),'ok');
select pg_temp.expect('an editor cannot clear it from an old page',pg_temp.r(pg_temp.submit('editor','fu','s1','{"{bond}":false,"{days}":null,"{who}":null}',null,(select v from sv0))),'schema');
select pg_temp.expect('nor a form person',pg_temp.submit('person','fu','s1','{"{bond}":false,"{days}":null,"{who}":null}',null,(select v from sv0))->>'error','42501 erp: forbidden');
select pg_temp.expect('the assignment stands',pg_temp.cell('s1','who'),to_json(pg_temp.fx('editor'))::text);
select pg_temp.expect('its rule no longer hides it: no null is needed',pg_temp.r(pg_temp.submit('person','fu','s1','{"{bond}":false,"{days}":null}')),'ok');
select pg_temp.expect('and it stands still',pg_temp.cell('s1','who'),to_json(pg_temp.fx('editor'))::text);

-- ---------------------------------------------------------------- a rule whose box is gone hides nothing
select pg_temp.row('b1','person','{"{t_title}":"B1","{kind}":"a","{note}":"stay","{tag}":null}');
select pg_temp.expect('the copy rule is switched off',pg_temp.r(pg_temp.api('admin','public.app_erp_retire_automation(''{copy}'',false)')),'ok');
select pg_temp.expect('every chosen option retired',pg_temp.r(pg_temp.api('admin',format('public.app_erp_save_field(%L::jsonb)',pg_temp.j(
  '{"id":"{kind}","table_id":"{T}","type":"single_select","name_en":"kind","config":{"options":[{"id":"a","name_en":"A","name_fa":"A","active":false},{"id":"b","name_en":"B","name_fa":"B","active":false},{"id":"c","name_en":"C","name_fa":"C"}]}}')))),'ok');
select pg_temp.expect('the field shows with any option',pg_temp.r(pg_temp.submit('person','fu','b1','{"{kind}":"c","{note}":"changed"}')),'ok');
select pg_temp.expect('saved',pg_temp.cell('b1','note'),'"changed"');
select pg_temp.expect('the box retired',pg_temp.r(pg_temp.api('admin','public.app_erp_retire_field(''{bond}'',false)')),'ok');
select pg_temp.expect('a field without its box can be filled',pg_temp.r(pg_temp.submit('person','fu','b1','{"{amount}":3,"{days}":4}')),'ok');
select pg_temp.expect('and emptied',pg_temp.r(pg_temp.submit('person','fu','b1','{"{amount}":null}')),'ok');

-- ---------------------------------------------------------------- nobody calls the helpers directly
select pg_temp.expect('helpers are private',(select string_agg(p.proname,',') from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname='private' and p.proname in ('erp_form_can_hide','erp_form_has_rules','erp_form_rules','erp_form_shown','erp_form_defs','erp_form_check_shown')
    and (has_function_privilege('authenticated',p.oid,'execute') or has_function_privilege('anon',p.oid,'execute'))),null);
rollback;

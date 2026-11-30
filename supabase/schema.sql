-- Apply to a dedicated Supabase project. Never commit the actual email allowlist.
begin;
create schema if not exists trip_private;
revoke all on schema trip_private from public, anon, authenticated;
create table if not exists trip_private.allowed_emails (
 email text primary key check (email=lower(email)),
 created_at timestamptz not null default now()
);
revoke all on trip_private.allowed_emails from public, anon, authenticated;
alter table trip_private.allowed_emails enable row level security;
grant usage on schema trip_private to authenticated, supabase_auth_admin;

create or replace function trip_private.can_edit_trip() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from auth.users u join trip_private.allowed_emails a on a.email=lower(u.email)
 where u.id=auth.uid() and u.email_confirmed_at is not null and coalesce(u.is_anonymous,false)=false);
$$;
revoke all on function trip_private.can_edit_trip() from public, anon;
grant execute on function trip_private.can_edit_trip() to authenticated;

create or replace function public.can_edit_trip() returns boolean language sql stable security invoker set search_path='' as $$ select trip_private.can_edit_trip(); $$;
revoke all on function public.can_edit_trip() from public, anon;
grant execute on function public.can_edit_trip() to authenticated;

create table if not exists public.shared_plan (
 id text primary key check(id='trip'),
 data jsonb not null,
 revision bigint not null default 1 check(revision>0),
 updated_at timestamptz not null default now(),
 updated_by text not null default '여행 계획'
);
alter table public.shared_plan enable row level security;
revoke all on public.shared_plan from anon, authenticated;
grant select on public.shared_plan to authenticated;
drop policy if exists invited_members_read on public.shared_plan;
create policy invited_members_read on public.shared_plan for select to authenticated using ((select public.can_edit_trip()));
insert into public.shared_plan(id,data) values('trip','{"version":1,"title":"우리의 도쿄 여행","start":"","length":4,"hotel":"","budget":0,"rate":0,"memo":"","events":[],"checks":[]}'::jsonb) on conflict do nothing;

create or replace function trip_private.valid_plan(p jsonb) returns boolean
language plpgsql immutable set search_path='' as $$
declare e jsonb; n integer;
begin
 if jsonb_typeof(p)<>'object' or octet_length(p::text)>1500000 then return false; end if;
 if not (p ?& array['version','title','start','length','hotel','budget','rate','memo','events','checks']) then return false; end if;
 if p->'version'<>'1'::jsonb or jsonb_typeof(p->'length')<>'number' then return false; end if;
 n:=(p->>'length')::integer;
 if n<1 or n>30 or (p->>'length')::numeric<>n then return false; end if;
 if jsonb_typeof(p->'title')<>'string' or length(p->>'title')>80 or jsonb_typeof(p->'hotel')<>'string' or length(p->>'hotel')>120 or jsonb_typeof(p->'memo')<>'string' or length(p->>'memo')>20000 then return false; end if;
 if jsonb_typeof(p->'start')<>'string' then return false; end if;
 if p->>'start'<>'' then
  if p->>'start' !~ '^\d{4}-\d{2}-\d{2}$' then return false; end if;
  perform (p->>'start')::date;
 end if;
 if jsonb_typeof(p->'budget')<>'number' or (p->>'budget')::numeric<0 or (p->>'budget')::numeric>100000000 or jsonb_typeof(p->'rate')<>'number' or (p->>'rate')::numeric<0 or (p->>'rate')::numeric>1000 then return false; end if;
 if jsonb_typeof(p->'events')<>'array' or jsonb_array_length(p->'events')>1000 or jsonb_typeof(p->'checks')<>'array' or jsonb_array_length(p->'checks')>200 then return false; end if;
 for e in select value from jsonb_array_elements(p->'events') loop
  if not(e ?& array['id','day','name','time','cat','cost','status','address','note']) then return false; end if;
  if jsonb_typeof(e->'id')<>'string' or length(e->>'id') not between 1 and 100 or jsonb_typeof(e->'name')<>'string' or length(trim(e->>'name')) not between 1 and 120 then return false; end if;
  if jsonb_typeof(e->'day')<>'number' or (e->>'day')::numeric<>trunc((e->>'day')::numeric) or (e->>'day')::integer<0 or (e->>'day')::integer>=n then return false; end if;
  if jsonb_typeof(e->'time')<>'string' or e->>'time' !~ '^([01]\d|2[0-3]):[0-5]\d$' then return false; end if;
  if jsonb_typeof(e->'cat')<>'string' or jsonb_typeof(e->'status')<>'string' or not(e->>'cat'=any(array['관광','식사','카페','쇼핑','교통','숙소','기타'])) or not(e->>'status'=any(array['예약 불필요','예약 필요','예약 완료'])) then return false; end if;
  if jsonb_typeof(e->'cost')<>'number' or (e->>'cost')::numeric<0 or (e->>'cost')::numeric>100000000 or (e->>'cost')::numeric<>trunc((e->>'cost')::numeric) then return false; end if;
  if jsonb_typeof(e->'address')<>'string' or length(e->>'address')>200 or jsonb_typeof(e->'note')<>'string' or length(e->>'note')>2000 then return false; end if;
  if (e?'lat')<>(e?'lng') then return false; end if;
  if e?'lat' and (jsonb_typeof(e->'lat')<>'number' or jsonb_typeof(e->'lng')<>'number' or abs((e->>'lat')::numeric)>90 or abs((e->>'lng')::numeric)>180) then return false; end if;
 end loop;
 for e in select value from jsonb_array_elements(p->'checks') loop
  if not(e ?& array['id','text','done']) or jsonb_typeof(e->'id')<>'string' or length(e->>'id') not between 1 and 100 or jsonb_typeof(e->'text')<>'string' or length(trim(e->>'text')) not between 1 and 80 or jsonb_typeof(e->'done')<>'boolean' then return false; end if;
 end loop;
 if (select count(*)<>count(distinct value->>'id') from jsonb_array_elements(p->'events')) or (select count(*)<>count(distinct value->>'id') from jsonb_array_elements(p->'checks')) then return false; end if;
 return true;
exception when others then return false;
end; $$;
revoke all on function trip_private.valid_plan(jsonb) from public,anon,authenticated;

create or replace function trip_private.save_trip(p_plan jsonb, p_revision bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r public.shared_plan; editor text;
begin
 if not public.can_edit_trip() then raise exception '초대된 이메일로 인증해야 합니다.' using errcode='42501'; end if;
 if not trip_private.valid_plan(p_plan) then raise exception '계획 입력값을 확인해 주세요.' using errcode='22023'; end if;
 select split_part(email,'@',1) into editor from auth.users where id=auth.uid();
 update public.shared_plan set data=p_plan,revision=revision+1,updated_at=now(),updated_by=editor where id='trip' and revision=p_revision returning * into r;
 if not found then raise exception '다른 사람이 먼저 저장했습니다.' using errcode='40001'; end if;
 return jsonb_build_object('plan',r.data,'revision',r.revision,'updatedAt',r.updated_at,'updatedBy',r.updated_by);
end; $$;
revoke all on function trip_private.save_trip(jsonb,bigint) from public,anon;
grant execute on function trip_private.save_trip(jsonb,bigint) to authenticated;

create or replace function public.save_trip(p_plan jsonb,p_revision bigint) returns jsonb language sql security invoker set search_path='' as $$ select trip_private.save_trip(p_plan,p_revision); $$;
revoke all on function public.save_trip(jsonb,bigint) from public,anon;
grant execute on function public.save_trip(jsonb,bigint) to authenticated;

-- Enable this function in Auth > Hooks > Before User Created BEFORE enabling signups.
create or replace function trip_private.before_trip_user_created(event jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from trip_private.allowed_emails where email=lower(event->'user'->>'email')) then
  return jsonb_build_object('error',jsonb_build_object('http_code',403,'message','초대된 이메일만 이용할 수 있습니다.'));
 end if;
 return '{}'::jsonb;
end; $$;
revoke all on function trip_private.before_trip_user_created(jsonb) from public,anon,authenticated;
grant execute on function trip_private.before_trip_user_created(jsonb) to supabase_auth_admin;
create or replace function public.before_trip_user_created(event jsonb) returns jsonb language sql security invoker set search_path='' as $$ select trip_private.before_trip_user_created(event); $$;
revoke all on function public.before_trip_user_created(jsonb) from public,anon,authenticated;
grant execute on function public.before_trip_user_created(jsonb) to supabase_auth_admin;
commit;

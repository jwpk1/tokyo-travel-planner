begin;
create extension if not exists pgcrypto with schema extensions;
create table trip_private.password_gate(id boolean primary key default true check(id), password_hash text not null, window_start timestamptz not null default now(), attempts integer not null default 0);
create table trip_private.trip_sessions(token_hash text primary key, expires_at timestamptz not null);
alter table trip_private.password_gate enable row level security;
alter table trip_private.trip_sessions enable row level security;
revoke all on trip_private.password_gate,trip_private.trip_sessions from public,anon,authenticated;
-- Disable the previous email-based access. Existing plan contents are preserved.
create or replace function trip_private.can_edit_trip() returns boolean language sql stable security definer set search_path='' as $$ select false; $$;
create or replace function trip_private.before_trip_user_created(event jsonb) returns jsonb language sql security definer set search_path='' as $$ select '{"error":{"http_code":403,"message":"이메일 가입을 사용하지 않습니다."}}'::jsonb; $$;
create function trip_private.password_login(p_password text) returns jsonb language plpgsql security definer set search_path='' as $$
declare g trip_private.password_gate; t text;
begin
 select * into g from trip_private.password_gate where id=true for update;
 if not found then return '{"error":"로그인 설정 중입니다."}'::jsonb; end if;
 if now()-g.window_start >= interval '1 minute' then
  update trip_private.password_gate set attempts=0,window_start=now() where id=true;
  g.attempts:=0;
 end if;
 if g.attempts>=30 then return '{"error":"요청이 많습니다. 1분 후 다시 시도해 주세요."}'::jsonb; end if;
 update trip_private.password_gate set attempts=attempts+1 where id=true;
 if p_password is null or length(p_password)>256 then return '{"error":"비밀번호가 맞지 않습니다."}'::jsonb; end if;
 if extensions.crypt(p_password,g.password_hash)<>g.password_hash then return '{"error":"비밀번호가 맞지 않습니다."}'::jsonb; end if;
 delete from trip_private.trip_sessions where expires_at<now();
 t:=encode(extensions.gen_random_bytes(32),'hex');
 insert into trip_private.trip_sessions values(encode(extensions.digest(t,'sha256'),'hex'),now()+interval '7 days');
 return jsonb_build_object('token',t);
end; $$;
create function trip_private.check_trip_session(p_token text) returns boolean language sql stable security definer set search_path='' as $$
 select coalesce(length(p_token)=64 and exists(select 1 from trip_private.trip_sessions where token_hash=encode(extensions.digest(p_token,'sha256'),'hex') and expires_at>now()),false);
$$;
create function trip_private.password_read(p_token text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.shared_plan;
begin
 if not trip_private.check_trip_session(p_token) then raise exception '비밀번호를 입력해 다시 로그인해 주세요.' using errcode='42501'; end if;
 select * into r from public.shared_plan where id='trip';
 return jsonb_build_object('plan',r.data,'revision',r.revision,'updatedAt',r.updated_at,'updatedBy',r.updated_by);
end; $$;
create function trip_private.password_save(p_token text,p_plan jsonb,p_revision bigint) returns jsonb language plpgsql security definer set search_path='' as $$
declare r public.shared_plan;
begin
 if not trip_private.check_trip_session(p_token) then raise exception '비밀번호를 입력해 다시 로그인해 주세요.' using errcode='42501'; end if;
 if not trip_private.valid_plan(p_plan) then raise exception '계획 입력값을 확인해 주세요.' using errcode='22023'; end if;
 update public.shared_plan set data=p_plan,revision=revision+1,updated_at=now(),updated_by='공동 편집자' where id='trip' and revision=p_revision returning * into r;
 if not found then raise exception '다른 사람이 먼저 저장했습니다.' using errcode='40001'; end if;
 return jsonb_build_object('plan',r.data,'revision',r.revision,'updatedAt',r.updated_at,'updatedBy',r.updated_by);
end; $$;
create function trip_private.password_logout(p_token text) returns void language sql security definer set search_path='' as $$ delete from trip_private.trip_sessions where token_hash=encode(extensions.digest(p_token,'sha256'),'hex'); $$;
revoke all on function trip_private.password_login(text),trip_private.check_trip_session(text),trip_private.password_read(text),trip_private.password_save(text,jsonb,bigint),trip_private.password_logout(text) from public,anon,authenticated;
grant usage on schema trip_private to anon;
grant execute on function trip_private.password_login(text),trip_private.password_read(text),trip_private.password_save(text,jsonb,bigint),trip_private.password_logout(text) to anon;
create function public.trip_login(p_password text) returns jsonb language sql security invoker set search_path='' as $$ select trip_private.password_login(p_password); $$;
create function public.trip_read(p_token text) returns jsonb language sql security invoker set search_path='' as $$ select trip_private.password_read(p_token); $$;
create function public.trip_save(p_token text,p_plan jsonb,p_revision bigint) returns jsonb language sql security invoker set search_path='' as $$ select trip_private.password_save(p_token,p_plan,p_revision); $$;
create function public.trip_logout(p_token text) returns void language sql security invoker set search_path='' as $$ select trip_private.password_logout(p_token); $$;
revoke all on function public.trip_login(text),public.trip_read(text),public.trip_save(text,jsonb,bigint),public.trip_logout(text) from public,anon,authenticated;
grant execute on function public.trip_login(text),public.trip_read(text),public.trip_save(text,jsonb,bigint),public.trip_logout(text) to anon;
commit;

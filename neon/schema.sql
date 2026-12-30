begin;
create table public.notebook_items (
  user_id uuid not null,
  item_type text not null check (item_type in ('subject','exam','question','meta')),
  item_id text not null check (item_id <> ''),
  data jsonb not null check (jsonb_typeof(data) = 'object'),
  updated_at timestamptz not null,
  deleted boolean not null default false,
  primary key (user_id, item_type, item_id)
);
alter table public.notebook_items enable row level security;
revoke all on public.notebook_items from public, anonymous, authenticated;
grant select,insert,update,delete on public.notebook_items to authenticated;
-- Resolve the Neon-managed auth schema at definition time, without granting
-- schema access or changing the caller's role when evaluating the session.
create or replace function public.notebook_session()
returns uuid language sql stable security invoker set search_path = ''
return auth.uid();
revoke all on function public.notebook_session() from public, anonymous;
grant execute on function public.notebook_session() to authenticated;

create policy own_notebook on public.notebook_items for all to authenticated
  using (user_id = public.notebook_session()) with check (user_id = public.notebook_session());

create or replace function public.replace_notebook_items(items jsonb)
returns void language plpgsql security invoker set search_path = '' as $$
declare uid uuid := public.notebook_session();
begin
  if uid is null or jsonb_typeof(items) is distinct from 'array' then
    raise exception 'Authentication and an array of items are required';
  end if;
  if exists (select 1 from jsonb_array_elements(items) x
    where x->>'user_id' is distinct from uid::text
      or coalesce(x->>'item_id', '') = ''
      or coalesce(x->>'item_type', '') not in ('subject','exam','question','meta')
      or jsonb_typeof(x->'data') is distinct from 'object') then
    raise exception 'Invalid notebook item';
  end if;
  delete from public.notebook_items where user_id = uid;
  insert into public.notebook_items (user_id, item_type, item_id, data, updated_at, deleted)
  select uid, x->>'item_type', x->>'item_id', x->'data',
         (x->>'updated_at')::timestamptz, coalesce((x->>'deleted')::boolean, false)
  from jsonb_array_elements(items) x;
end $$;
revoke all on function public.replace_notebook_items(jsonb) from public, anonymous;
grant execute on function public.replace_notebook_items(jsonb) to authenticated;

commit;

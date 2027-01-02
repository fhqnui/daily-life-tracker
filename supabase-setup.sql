create table if not exists public.life_families (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table if not exists public.life_family_members (
  family_id uuid not null references public.life_families(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key (family_id, user_id)
);

create table if not exists public.life_family_invites (
  token text primary key default replace(gen_random_uuid()::text, '-', ''),
  family_id uuid not null references public.life_families(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '14 days'
);

create table if not exists public.life_people (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.life_families(id) on delete cascade,
  name text not null,
  kind text not null default 'human' check (kind in ('human', 'pet')),
  created_at timestamptz not null default now()
);

alter table public.life_people
  add column if not exists kind text not null default 'human';

do $$
begin
  alter table public.life_people
    add constraint life_people_kind_check check (kind in ('human', 'pet'));
exception
  when duplicate_object then null;
end;
$$;

create table if not exists public.life_items (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.life_families(id) on delete cascade,
  person_id uuid not null references public.life_people(id) on delete cascade,
  title text not null,
  action text not null check (action in ('charge', 'replace', 'other')),
  icon text not null default '📦',
  interval_count integer not null check (interval_count > 0),
  interval_unit text not null check (interval_unit in ('days', 'weeks', 'months', 'years')),
  last_done date not null default current_date,
  created_at timestamptz not null default now()
);

alter table public.life_items
  add column if not exists icon text not null default '📦',
  add column if not exists category text not null default '未分类',
  add column if not exists reminder_time time not null default time '09:00';

create table if not exists public.life_measurements (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.life_families(id) on delete cascade,
  person_id uuid not null references public.life_people(id) on delete cascade,
  kind text not null check (kind in ('weight', 'height')),
  value numeric(7, 2) not null check (value > 0),
  unit text not null check (unit in ('kg', 'lb', 'cm', 'in')),
  measured_on date not null default current_date,
  created_at timestamptz not null default now()
);

create table if not exists public.life_pet_logs (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.life_families(id) on delete cascade,
  person_id uuid not null references public.life_people(id) on delete cascade,
  kind text not null check (kind in ('food', 'water')),
  amount numeric(9, 2) not null check (amount > 0),
  unit text not null check (
    (kind = 'food' and unit = 'g')
    or (kind = 'water' and unit = 'ml')
  ),
  recorded_on date not null default current_date,
  recorded_at timestamptz not null default now()
);

create index if not exists life_people_family_idx on public.life_people(family_id);
create index if not exists life_items_family_idx on public.life_items(family_id);
create index if not exists life_measurements_family_kind_date_idx
  on public.life_measurements(family_id, kind, measured_on desc);
create index if not exists life_pet_logs_family_person_date_idx
  on public.life_pet_logs(family_id, person_id, recorded_on desc);

create or replace function public.life_is_family_member(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.life_family_members m
    where m.family_id = p_family_id
      and m.user_id = auth.uid()
  );
$$;

create or replace function public.life_create_family(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_family_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Sign in is required';
  end if;

  insert into public.life_families (name, created_by)
  values (coalesce(nullif(trim(p_name), ''), '我的家庭'), auth.uid())
  returning id into v_family_id;

  insert into public.life_family_members (family_id, user_id)
  values (v_family_id, auth.uid());

  return v_family_id;
end;
$$;

create or replace function public.life_create_invite(p_family_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_token text;
begin
  if not public.life_is_family_member(p_family_id) then
    raise exception 'You are not a member of this family';
  end if;

  insert into public.life_family_invites (family_id, created_by)
  values (p_family_id, auth.uid())
  returning token into v_token;

  return v_token;
end;
$$;

create or replace function public.life_join_family(p_token text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_family_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Sign in is required';
  end if;

  select family_id into v_family_id
  from public.life_family_invites
  where token = trim(p_token)
    and expires_at > now();

  if v_family_id is null then
    raise exception 'Invite link is invalid or expired';
  end if;

  insert into public.life_family_members (family_id, user_id)
  values (v_family_id, auth.uid())
  on conflict do nothing;

  return v_family_id;
end;
$$;

alter table public.life_families enable row level security;
alter table public.life_family_members enable row level security;
alter table public.life_family_invites enable row level security;
alter table public.life_people enable row level security;
alter table public.life_items enable row level security;
alter table public.life_measurements enable row level security;
alter table public.life_pet_logs enable row level security;

drop policy if exists "Members can view their families" on public.life_families;
create policy "Members can view their families"
  on public.life_families for select
  using (public.life_is_family_member(id));

drop policy if exists "Members can view family membership" on public.life_family_members;
create policy "Members can view family membership"
  on public.life_family_members for select
  using (public.life_is_family_member(family_id));

drop policy if exists "Members can view family invites" on public.life_family_invites;
create policy "Members can view family invites"
  on public.life_family_invites for select
  using (public.life_is_family_member(family_id));

drop policy if exists "Members can manage family people" on public.life_people;
create policy "Members can manage family people"
  on public.life_people for all
  using (public.life_is_family_member(family_id))
  with check (public.life_is_family_member(family_id));

drop policy if exists "Members can manage family items" on public.life_items;
create policy "Members can manage family items"
  on public.life_items for all
  using (public.life_is_family_member(family_id))
  with check (
    public.life_is_family_member(family_id)
    and exists (
      select 1 from public.life_people p
      where p.id = person_id and p.family_id = life_items.family_id
    )
  );

drop policy if exists "Members can manage family measurements" on public.life_measurements;
create policy "Members can manage family measurements"
  on public.life_measurements for all
  using (public.life_is_family_member(family_id))
  with check (
    public.life_is_family_member(family_id)
    and exists (
      select 1 from public.life_people p
      where p.id = person_id and p.family_id = life_measurements.family_id
    )
  );

drop policy if exists "Members can manage family pet logs" on public.life_pet_logs;
create policy "Members can manage family pet logs"
  on public.life_pet_logs for all
  using (public.life_is_family_member(family_id))
  with check (
    public.life_is_family_member(family_id)
    and exists (
      select 1 from public.life_people p
      where p.id = person_id and p.family_id = life_pet_logs.family_id and p.kind = 'pet'
    )
  );

revoke all on function public.life_is_family_member(uuid) from public, anon;
revoke all on function public.life_create_family(text) from public, anon;
revoke all on function public.life_create_invite(uuid) from public, anon;
revoke all on function public.life_join_family(text) from public, anon;
grant execute on function public.life_is_family_member(uuid) to authenticated;
grant execute on function public.life_create_family(text) to authenticated;
grant execute on function public.life_create_invite(uuid) to authenticated;
grant execute on function public.life_join_family(text) to authenticated;
grant select on public.life_families, public.life_family_members, public.life_family_invites to authenticated;
grant select, insert, update, delete on public.life_people, public.life_items, public.life_measurements, public.life_pet_logs to authenticated;

do $$
declare
  v_table text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach v_table in array array['life_people', 'life_items', 'life_measurements', 'life_pet_logs'] loop
      if not exists (
        select 1 from pg_publication_tables
        where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = v_table
      ) then
        execute format('alter publication supabase_realtime add table public.%I', v_table);
      end if;
    end loop;
  end if;
end;
$$;

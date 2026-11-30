create extension if not exists pgcrypto;

create table if not exists public.households (
  id uuid primary key default gen_random_uuid(),
  name text not null default 'Ev Planı',
  created_at timestamptz not null default now()
);
create table if not exists public.household_members (
  household_id uuid not null references public.households(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  display_name text not null check (display_name in ('Barış','Fatoş')),
  created_at timestamptz not null default now(),
  primary key (household_id,user_id),
  unique (user_id),
  unique (household_id,display_name)
);
create table if not exists public.daily_plans (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households(id) on delete cascade,
  plan_date date not null,
  status text not null check (status in ('home','out','unsure')),
  meal text check (meal is null or meal in ('home','out','none')),
  return_time time,
  note text check (note is null or char_length(note) <= 300),
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  approval_status text not null default 'pending' check (approval_status in ('pending','approved')),
  approved_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (household_id,plan_date),
  check ((approval_status = 'pending' and approved_by is null) or (approval_status = 'approved' and approved_by is not null))
);
create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique,
  subscription jsonb not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.plan_history (
  id bigint generated always as identity primary key,
  household_id uuid not null references public.households(id) on delete cascade,
  plan_id uuid not null,
  actor_id uuid not null references auth.users(id),
  action text not null,
  old_data jsonb,
  new_data jsonb,
  created_at timestamptz not null default now()
);

create or replace function public.is_household_member(target_household uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select exists(select 1 from public.household_members where household_id = target_household and user_id = auth.uid()) $$;
revoke all on function public.is_household_member(uuid) from public;
grant execute on function public.is_household_member(uuid) to authenticated;

create or replace function public.enforce_plan_update()
returns trigger language plpgsql security definer set search_path = public
as $$
declare
  actor_name text;
begin
  select display_name into actor_name from public.household_members where household_id=new.household_id and user_id=auth.uid();
  if tg_op='INSERT' then
    if actor_name <> 'Barış' or new.created_by <> auth.uid() then raise exception 'Only Barış can create a daily plan'; end if;
    return new;
  end if;
  if (new.status,new.meal,new.return_time,new.note) is distinct from (old.status,old.meal,old.return_time,old.note) then
    if actor_name <> 'Barış' then raise exception 'Only Barış can edit a daily plan'; end if;
    new.approval_status := 'pending';
    new.approved_by := null;
    new.updated_at := now();
  elsif old.approval_status='pending' and new.approval_status='approved' then
    if actor_name <> 'Fatoş' or new.approved_by <> auth.uid() then raise exception 'Only Fatoş can approve a daily plan'; end if;
  elsif (new.approval_status,new.approved_by) is distinct from (old.approval_status,old.approved_by) then
    raise exception 'Invalid approval transition';
  end if;
  if new.household_id<>old.household_id or new.plan_date<>old.plan_date or new.created_by<>old.created_by then raise exception 'Plan identity fields are immutable'; end if;
  if new.updated_by <> auth.uid() and auth.uid() is not null then raise exception 'updated_by must match authenticated user'; end if;
  return new;
end $$;
create trigger daily_plan_update_guard before insert or update on public.daily_plans for each row execute function public.enforce_plan_update();

create or replace function public.log_plan_change()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  insert into public.plan_history(household_id,plan_id,actor_id,action,old_data,new_data)
  values(new.household_id,new.id,coalesce(auth.uid(),new.updated_by),case when tg_op='INSERT' then 'created' when new.approval_status='approved' then 'approved' else 'updated' end,case when tg_op='UPDATE' then to_jsonb(old) else null end,to_jsonb(new));
  return new;
end $$;
create trigger daily_plan_history after insert or update on public.daily_plans for each row execute function public.log_plan_change();

alter table public.households enable row level security;
alter table public.household_members enable row level security;
alter table public.daily_plans enable row level security;
alter table public.push_subscriptions enable row level security;
alter table public.plan_history enable row level security;

create policy "members read household" on public.households for select to authenticated using (public.is_household_member(id));
create policy "members see household members" on public.household_members for select to authenticated using (public.is_household_member(household_id));
create policy "members read plans" on public.daily_plans for select to authenticated using (public.is_household_member(household_id));
create policy "members create plans" on public.daily_plans for insert to authenticated with check (public.is_household_member(household_id) and created_by=auth.uid() and updated_by=auth.uid());
create policy "members update plans" on public.daily_plans for update to authenticated using (public.is_household_member(household_id)) with check (public.is_household_member(household_id) and updated_by=auth.uid());
create policy "own subscriptions read" on public.push_subscriptions for select to authenticated using (user_id=auth.uid());
create policy "own subscriptions create" on public.push_subscriptions for insert to authenticated with check (user_id=auth.uid());
create policy "own subscriptions update" on public.push_subscriptions for update to authenticated using (user_id=auth.uid()) with check (user_id=auth.uid());
create policy "own subscriptions delete" on public.push_subscriptions for delete to authenticated using (user_id=auth.uid());
create policy "members read plan history" on public.plan_history for select to authenticated using (public.is_household_member(household_id));

grant select on public.households,public.household_members,public.daily_plans,public.plan_history to authenticated;
grant insert,update on public.daily_plans to authenticated;
grant select,insert,update,delete on public.push_subscriptions to authenticated;
alter publication supabase_realtime add table public.daily_plans;

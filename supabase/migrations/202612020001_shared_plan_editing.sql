-- Both members of a household can create and update the shared daily plan.
-- Approval fields are removed so edits no longer require a second user action.
drop trigger if exists daily_plan_update_guard on public.daily_plans;
drop trigger if exists daily_plan_history on public.daily_plans;

alter table public.daily_plans drop column if exists approval_status;
alter table public.daily_plans drop column if exists approved_by;
alter table public.daily_plans drop constraint if exists daily_plans_household_id_plan_date_key;
create unique index if not exists daily_plans_household_date_owner_key
  on public.daily_plans(household_id, plan_date, created_by);

create or replace function public.enforce_plan_update()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_household_member(new.household_id) then
    raise exception 'Only household members can manage daily plans';
  end if;

  if tg_op = 'INSERT' then
    if new.created_by <> auth.uid() or new.updated_by <> auth.uid() then
      raise exception 'Plan creator and editor must match the authenticated user';
    end if;
    return new;
  end if;

  if new.household_id <> old.household_id or new.plan_date <> old.plan_date or new.created_by <> old.created_by then
    raise exception 'Plan identity fields are immutable';
  end if;
  if new.created_by <> auth.uid() then
    raise exception 'Users can only edit their own daily plans';
  end if;
  if new.updated_by <> auth.uid() then
    raise exception 'updated_by must match the authenticated user';
  end if;

  new.updated_at := now();
  return new;
end $$;

create trigger daily_plan_update_guard
before insert or update on public.daily_plans
for each row execute function public.enforce_plan_update();

create or replace function public.log_plan_change()
returns trigger language plpgsql security definer set search_path = public
as $$
begin
  insert into public.plan_history(household_id,plan_id,actor_id,action,old_data,new_data)
  values(new.household_id,new.id,coalesce(auth.uid(),new.updated_by),case when tg_op='INSERT' then 'created' else 'updated' end,case when tg_op='UPDATE' then to_jsonb(old) else null end,to_jsonb(new));
  return new;
end $$;

create trigger daily_plan_history
after insert or update on public.daily_plans
for each row execute function public.log_plan_change();

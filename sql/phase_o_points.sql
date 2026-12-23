-- 基翔學習通（測試版）：實體點數發放名單。需先執行 phase_n_game.sql，可重複執行
-- 上週 KPI 100% 發 500；依最後一筆審核通過的先後，前三名另加分組點數 300／200／100
-- 有更早的欠項（未交）：不發點，也不佔前三名
alter table public.game_tasks add column if not exists done_at timestamptz;
update public.game_tasks g set done_at = coalesce(t.done_at, t.reviewed_at, now())
  from public.tasks t where t.id = g.task_id and g.done and g.done_at is null;

create or replace function private.game_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if not new.done then new.done_at := null;
  elsif tg_op = 'INSERT' or not old.done then
    new.done_at := coalesce((select coalesce(t.done_at, t.reviewed_at) from public.tasks t where t.id = new.task_id), now());
  else new.done_at := old.done_at;
  end if;
  return new;
end $$;
drop trigger if exists game_stamp on public.game_tasks;
create trigger game_stamp before insert or update on public.game_tasks
  for each row execute function private.game_stamp();

create table if not exists public.game_points (   -- 按「已發」時把當下的點數定下來
  class_id text not null,
  week_start date not null,
  student_id text not null references public.students(id) on delete cascade,
  base int not null,
  bonus int not null,
  given_at timestamptz not null default now(),
  primary key (class_id, week_start, student_id)
);
alter table public.game_points enable row level security;
drop trigger if exists jx_director_readonly on public.game_points;
create trigger jx_director_readonly before insert or update or delete on public.game_points
  for each row execute function private.guard_director_readonly();

create or replace function private.game_points_rows(p_class text, p_now timestamptz default now())
returns jsonb language sql stable security definer set search_path = '' as $$
  with w as (select d - (extract(isodow from d)::int - 1) - 7 as start from (select private.game_day(p_now) d) x),
  k as (
    select s.id, s.name, count(*) total, count(*) filter (where g.done) done, max(g.done_at) finished
      from w join public.game_tasks g on g.class_id = p_class and g.date between w.start and w.start + 6
      join public.students s on s.id = g.student_id
     group by s.id, s.name),
  o as (
    select k.*, (select count(*) from public.tasks t, w where t.student_id = k.id and t.date < w.start
                   and t.teacher_status <> '已完成' and not t.pending_review) old_overdue from k),
  r as (
    select o.*, case when done = total and old_overdue = 0
                     then row_number() over (partition by (done = total and old_overdue = 0) order by finished, name) end rnk from o)
  select jsonb_build_object('weekStart', (select start from w), 'list', coalesce((
    select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'done', r.done, 'total', r.total, 'rank', r.rnk,
        'base', coalesce(p.base, case when r.done = r.total and r.old_overdue = 0 then 500 else 0 end),
        'bonus', coalesce(p.bonus, case r.rnk when 1 then 300 when 2 then 200 when 3 then 100 else 0 end),
        'given', p.student_id is not null,
        'oldOverdue', r.old_overdue)
      order by r.rnk nulls last, r.name)
    from r left join public.game_points p
      on p.class_id = p_class and p.student_id = r.id and p.week_start = (select start from w)), '[]'))
$$;

create or replace function public.game_points_list()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce((select private.is_teacher()), false) or (select private.my_class_id()) is null then
    raise exception 'only teachers' using errcode = '42501';
  end if;
  return private.game_points_rows((select private.my_class_id()));
end $$;

create or replace function public.game_points_give(p_student_id text, p_week date, p_given boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_class text := (select private.my_class_id()); v_all jsonb; v_row jsonb;
begin
  v_all := public.game_points_list();
  if (v_all->>'weekStart')::date <> p_week then raise exception '週次已更新，請重新整理'; end if;
  select x into v_row from jsonb_array_elements(v_all->'list') x where x->>'id' = p_student_id;
  if not p_given then
    delete from public.game_points where class_id = v_class and week_start = p_week and student_id = p_student_id;
  elsif v_row is not null and (v_row->>'base')::int > 0 then
    insert into public.game_points (class_id, week_start, student_id, base, bonus)
    values (v_class, p_week, p_student_id, (v_row->>'base')::int, (v_row->>'bonus')::int) on conflict do nothing;
  end if;
  return public.game_points_list();
end $$;

revoke all on function private.game_points_rows(text, timestamptz) from public, anon, authenticated;
revoke all on function public.game_points_list(), public.game_points_give(text, date, boolean) from public, anon;
grant execute on function public.game_points_list(), public.game_points_give(text, date, boolean) to authenticated;

-- 基翔學習通（測試版）：升級曲線、寶箱點數加乘、碎片按完成率。需先執行 phase_r_shards.sql，可重複執行
-- 升到下一級所需經驗：100 起，每級多 50
create or replace function private.game_need(l int) returns int language sql immutable set search_path = '' as $$
  select 100 * (l - 1) + 25 * (l - 1) * (l - 2)
$$;
create or replace function private.game_level(xp int) returns int language sql immutable set search_path = '' as $$
  select floor((sqrt(5625 + 100 * xp::numeric) - 75) / 50)::int + 1
$$;
-- 寶箱點數加乘（只乘 500 的基本點，且上週 KPI 100% 才拿得到）
create or replace function private.game_mult(l int) returns numeric language sql immutable set search_path = '' as $$
  select case when l >= 15 then 1.3 when l >= 10 then 1.2 when l >= 5 then 1.1 else 1 end
$$;
alter table public.game_claims add column if not exists mult numeric not null default 1;


create or replace function private.game_state_for(p_sid text, p_class text, p_now timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := private.game_day(p_now);
  v_mon date := v_today - (extract(isodow from v_today)::int - 1);
  v_xp int; v_overdue jsonb; v_weeks jsonb := '[]'; w date; v_total int; v_dmg int; v_mine int; v_hp int;
  v_claimed boolean; v_open boolean;
begin
  -- 經驗值：完成 10、準時再加 5；同一派發日最多 60
  select coalesce(sum(least(x, 60)), 0) into v_xp from (
    select sum(10 + case when on_time then 5 else 0 end) x from public.game_tasks
     where student_id = p_sid and done group by date) d;
  -- 拖欠：超過 2 個上課日還沒交（待訂正從退回那天起算）；已送出待審核不算
  select coalesce(jsonb_agg(jsonb_build_object('subject', subject, 'title', title, 'date', date, 'status', teacher_status) order by date), '[]')
    into v_overdue from public.tasks
   where student_id = p_sid and teacher_status <> '已完成' and not pending_review
     and v_today > private.add_school_days(
           case when teacher_status = '待訂正' and reviewed_at is not null
                then greatest(date, private.game_day(reviewed_at)) else date end, 2);
  foreach w in array array[v_mon, v_mon - 7] loop
    select count(*), count(*) filter (where done), count(*) filter (where done and student_id = p_sid)
      into v_total, v_dmg, v_mine from public.game_tasks
     where class_id = p_class and date between w and w + 6 and date <= v_today;
    v_hp := ceil(v_total * 0.8);
    v_claimed := exists (select 1 from public.game_claims where student_id = p_sid and class_id = p_class and week_start = w);
    v_open := v_today between w + 4 and w + 9;   -- 週五開放領取，到下週三
    v_weeks := v_weeks || jsonb_build_object('weekStart', w, 'hp', v_hp, 'damage', v_dmg, 'mine', v_mine,
      'claimed', v_claimed, 'open', v_open,
      'canClaim', v_open and not v_claimed and v_hp > 0 and v_dmg >= v_hp and v_mine > 0 and jsonb_array_length(v_overdue) = 0);
  end loop;
  return jsonb_build_object('xp', v_xp, 'level', private.game_level(v_xp),
    'xpInto', v_xp - private.game_need(private.game_level(v_xp)),
    'xpNeed', private.game_need(private.game_level(v_xp) + 1) - private.game_need(private.game_level(v_xp)), 'overdue', v_overdue, 'weeks', v_weeks,
    'trophies', (select count(*) from public.game_claims where student_id = p_sid));
end $$;

create or replace function public.game_state(p_student_id text, p_class text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(p_student_id = (select private.my_student_id()), false)
     and not coalesce((select private.is_teacher()) and p_class = (select private.my_class_id()), false) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not exists (select 1 from public.class_students where class_id = p_class and student_id = p_student_id) then
    raise exception 'not in class' using errcode = '42501';
  end if;
  return private.game_state_for(p_student_id, p_class) || jsonb_build_object(
    'look', coalesce((select look from public.game_hero where student_id = p_student_id), 'boy'),
    'job', (select job from public.game_hero where student_id = p_student_id),
    'cards', coalesce((select jsonb_agg(jsonb_build_object('week', c.week_start,
          'done', (select count(*) from public.game_tasks g where g.student_id = c.student_id and g.class_id = c.class_id
              and g.done and g.date between c.week_start and c.week_start + 6),
          'total', (select count(*) from public.game_tasks g where g.student_id = c.student_id and g.class_id = c.class_id
              and g.date between c.week_start and c.week_start + 6)) order by c.week_start, c.class_id)
        from public.game_claims c where c.student_id = p_student_id), '[]'));
end $$;

create or replace function public.game_claim(p_class text, p_week date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_sid text := (select private.my_student_id()); v_state jsonb;
begin
  if v_sid is null then raise exception 'only students can claim' using errcode = '42501'; end if;
  v_state := public.game_state(v_sid, p_class);
  if not exists (select 1 from jsonb_array_elements(v_state->'weeks') w
                  where (w->>'weekStart')::date = p_week and (w->>'canClaim')::boolean) then
    raise exception '目前還不能領取';
  end if;
  insert into public.game_claims (student_id, class_id, week_start, mult)
  values (v_sid, p_class, p_week, private.game_mult((v_state->>'level')::int)) on conflict do nothing;   -- 加乘按開箱當下的等級定下來
  return public.game_state(v_sid, p_class);
end $$;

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
        'base', coalesce(p.base, case when r.done = r.total and r.old_overdue = 0 then round(500 * coalesce(c.mult, 1))::int else 0 end),
        'mult', coalesce(c.mult, 1), 'claimed', c.student_id is not null,
        'bonus', coalesce(p.bonus, case r.rnk when 1 then 300 when 2 then 200 when 3 then 100 else 0 end),
        'given', p.student_id is not null,
        'oldOverdue', r.old_overdue)
      order by r.rnk nulls last, r.name)
    from r left join public.game_points p
      on p.class_id = p_class and p.student_id = r.id and p.week_start = (select start from w)
    left join public.game_claims c
      on c.class_id = p_class and c.student_id = r.id and c.week_start = (select start from w)), '[]'))
$$;

revoke all on function private.game_need(int), private.game_level(int), private.game_mult(int) from public, anon, authenticated;

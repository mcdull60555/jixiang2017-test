-- 冒險模式：攻擊力依等級與本週完成項數變動；王沒打倒時依貢獻給碎片
alter table public.game_claims add column if not exists win boolean not null default true;
alter table public.game_claims add column if not exists shards int;   -- 只有王沒打倒的獎勵會存

-- 王的血量與傷害。每一下 = 10 × 等級加成 × 連擊加成 × 浮動(0.85~1.15)
create or replace function private.game_boss(p_sid text, p_class text, w date, v_today date,
  out hp numeric, out dmg numeric, out mine numeric, out mine_cnt int, out people int)
language sql stable security definer set search_path = '' as $$
  with t as (
    select task_id, student_id, done, done_at from public.game_tasks
     where class_id = p_class and date between w and w + 6 and date <= v_today),
  lv as (
    select student_id, private.game_level(coalesce(sum(least(x, 60)), 0)::int) l from (
      select student_id, sum(10 + case when on_time then 5 else 0 end) x from public.game_tasks
       where done and student_id in (select student_id from t) group by student_id, date) d group by student_id),
  hit as (
    select t.student_id,
           10 * (1 + least(0.02 * (coalesce(lv.l, 1) - 1), 0.5))
              * (1 + 0.03 * least(row_number() over (partition by t.student_id order by t.done_at, t.task_id) - 1, 10))
              * (0.85 + 0.01 * (((hashtext(t.task_id) % 31) + 31) % 31)) as p
      from t left join lv using (student_id) where t.done)
  select (select count(*) from t) * 10 * (0.95 + 0.01 * (((hashtext(p_class || w::text) % 11) + 11) % 11)),
         coalesce((select sum(p) from hit), 0),
         coalesce((select sum(p) from hit where student_id = p_sid), 0),
         (select count(*)::int from hit where student_id = p_sid),
         (select count(distinct student_id)::int from t)
$$;
revoke all on function private.game_boss(text, text, date, date) from public;

create or replace function private.game_state_for(p_sid text, p_class text, p_now timestamptz default now())
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := private.game_day(p_now);
  v_mon date := v_today - (extract(isodow from v_today)::int - 1);
  v_xp int; v_overdue jsonb; v_weeks jsonb := '[]'; w date; b record;
  v_claimed boolean; v_open boolean; v_win boolean; v_late boolean; v_cons int; v_done int; v_all int; v_ok boolean;
begin
  select coalesce(sum(least(x, 60)), 0) into v_xp from (
    select sum(10 + case when on_time then 5 else 0 end) x from public.game_tasks
     where student_id = p_sid and done group by date) d;
  select coalesce(jsonb_agg(jsonb_build_object('subject', subject, 'title', title, 'date', date, 'status', teacher_status) order by date), '[]')
    into v_overdue from public.tasks
   where student_id = p_sid and teacher_status <> '已完成' and not pending_review
     and v_today > private.add_school_days(
           case when teacher_status = '待訂正' and reviewed_at is not null
                then greatest(date, private.game_day(reviewed_at)) else date end, 2);
  v_ok := jsonb_array_length(v_overdue) = 0;
  foreach w in array array[v_mon, v_mon - 7] loop
    select * into b from private.game_boss(p_sid, p_class, w, v_today);
    select count(*) filter (where done), count(*) into v_done, v_all from public.game_tasks
     where student_id = p_sid and class_id = p_class and date between w and w + 6;
    v_claimed := exists (select 1 from public.game_claims where student_id = p_sid and class_id = p_class and week_start = w);
    v_open := v_today between w + 4 and w + 8;
    v_late := v_today between w + 7 and w + 8;   -- 沒打倒的獎勵：下週一、二才開放，避免提早領走
    v_win := b.hp > 0 and b.dmg >= b.hp;
    -- 照實際傷害比例：10 片 ×（自己傷害 × 人數 / 王血量），最多 8 片，也不超過打倒時可拿的片數
    v_cons := case when b.mine > 0 and not v_win then greatest(1, least(
        round(10 * b.mine * b.people / b.hp)::int, 8,
        round(10.0 * v_done / greatest(v_all, 1))::int)) else 0 end;
    v_weeks := v_weeks || jsonb_build_object('weekStart', w,
      'hp', case when b.hp > 0 then 100 else 0 end,                      -- 只給百分比，不給實際數字
      'damage', case when v_win then 100 when b.hp > 0 then least(floor(100 * b.dmg / b.hp), 99) else 0 end,
      'share', case when b.dmg > 0 then round(100 * b.mine / b.dmg) else 0 end,
      'mine', b.mine_cnt, 'claimed', v_claimed, 'open', v_open, 'win', v_win, 'consolation', v_cons,
      'canClaim', v_ok and not v_claimed and b.mine_cnt > 0 and ((v_win and v_open) or (not v_win and v_late)));
  end loop;
  return jsonb_build_object('xp', v_xp, 'level', private.game_level(v_xp),
    'xpInto', v_xp - private.game_need(private.game_level(v_xp)),
    'xpNeed', private.game_need(private.game_level(v_xp) + 1) - private.game_need(private.game_level(v_xp)),
    'overdue', v_overdue, 'weeks', v_weeks,
    'trophies', (select count(*) from public.game_claims where student_id = p_sid and win));
end $$;

create or replace function public.game_claim(p_class text, p_week date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_sid text := (select private.my_student_id()); v_state jsonb; v_w jsonb; v_win boolean;
begin
  if v_sid is null then raise exception 'only students can claim' using errcode = '42501'; end if;
  v_state := public.game_state(v_sid, p_class);
  select x into v_w from jsonb_array_elements(v_state->'weeks') x
   where (x->>'weekStart')::date = p_week and (x->>'canClaim')::boolean;
  if v_w is null then raise exception '目前還不能領取'; end if;
  v_win := (v_w->>'win')::boolean;
  insert into public.game_claims (student_id, class_id, week_start, mult, win, shards)
  values (v_sid, p_class, p_week, case when v_win then private.game_mult((v_state->>'level')::int) else 1 end,
          v_win, case when v_win then null else (v_w->>'consolation')::int end) on conflict do nothing;
  return public.game_state(v_sid, p_class);
end $$;

-- game_state：寶箱紀錄多帶 shards
do $do$
declare f text;
begin
  select pg_get_functiondef('public.game_state(text,text)'::regprocedure) into f;
  if position('''shards'', c.shards' in f) = 0 then
    f := replace(f, '''week'', c.week_start,', '''week'', c.week_start, ''shards'', c.shards,');
    execute f;
  end if;
end $do$;

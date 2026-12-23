-- 基翔學習通（測試版）：冒險模式（經驗值／裝備／全班打王），可重複執行
-- 規則：老師審核「已完成」才有經驗值與傷害；有拖欠項目的學生，打王獎勵鎖住。

create table if not exists public.game_tasks (   -- 作業會被每日清理，所以遊戲紀錄另外存
  task_id text primary key,
  student_id text not null references public.students(id) on delete cascade,
  class_id text,
  date date not null,
  done boolean not null default false,
  on_time boolean not null default false
);
create table if not exists public.game_claims (
  student_id text not null references public.students(id) on delete cascade,
  class_id text not null,
  week_start date not null,
  claimed_at timestamptz not null default now(),
  primary key (student_id, class_id, week_start)
);
alter table public.game_tasks enable row level security;   -- 不開 policy，只能經由下面的函式
alter table public.game_claims enable row level security;

-- 往後第 n 個上課日（週六日不算）
create or replace function private.add_school_days(d date, n int)
returns date language sql immutable set search_path = '' as $$
  select x::date from generate_series(d + 1, d + n * 3 + 3, interval '1 day') x
   where extract(isodow from x) < 6 order by x offset n - 1 limit 1
$$;
-- 台灣時間，05:00 換日
create or replace function private.game_day(t timestamptz)
returns date language sql stable set search_path = '' as $$
  select ((t at time zone 'Asia/Taipei') - interval '5 hours')::date
$$;

create or replace function private.game_sync()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_done boolean;
begin
  if tg_op = 'DELETE' then
    delete from public.game_tasks where task_id = old.id and not done;  -- 已完成的保留經驗值
    return old;
  end if;
  v_done := new.teacher_status = '已完成';
  insert into public.game_tasks (task_id, student_id, class_id, date, done, on_time)
  values (new.id, new.student_id, new.class_id, new.date, v_done,
          v_done and private.game_day(coalesce(new.submitted_at, new.done_at, new.reviewed_at, now()))
                     <= private.add_school_days(new.date, 2))
  on conflict (task_id) do update set student_id = excluded.student_id, class_id = excluded.class_id,
          date = excluded.date, done = excluded.done, on_time = excluded.on_time;
  return new;
end $$;
drop trigger if exists game_sync on public.tasks;
create trigger game_sync after insert or update or delete on public.tasks
  for each row execute function private.game_sync();

insert into public.game_tasks (task_id, student_id, class_id, date, done, on_time)
select id, student_id, class_id, date, teacher_status = '已完成',
       teacher_status = '已完成' and private.game_day(coalesce(submitted_at, done_at, reviewed_at, now()))
                                     <= private.add_school_days(date, 2)
  from public.tasks on conflict (task_id) do nothing;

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
  return jsonb_build_object('xp', v_xp, 'level', 1 + v_xp / 100, 'overdue', v_overdue, 'weeks', v_weeks,
    'trophies', (select count(*) from public.game_claims where student_id = p_sid));
end $$;

create or replace function public.game_state(p_student_id text, p_class text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not coalesce(p_student_id = (select private.my_student_id()), false)
     and not ((select private.is_teacher()) and p_class = (select private.my_class_id())) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if not exists (select 1 from public.class_students where class_id = p_class and student_id = p_student_id) then
    raise exception 'not in class' using errcode = '42501';
  end if;
  return private.game_state_for(p_student_id, p_class);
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
  insert into public.game_claims (student_id, class_id, week_start) values (v_sid, p_class, p_week) on conflict do nothing;
  return public.game_state(v_sid, p_class);
end $$;

revoke all on function private.game_state_for(text, text, timestamptz) from public, anon, authenticated;
revoke all on function public.game_state(text, text), public.game_claim(text, date) from public, anon;
grant execute on function public.game_state(text, text), public.game_claim(text, date) to authenticated;

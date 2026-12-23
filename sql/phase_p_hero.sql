-- 基翔學習通（測試版）：角色外觀與 Lv.10 轉職。需先執行 phase_n_game.sql，可重複執行
create table if not exists public.game_hero (
  student_id text primary key references public.students(id) on delete cascade,
  look text not null default 'boy' check (look in ('boy','girl')),
  job text check (job in ('sword','mage','archer','thief','pirate','support'))
);
alter table public.game_hero enable row level security;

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
    'job', (select job from public.game_hero where student_id = p_student_id));
end $$;

-- 學生自己選外觀；職業要 Lv.10，選定後不能改
create or replace function public.game_set_hero(p_class text, p_look text, p_job text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_sid text := (select private.my_student_id());
begin
  if v_sid is null then raise exception 'only students' using errcode = '42501'; end if;
  if p_job is not null and (private.game_state_for(v_sid, p_class)->>'level')::int < 10 then
    raise exception 'Lv.10 才能轉職';
  end if;
  insert into public.game_hero as h (student_id, look, job) values (v_sid, coalesce(p_look, 'boy'), p_job)
  on conflict (student_id) do update set look = coalesce(p_look, h.look), job = coalesce(h.job, excluded.job);
  return public.game_state(v_sid, p_class);
end $$;
revoke all on function public.game_set_hero(text, text, text) from public, anon;
grant execute on function public.game_set_hero(text, text, text) to authenticated;

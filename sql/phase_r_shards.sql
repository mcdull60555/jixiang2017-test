-- 基翔學習通（測試版）：怪物碎片。需先執行 phase_q_cards.sql，可重複執行
-- cards 改為 [{week, hits}]：每個已領寶箱的那一週，自己完成幾項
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
    'cards', coalesce((select jsonb_agg(jsonb_build_object('week', c.week_start, 'hits',
          (select count(*) from public.game_tasks g where g.student_id = c.student_id and g.class_id = c.class_id
              and g.done and g.date between c.week_start and c.week_start + 6)) order by c.week_start, c.class_id)
        from public.game_claims c where c.student_id = p_student_id), '[]'));
end $$;

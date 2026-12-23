-- 冒險模式：還沒選角色時 look 回傳 null，前端才知道要顯示選角畫面。可重複執行
do $$
declare v text;
begin
  select pg_get_functiondef('public.game_state(text,text)'::regprocedure) into v;
  execute replace(v, $q$coalesce((select look from public.game_hero where student_id = p_student_id), 'boy')$q$,
                     $q$(select look from public.game_hero where student_id = p_student_id)$q$);
end $$;

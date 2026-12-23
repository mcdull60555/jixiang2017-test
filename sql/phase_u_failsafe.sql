-- 基翔學習通：遊戲紀錄出錯只記警告，不擋派作業與審核。需先執行 phase_n_game.sql，可重複執行
-- 正式庫（2026-12-23 安裝，migration game_adventure_mode）＝ phase n～t 的最終版＋本檔；正式庫沒有唯讀主管，未建 jx_director_readonly
-- 要停用遊戲紀錄：drop trigger game_sync on public.tasks;
create or replace function private.game_sync()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_done boolean;
begin
  begin
    if tg_op = 'DELETE' then
      delete from public.game_tasks where task_id = old.id and not done;
    else
      v_done := new.teacher_status = '已完成';
      insert into public.game_tasks (task_id, student_id, class_id, date, done, on_time)
      values (new.id, new.student_id, new.class_id, new.date, v_done,
              v_done and private.game_day(coalesce(new.submitted_at, new.done_at, new.reviewed_at, now()))
                         <= private.add_school_days(new.date, 2))
      on conflict (task_id) do update set student_id = excluded.student_id, class_id = excluded.class_id,
              date = excluded.date, done = excluded.done, on_time = excluded.on_time;
    end if;
  exception when others then
    raise warning 'game_sync: %', sqlerrm;
  end;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $$;

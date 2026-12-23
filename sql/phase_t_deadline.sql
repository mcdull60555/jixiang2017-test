-- 基翔學習通（測試版）：寶箱改為週五到下週二開放（週三發點）。需先執行 phase_s_balance.sql，可重複執行
do $do$
begin
  execute replace(pg_get_functiondef('private.game_state_for(text,text,timestamptz)'::regprocedure),
                  'between w + 4 and w + 9', 'between w + 4 and w + 8');
end $do$;

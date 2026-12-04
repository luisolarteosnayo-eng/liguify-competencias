-- ============================================================================
-- 🏅 RANKING: refresco CONCURRENTLY (2026-12-04)
-- Problema: refresh normal bloquea las mv_ranking_* con AccessExclusive varios
-- minutos → el público pierde la sección RANKING y el perfil de jugador
-- mientras refresca (caída del 02–04/12 por el job temporal cada 5 min).
-- Solución: REFRESH ... CONCURRENTLY (las 3 vistas tienen índice único) no
-- bloquea las lecturas. CONCURRENTLY no puede correr dentro de una función ni
-- de un comando multi-statement (transacción implícita), así que:
--  · el timeout se fija a nivel del rol postgres (las sesiones del cron)
--  · el semanal se divide en 3 jobs de UN statement, escalonados
-- Ejecutar en Supabase SQL Editor.
-- ============================================================================

-- 0) Timeout amplio para las sesiones del rol postgres (cron incluido).
--    (El SQL Editor sigue limitado por su gateway ~1 min; esto no lo cambia.)
alter role postgres set statement_timeout = '30min';

-- 1) Fuera el job semanal anterior (función bloqueante)
select cron.unschedule('liguify_ranking_semanal')
where exists (select 1 from cron.job where jobname='liguify_ranking_semanal');

-- 2) Tres jobs de un solo statement, lunes madrugada (hora Lima = UTC-5):
--    1:00 global · 1:20 torneo · 1:40 categoría
select cron.schedule('liguify_ranking_s1','0 6 * * 1',
  $$refresh materialized view concurrently competencias.mv_ranking_global$$);
select cron.schedule('liguify_ranking_s2','20 6 * * 1',
  $$refresh materialized view concurrently competencias.mv_ranking_torneo$$);
select cron.schedule('liguify_ranking_s3','40 6 * * 1',
  $$refresh materialized view concurrently competencias.mv_ranking_categoria$$);

-- VERIFICACIÓN
select jobid, jobname, schedule, active from cron.job order by jobid;

-- ============================================================================
-- 📌 "EJECUTAR RANKING AHORA" (manual, sin tumbar el público):
--    programar 3 jobs temporales escalonados y quitarlos al terminar.
--
-- select cron.schedule('rk_now_1','* * * * *',
--   $$refresh materialized view concurrently competencias.mv_ranking_global$$);
-- select cron.schedule('rk_now_2','*/7 * * * *',
--   $$refresh materialized view concurrently competencias.mv_ranking_torneo$$);
-- select cron.schedule('rk_now_3','*/9 * * * *',
--   $$refresh materialized view concurrently competencias.mv_ranking_categoria$$);
-- -- cuando la fecha del ranking cambie (y SIEMPRE, no olvidarlo):
-- select cron.unschedule('rk_now_1');
-- select cron.unschedule('rk_now_2');
-- select cron.unschedule('rk_now_3');
-- ============================================================================

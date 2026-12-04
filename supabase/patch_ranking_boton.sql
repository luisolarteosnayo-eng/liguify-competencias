-- ============================================================================
-- 🏅 BOTÓN "ACTUALIZAR RANKING" (2026-12-04)
-- El admin de la marca dispara el recálculo del ranking desde el admin, sin
-- SQL Editor. La función NO refresca directo (CONCURRENTLY no puede correr
-- dentro de una función): programa 3 jobs pg_cron de un statement, escalonados
-- en los próximos minutos, más un 4º job que los limpia a todos (incluido él
-- mismo) al terminar. Los refrescos son CONCURRENTLY → el público nunca pierde
-- el ranking mientras recalcula.
-- Requiere el patch_ranking_concurrente.sql (timeout 30min en rol postgres).
-- Ejecutar en Supabase SQL Editor.
-- ============================================================================

create or replace function competencias.solicitar_actualizar_ranking()
returns text language plpgsql security definer
set search_path = competencias, public as $$
declare m1 int; m2 int; m3 int; mc int;
begin
  if auth.uid() is null
     or not exists (select 1 from usuario_marca
                    where usuario_id = auth.uid() and rol = 'admin_marca') then
    raise exception 'Solo un admin de marca puede actualizar el ranking';
  end if;
  -- minutos escalonados: global +2 · torneo +9 · categoría +14 · limpieza +26
  m1 := (extract(minute from now())::int + 2) % 60;
  m2 := (m1 + 7) % 60;
  m3 := (m2 + 5) % 60;
  mc := (m3 + 12) % 60;
  perform cron.schedule('rk_once_1', m1 || ' * * * *',
    'refresh materialized view concurrently competencias.mv_ranking_global');
  perform cron.schedule('rk_once_2', m2 || ' * * * *',
    'refresh materialized view concurrently competencias.mv_ranking_torneo');
  perform cron.schedule('rk_once_3', m3 || ' * * * *',
    'refresh materialized view concurrently competencias.mv_ranking_categoria');
  perform cron.schedule('rk_once_clean', mc || ' * * * *',
    $c$select cron.unschedule(j) from unnest(array['rk_once_1','rk_once_2','rk_once_3','rk_once_clean']) t(j)$c$);
  return 'Actualización en marcha: el ranking quedará al día ~'
         || to_char((now() + interval '16 min') at time zone 'America/Lima','HH24:MI')
         || ' (hora Lima). El público lo sigue viendo mientras tanto.';
end $$;
revoke execute on function competencias.solicitar_actualizar_ranking() from public, anon;
grant execute on function competencias.solicitar_actualizar_ranking() to authenticated;

-- VERIFICACIÓN
select proname from pg_proc p join pg_namespace n on n.oid=p.pronamespace
where n.nspname='competencias' and proname='solicitar_actualizar_ranking';

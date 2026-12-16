-- ============================================================================
-- ⚖ RECLAMOS: VENTANA CONFIGURABLE POR TORNEO (2026-12-16)
-- Antes solo se podía reclamar sobre la ÚLTIMA fecha jugada — con doble fecha
-- por fin de semana (LIGUILLA ASCENSO) la fecha del sábado quedaba
-- irreclamable al jugarse la del domingo, y los equipos que descansaban la
-- última fecha no podían reclamar nada.
-- Nueva regla: se puede reclamar sobre cualquier partido jugado dentro de los
-- últimos N días (torneo.reclamo_dias_ventana, default 3, día de Lima).
-- Ejecutar en Supabase SQL Editor.
-- ============================================================================

alter table competencias.torneo
  add column if not exists reclamo_dias_ventana int not null default 3;

-- 1) Partidos reclamables = jugados/en juego dentro de la ventana del torneo
create or replace function competencias.partidos_reclamables(p_equipo uuid)
returns table(partido_id uuid, fecha_numero int, dia date, hora time,
              local text, visita text, gl int, gv int, estado text, rival_equipo_id uuid)
language sql stable security definer
set search_path = competencias, public as $$
  select p.id, j.numero, p.fecha, p.hora,
         coalesce(el.nombre, cll.nombre), coalesce(ev.nombre, clv.nombre),
         p.goles_local, p.goles_visita, p.estado,
         case when p.local_id = p_equipo then p.visita_id else p.local_id end
  from competencias.equipo e
  join competencias.categoria c on c.id = e.categoria_id
  join competencias.torneo t    on t.id = c.torneo_id
  join competencias.partido p on (p.local_id = e.id or p.visita_id = e.id)
                             and p.categoria_id = e.categoria_id
  left join competencias.jornada j on j.id = p.jornada_id
  left join competencias.equipo el on el.id = p.local_id
  left join competencias.club cll  on cll.id = el.club_id
  left join competencias.equipo ev on ev.id = p.visita_id
  left join competencias.club clv  on clv.id = ev.club_id
  where e.id = p_equipo
    and competencias.gestiona_equipo(p_equipo)
    and p.visible and p.estado in ('finalizado','walkover','en_vivo')
    and p.fecha is not null
    and p.fecha >= ((now() at time zone 'America/Lima')::date - coalesce(t.reclamo_dias_ventana,3))
  order by p.fecha desc, p.hora desc
$$;
revoke execute on function competencias.partidos_reclamables(uuid) from public, anon;
grant  execute on function competencias.partidos_reclamables(uuid) to authenticated;

-- 2) Crear reclamo: misma validación por ventana (reemplaza "última fecha")
create or replace function competencias.crear_reclamo(p_partido uuid, p_equipo uuid)
returns jsonb language plpgsql security definer
set search_path = competencias, public as $$
declare v_p record; v_t record; v_rival uuid; v_num int; v_cod text; v_id uuid; v_dias int;
begin
  if auth.uid() is null then raise exception 'Debes iniciar sesión'; end if;
  if not competencias.gestiona_equipo(p_equipo) then
    raise exception 'No gestionas este equipo';
  end if;
  select p.*, c.torneo_id as tid into v_p
  from competencias.partido p join competencias.categoria c on c.id = p.categoria_id
  where p.id = p_partido;
  if v_p.id is null then raise exception 'Partido no encontrado'; end if;
  if v_p.local_id <> p_equipo and v_p.visita_id <> p_equipo then
    raise exception 'Tu equipo no jugó ese partido';
  end if;
  if v_p.estado not in ('finalizado','walkover','en_vivo') then
    raise exception 'Solo se reclama sobre partidos jugados o en juego';
  end if;
  select * into v_t from competencias.torneo where id = v_p.tid;
  v_dias := coalesce(v_t.reclamo_dias_ventana, 3);
  if v_p.fecha is null
     or v_p.fecha < ((now() at time zone 'America/Lima')::date - v_dias) then
    raise exception 'El plazo para reclamar este partido ya venció (el torneo permite reclamar hasta % día(s) después de jugado)', v_dias;
  end if;
  v_rival := case when v_p.local_id = p_equipo then v_p.visita_id else v_p.local_id end;
  perform pg_advisory_xact_lock(hashtext('reclamo-'||v_t.id::text));
  select coalesce(max(numero),0)+1 into v_num from competencias.reclamo where torneo_id = v_t.id;
  v_cod := 'RECLAMO '||coalesce(v_t.anio::text, to_char(now(),'YYYY'))||' '||lpad(v_num::text,4,'0');
  insert into competencias.reclamo
    (torneo_id, numero, codigo, categoria_id, partido_id,
     equipo_reclamante_id, equipo_reclamado_id, creado_por)
  values (v_t.id, v_num, v_cod, v_p.categoria_id, p_partido, p_equipo, v_rival, auth.uid())
  returning id into v_id;
  return competencias.detalle_reclamo(v_id);
end $$;
revoke execute on function competencias.crear_reclamo(uuid,uuid) from public, anon;
grant  execute on function competencias.crear_reclamo(uuid,uuid) to authenticated;

notify pgrst, 'reload schema';

-- VERIFICACIÓN
select 'torneo.reclamo_dias_ventana' as objeto, count(*)::text as existe
from information_schema.columns
where table_schema='competencias' and table_name='torneo' and column_name='reclamo_dias_ventana';

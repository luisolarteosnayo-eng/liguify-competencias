-- ============================================================================
-- ⚖ SANCIÓN DISCIPLINARIA (DISC) · 2026-12-12
-- Nuevo concepto de puntuación POR PARTIDO: en cada partido se puede asignar
-- una sanción disciplinaria en puntos (-1, -2, …) a cada equipo.
--  · torneo.disc_activa: habilita el concepto en el torneo (config)
--  · partido.disc_local / disc_visita: puntos de sanción del partido
--  · vista_tabla_zona: nueva columna DISC = suma de sanciones del equipo
--    (solo partidos que computan en tabla, igual que PJ/GF/GC)
--  · DISC es una columna INFORMATIVA y de DESEMPATE: NO se resta del PTS
--    (para restar puntos del PTS ya existe el ajuste ± PTS por equipo).
--    En "Orden de tabla" se puede incluir DISC como criterio (mejor = menos
--    sancionado, es decir, DISC más alto porque los valores son negativos).
-- Ejecutar en Supabase SQL Editor.
-- ============================================================================

alter table competencias.torneo
  add column if not exists disc_activa boolean not null default false;
alter table competencias.partido
  add column if not exists disc_local  int not null default 0,
  add column if not exists disc_visita int not null default 0;

-- vista_tabla_zona: misma definición vigente (patch_ajuste_puntos) + columna
-- disc AL FINAL (create or replace view solo permite agregar al final)
create or replace view competencias.vista_tabla_zona as
with cfg as (
  select c.id as categoria_id,
         (competencias.config_efectiva(c.id)->>'puntos_ganado')::int  as pg_,
         (competencias.config_efectiva(c.id)->>'puntos_empate')::int  as pe_,
         (competencias.config_efectiva(c.id)->>'puntos_perdido')::int as pp_
  from competencias.categoria c
),
juegos as (
  select p.zona_id, p.categoria_id, e.id as equipo_id,
         case when p.local_id = e.id then p.goles_local  else p.goles_visita end as gf,
         case when p.local_id = e.id then p.goles_visita else p.goles_local  end as gc,
         case when p.local_id = e.id then p.disc_local   else p.disc_visita  end as disc
  from competencias.partido p
  join competencias.equipo e on e.id in (p.local_id, p.visita_id)
  left join competencias.jornada j on j.id = p.jornada_id
  where p.estado in ('finalizado','walkover')
    and p.goles_local is not null
    and coalesce(j.computa_en_tabla, true)
)
select z.id  as zona_id, z.nombre as zona,
       e.categoria_id, e.id as equipo_id,
       coalesce(e.nombre, cl.nombre) as equipo,
       cl.color, e.color_dot,
       count(g.equipo_id)::int                                   as pj,
       count(*) filter (where g.gf > g.gc)::int                  as pg,
       count(*) filter (where g.gf = g.gc)::int                  as pe,
       count(*) filter (where g.gf < g.gc)::int                  as pp,
       coalesce(sum(g.gf),0)::int                                as gf,
       coalesce(sum(g.gc),0)::int                                as gc,
       coalesce(sum(g.gf) - sum(g.gc),0)::int                    as dg,
       (count(*) filter (where g.gf > g.gc) * cfg.pg_
      + count(*) filter (where g.gf = g.gc) * cfg.pe_
      + count(*) filter (where g.gf < g.gc) * cfg.pp_
      + e.ajuste_puntos)::int                                    as pts,
       e.ajuste_puntos::int                                      as ajuste,
       coalesce(sum(g.disc),0)::int                              as disc
from competencias.equipo e
join competencias.club cl on cl.id = e.club_id
join cfg on cfg.categoria_id = e.categoria_id
join competencias.equipo_en_zona ez on ez.equipo_id = e.id
join competencias.zona z on z.id = ez.zona_id
left join juegos g on g.equipo_id = e.id and g.zona_id = z.id
where e.estado = 'activo'
group by z.id, z.nombre, e.categoria_id, e.id, e.nombre, cl.nombre, cl.color,
         e.color_dot, e.ajuste_puntos, cfg.pg_, cfg.pe_, cfg.pp_;

notify pgrst, 'reload schema';

-- VERIFICACIÓN
select 'torneo.disc_activa' as objeto, count(*)::text as existe
from information_schema.columns
where table_schema='competencias' and table_name='torneo' and column_name='disc_activa'
union all
select 'partido.disc_local/visita', count(*)::text from information_schema.columns
where table_schema='competencias' and table_name='partido' and column_name like 'disc\_%'
union all
select 'vista_tabla_zona.disc', count(*)::text from information_schema.columns
where table_schema='competencias' and table_name='vista_tabla_zona' and column_name='disc';

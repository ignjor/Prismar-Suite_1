-- PRISMAR SUITE · Productos: unicidad por (nombre, empresa_id)
-- =============================================================================
-- Script manual · Supabase Dashboard → SQL Editor → New Query
--
-- Equivale a la migración incremental:
--   supabase/migrations/20261219000000_productos_nombre_empresa_unique.sql
-- Aplicar UNA sola vía: este script o `supabase db push` (no ambas).
--
-- Regla instalada:
--   * (nombre, empresa_id) es única.
--   * Mismo nombre en empresas distintas: permitido.
--   * Mismo nombre en la misma empresa: rechazado.
--   * Mismo nombre con empresa_id NULL en ambos: rechazado (grupo «sin empresa»).
--   * Mismo nombre con empresa_id NULL y con una empresa válida: permitido.
--   * Incluye productos activos e inactivos.
--
-- No elimina ni modifica registros, no reconstruye la tabla, no usa
-- TRUNCATE/DELETE y no toca triggers, RPC, RLS, privilegios ni otras tablas.
-- Es idempotente: repetirlo no duplica la restricción ni falla.
-- =============================================================================

begin;

-- 1. Comprobaciones previas ----------------------------------------------------
-- Aborta sin cambios si falta la tabla o alguna de las columnas esperadas.
do $$
begin
  if pg_catalog.to_regclass('public.productos') is null then
    raise exception 'No existe public.productos. Aplica antes el módulo Productos.';
  end if;

  if not exists (
    select 1
    from pg_catalog.pg_attribute a
    where a.attrelid = 'public.productos'::regclass
      and a.attname = 'nombre'
      and a.attnum > 0
      and not a.attisdropped
  ) or not exists (
    select 1
    from pg_catalog.pg_attribute a
    where a.attrelid = 'public.productos'::regclass
      and a.attname = 'empresa_id'
      and a.attnum > 0
      and not a.attisdropped
  ) then
    raise exception 'public.productos no tiene las columnas nombre y empresa_id.';
  end if;

  raise notice 'PostgreSQL % · estrategia de unicidad: %',
    pg_catalog.current_setting('server_version'),
    case
      when pg_catalog.current_setting('server_version_num')::integer >= 150000
        then 'UNIQUE NULLS NOT DISTINCT (nombre, empresa_id)'
      else 'dos índices únicos parciales equivalentes'
    end;
end;
$$;

-- 2. Retirar la unicidad global sobre nombre -----------------------------------
-- Se detecta en el catálogo: no depende de un nombre fijo de restricción y no
-- falla si el objeto ya no existe. No toca la unicidad combinada ni otros
-- índices de la tabla.
do $$
declare
  v_restriccion record;
  v_indice record;
begin
  for v_restriccion in
    select c.conname
    from pg_catalog.pg_constraint c
    where c.conrelid = 'public.productos'::regclass
      and c.contype = 'u'
      and (
        select pg_catalog.array_agg(a.attname::text order by a.attname)
        from pg_catalog.unnest(c.conkey) as k(attnum)
        join pg_catalog.pg_attribute a
          on a.attrelid = c.conrelid
         and a.attnum = k.attnum
      ) = array['nombre']
  loop
    execute pg_catalog.format(
      'alter table public.productos drop constraint %I',
      v_restriccion.conname
    );
    raise notice 'Restricción UNIQUE global retirada: %', v_restriccion.conname;
  end loop;

  for v_indice in
    select n.nspname, ic.relname
    from pg_catalog.pg_index i
    join pg_catalog.pg_class ic on ic.oid = i.indexrelid
    join pg_catalog.pg_namespace n on n.oid = ic.relnamespace
    where i.indrelid = 'public.productos'::regclass
      and i.indisunique
      and not i.indisprimary
      and i.indpred is null
      and i.indnkeyatts = 1
      and (
        select pg_catalog.array_agg(a.attname::text order by a.attname)
        from pg_catalog.unnest(i.indkey::int2[]) as k(attnum)
        join pg_catalog.pg_attribute a
          on a.attrelid = i.indrelid
         and a.attnum = k.attnum
      ) = array['nombre']
      and not exists (
        select 1 from pg_catalog.pg_constraint c where c.conindid = i.indexrelid
      )
  loop
    execute pg_catalog.format('drop index %I.%I', v_indice.nspname, v_indice.relname);
    raise notice 'Índice único global retirado: %', v_indice.relname;
  end loop;
end;
$$;

-- 3. Crear la nueva unicidad (nombre, empresa_id) ------------------------------
do $$
declare
  v_existente text;
begin
  select c.conname
    into v_existente
  from pg_catalog.pg_constraint c
  where c.conrelid = 'public.productos'::regclass
    and c.contype = 'u'
    and (
      select pg_catalog.array_agg(a.attname::text order by a.attname)
      from pg_catalog.unnest(c.conkey) as k(attnum)
      join pg_catalog.pg_attribute a
        on a.attrelid = c.conrelid
       and a.attnum = k.attnum
    ) = array['empresa_id', 'nombre']
  limit 1;

  if v_existente is not null then
    raise notice 'La unicidad (nombre, empresa_id) ya existe (%): no se crea otra.', v_existente;
    return;
  end if;

  if pg_catalog.current_setting('server_version_num')::integer >= 150000 then
    execute 'alter table public.productos
               add constraint productos_nombre_empresa_unique
               unique nulls not distinct (nombre, empresa_id)';
    raise notice 'Restricción productos_nombre_empresa_unique creada (UNIQUE NULLS NOT DISTINCT).';
  else
    if pg_catalog.to_regclass('public.productos_nombre_empresa_unique') is null then
      execute 'create unique index productos_nombre_empresa_unique
                 on public.productos (nombre, empresa_id)
              where empresa_id is not null';
      raise notice 'Índice único parcial productos_nombre_empresa_unique creado (empresa_id informado).';
    end if;

    if pg_catalog.to_regclass('public.productos_nombre_sin_empresa_unique') is null then
      execute 'create unique index productos_nombre_sin_empresa_unique
                 on public.productos (nombre)
              where empresa_id is null';
      raise notice 'Índice único parcial productos_nombre_sin_empresa_unique creado (empresa_id NULL).';
    end if;
  end if;
end;
$$;

comment on column public.productos.nombre is
  'Nombre canónico: UPPERCASE, sin espacios externos, entre 1 y 120 caracteres. Único por empresa, también para productos inactivos y para los que no tienen empresa asignada.';

-- 4. Verificación final --------------------------------------------------------

-- 4.1 Objetos de unicidad de public.productos: debe aparecer la restricción
--     combinada (o los dos índices parciales) y ninguna unicidad global por nombre.
select
  'restriccion'::text as tipo,
  c.conname as objeto,
  pg_catalog.pg_get_constraintdef(c.oid) as definicion
from pg_catalog.pg_constraint c
where c.conrelid = 'public.productos'::regclass
  and c.contype = 'u'
union all
select
  'indice'::text,
  ic.relname,
  pg_catalog.pg_get_indexdef(i.indexrelid)
from pg_catalog.pg_index i
join pg_catalog.pg_class ic on ic.oid = i.indexrelid
where i.indrelid = 'public.productos'::regclass
  and i.indisunique
  and not i.indisprimary
  and not exists (
    select 1 from pg_catalog.pg_constraint c where c.conindid = i.indexrelid
  )
order by 1, 2;

-- 4.2 Comprobación bloqueante: si la regla nueva no quedó instalada o si la
--     unicidad global sigue activa, se aborta toda la transacción.
do $$
declare
  v_combinada boolean;
  v_globales integer;
begin
  select exists (
    select 1
    from pg_catalog.pg_constraint c
    where c.conrelid = 'public.productos'::regclass
      and c.contype = 'u'
      and (
        select pg_catalog.array_agg(a.attname::text order by a.attname)
        from pg_catalog.unnest(c.conkey) as k(attnum)
        join pg_catalog.pg_attribute a
          on a.attrelid = c.conrelid
         and a.attnum = k.attnum
      ) = array['empresa_id', 'nombre']
  ) into v_combinada;

  if not v_combinada then
    -- Estrategia alternativa (PostgreSQL anterior a 15).
    v_combinada :=
      pg_catalog.to_regclass('public.productos_nombre_empresa_unique') is not null
      and pg_catalog.to_regclass('public.productos_nombre_sin_empresa_unique') is not null;
  end if;

  select pg_catalog.count(*)
    into v_globales
  from pg_catalog.pg_constraint c
  where c.conrelid = 'public.productos'::regclass
    and c.contype = 'u'
    and (
      select pg_catalog.array_agg(a.attname::text order by a.attname)
      from pg_catalog.unnest(c.conkey) as k(attnum)
      join pg_catalog.pg_attribute a
        on a.attrelid = c.conrelid
       and a.attnum = k.attnum
    ) = array['nombre'];

  if not v_combinada then
    raise exception 'La unicidad (nombre, empresa_id) no quedó instalada en public.productos.';
  end if;

  if v_globales > 0 then
    raise exception 'Sigue existiendo una restricción UNIQUE global sobre public.productos.nombre.';
  end if;

  raise notice 'Verificado: unicidad (nombre, empresa_id) instalada y sin unicidad global sobre nombre.';
end;
$$;

-- 4.3 Los registros existentes se conservan sin cambios.
select pg_catalog.count(*) as productos_conservados from public.productos;

commit;


-- PRISMAR SUITE · Productos: unicidad del nombre por empresa
-- -----------------------------------------------------------------------------
-- Migración incremental sobre el módulo Productos (20261213000300):
--   * Retira la unicidad global de public.productos.nombre
--     (productos_nombre_unique).
--   * Crea la unicidad combinada (nombre, empresa_id) con NULLS NOT DISTINCT:
--     dos productos solo pueden repetir nombre si pertenecen a empresas
--     distintas; los productos sin empresa asignada (empresa_id NULL) comparten
--     el grupo «SIN EMPRESA ASIGNADA» y tampoco pueden repetir nombre entre sí.
--   * La unicidad incluye productos activos e inactivos: desactivar un producto
--     no libera la combinación de nombre y empresa.
--   * No elimina ni modifica registros: la restricción anterior era más
--     estricta, así que los datos existentes ya cumplen la nueva regla.
--   * Conserva la normalización UPPERCASE/BTRIM, el rango 1–120, las FK con
--     ON DELETE RESTRICT, los triggers, las políticas RLS, los privilegios, las
--     restricciones de variantes y las RPC transaccionales
--     (create_producto_with_variantes y update_producto_with_variantes), que no
--     validan el nombre y delegan la unicidad en PostgreSQL.
-- Mantener alineada con supabase/schema/05_productos.sql.
-- Requiere: PostgreSQL 15 o superior (UNIQUE NULLS NOT DISTINCT).

begin;

-- 1. Retirar la unicidad global anterior sobre el nombre del producto.

alter table public.productos
  drop constraint if exists productos_nombre_unique;

-- Respaldo por si la base conservara el índice sin su restricción.
drop index if exists public.productos_nombre_unique;

-- 2. Nueva unicidad combinada (nombre, empresa_id).

alter table public.productos
  add constraint productos_nombre_empresa_unique
  unique nulls not distinct (nombre, empresa_id);

comment on column public.productos.nombre is
  'Nombre canónico: UPPERCASE, sin espacios externos, entre 1 y 120 caracteres. Único por empresa, también para productos inactivos y para los que no tienen empresa asignada.';

commit;

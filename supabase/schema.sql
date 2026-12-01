-- =====================================================================
-- Calendario TI · estructura de la base de datos en Supabase
-- Ejecutar UNA vez en: Supabase → SQL Editor → New query → pegar → Run
-- (se puede volver a ejecutar sin romper nada)
-- =====================================================================

-- Quién puede usar el calendario: usuarios con sesión iniciada cuyo
-- correo termine en el dominio de la empresa.
-- Si alguien del equipo usa otro dominio, agrégalo con "or ... like ...".
create or replace function public.es_equipo()
returns boolean
language sql stable
as $$
  select coalesce(lower(auth.jwt() ->> 'email') like '%@malpo.cl', false)
$$;

-- Tareas: una fila por tarea; el contenido completo va en "data".
create table if not exists public.tareas (
  id          text primary key,
  data        jsonb not null,
  updated_at  timestamptz not null default now(),
  updated_by  uuid default auth.uid()
);

-- Configuración compartida (tipos, colores, equipo, plantillas): una sola fila.
create table if not exists public.config (
  id          int primary key default 1 check (id = 1),
  data        jsonb not null,
  updated_at  timestamptz not null default now()
);

-- Numeración de las claves (TI-1, TI-2, …) sin repetidos entre usuarios.
create sequence if not exists public.tarea_seq;

create or replace function public.nueva_clave()
returns bigint
language plpgsql security definer set search_path = public
as $$
begin
  if not public.es_equipo() then raise exception 'sin acceso'; end if;
  return nextval('public.tarea_seq');
end $$;

create or replace function public.fijar_secuencia(n bigint)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  if not public.es_equipo() then raise exception 'sin acceso'; end if;
  perform setval('public.tarea_seq', greatest(n, 1), n > 0);
end $$;

revoke all on function public.nueva_clave() from public, anon;
revoke all on function public.fijar_secuencia(bigint) from public, anon;
grant execute on function public.nueva_clave() to authenticated;
grant execute on function public.fijar_secuencia(bigint) to authenticated;

-- Seguridad por filas: solo el equipo lee y escribe.
alter table public.tareas enable row level security;
alter table public.config enable row level security;

revoke all on public.tareas, public.config from anon;
grant select, insert, update, delete on public.tareas, public.config to authenticated;

drop policy if exists "equipo_tareas" on public.tareas;
create policy "equipo_tareas" on public.tareas
  for all to authenticated
  using (public.es_equipo()) with check (public.es_equipo());

drop policy if exists "equipo_config" on public.config;
create policy "equipo_config" on public.config
  for all to authenticated
  using (public.es_equipo()) with check (public.es_equipo());

-- Cambios en tiempo real para todos los que tengan el calendario abierto.
do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and tablename = 'tareas') then
    alter publication supabase_realtime add table public.tareas;
  end if;
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime' and tablename = 'config') then
    alter publication supabase_realtime add table public.config;
  end if;
end $$;

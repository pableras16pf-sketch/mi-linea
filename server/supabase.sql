-- Servidor de avisos compartidos de Mi Línea (Supabase / PostgreSQL 15+).
--
-- Cómo instalarlo: en el panel de Supabase, "SQL Editor" -> "New query",
-- pegar este fichero entero y pulsar "Run". Se puede volver a ejecutar sin
-- perder datos (sólo recrea las funciones).
--
-- Seguridad:
-- - La app sólo usa la clave pública ("anon"). Con ella NO se pueden leer ni
--   escribir las tablas: sólo llamar a las funciones de abajo.
-- - Cada grupo tiene un código secreto. Sin el código no se ve nada del grupo.
--   En la base sólo se guarda su huella (sha256), no el código.
-- - Cada aviso tiene una clave que sólo conoce el móvil que lo creó: sólo él
--   puede cambiar el texto o borrarlo. Cualquiera del grupo puede cambiar el
--   estado (pendiente / ya avisado / resuelto).
-- - Límites de tamaño y de cantidad para frenar abusos.

create table if not exists public.grupos (
  id          bigint generated always as identity primary key,
  codigo_hash text not null unique,
  nombre      text not null check (char_length(nombre) between 1 and 80),
  creado      timestamptz not null default now()
);

create table if not exists public.avisos (
  id            text primary key check (char_length(id) between 6 and 64),
  grupo_id      bigint not null references public.grupos(id) on delete cascade,
  token_hash    text not null,
  linea         text not null check (char_length(linea) between 1 and 16),
  parada        text check (char_length(parada) <= 64),
  parada_nombre text check (char_length(parada_nombre) <= 120),
  tipo          text not null check (tipo in ('parada','horario','recorrido','festivo','app','otro')),
  texto         text not null check (char_length(texto) <= 1000),
  estado        text not null default 'pendiente' check (estado in ('pendiente','avisado','resuelto')),
  autor         text not null default '' check (char_length(autor) <= 40),
  creado        timestamptz not null,
  actualizado   timestamptz not null default clock_timestamp(),
  borrado       boolean not null default false
);
create index if not exists avisos_grupo_actualizado on public.avisos (grupo_id, actualizado);

alter table public.grupos enable row level security;
alter table public.avisos enable row level security;
-- Sin políticas: nadie entra a las tablas con la clave pública.
revoke all on public.grupos, public.avisos from public;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke all on public.grupos, public.avisos from anon';
  end if;
  if exists (select 1 from pg_roles where rolname = 'authenticated') then
    execute 'revoke all on public.grupos, public.avisos from authenticated';
  end if;
end $$;

create or replace function public._huella(t text) returns text
language sql immutable as $$
  select encode(sha256(convert_to(upper(btrim(coalesce(t, ''))), 'UTF8')), 'hex')
$$;

create or replace function public._grupo(p_codigo text) returns bigint
language plpgsql stable security definer set search_path = public as $$
declare g bigint;
begin
  select id into g from grupos where codigo_hash = _huella(p_codigo);
  if g is null then
    raise exception 'Código de grupo no válido' using errcode = 'P0002';
  end if;
  return g;
end $$;

-- Crea un grupo y devuelve su código (p. ej. "ML-3F9A-C21B-7E04").
create or replace function public.crear_grupo(p_nombre text) returns text
language plpgsql volatile security definer set search_path = public as $$
declare c text;
begin
  if (select count(*) from grupos where creado > now() - interval '1 hour') >= 30 then
    raise exception 'Se han creado demasiados grupos en la última hora; prueba más tarde';
  end if;
  c := upper(replace(gen_random_uuid()::text, '-', ''));
  c := 'ML-' || substr(c, 1, 4) || '-' || substr(c, 5, 4) || '-' || substr(c, 9, 4);
  insert into grupos (codigo_hash, nombre) values (_huella(c), btrim(p_nombre));
  return c;
end $$;

-- Nombre del grupo (para comprobar un código antes de unirse).
create or replace function public.grupo_nombre(p_codigo text) returns text
language sql stable security definer set search_path = public as $$
  select nombre from grupos where id = _grupo(p_codigo)
$$;

-- Crea o cambia un aviso propio. Devuelve la hora del servidor.
create or replace function public.enviar_aviso(
  p_codigo text, p_id text, p_token text, p_linea text, p_parada text,
  p_parada_nombre text, p_tipo text, p_texto text, p_estado text,
  p_autor text, p_creado timestamptz
) returns timestamptz
language plpgsql volatile security definer set search_path = public as $$
declare g bigint := _grupo(p_codigo);
        a avisos%rowtype;
        t timestamptz := clock_timestamp();
begin
  if char_length(coalesce(p_token, '')) < 16 then
    raise exception 'Clave del aviso no válida';
  end if;
  select * into a from avisos where id = p_id;
  if not found then
    if (select count(*) from avisos where grupo_id = g and creado > now() - interval '1 day') >= 300 then
      raise exception 'El grupo ha enviado demasiados avisos hoy';
    end if;
    insert into avisos (id, grupo_id, token_hash, linea, parada, parada_nombre, tipo, texto,
                        estado, autor, creado, actualizado)
    values (p_id, g, _huella(p_token), p_linea, p_parada, p_parada_nombre, p_tipo,
            coalesce(p_texto, ''), coalesce(p_estado, 'pendiente'), coalesce(p_autor, ''),
            least(coalesce(p_creado, t), t), t);
  else
    if a.grupo_id <> g or a.token_hash <> _huella(p_token) then
      raise exception 'Sólo quien creó el aviso puede cambiarlo' using errcode = '42501';
    end if;
    update avisos set linea = p_linea, parada = p_parada, parada_nombre = p_parada_nombre,
           tipo = p_tipo, texto = coalesce(p_texto, ''), estado = coalesce(p_estado, estado),
           autor = coalesce(p_autor, autor), borrado = false, actualizado = t
     where id = p_id;
  end if;
  return t;
end $$;

-- Cualquiera del grupo puede cambiar el estado.
create or replace function public.cambiar_estado(p_codigo text, p_id text, p_estado text)
returns timestamptz
language plpgsql volatile security definer set search_path = public as $$
declare t timestamptz := clock_timestamp();
begin
  update avisos set estado = p_estado, actualizado = t
   where id = p_id and grupo_id = _grupo(p_codigo) and not borrado;
  if not found then raise exception 'El aviso ya no existe'; end if;
  return t;
end $$;

-- Borra un aviso propio (queda una marca para que los demás móviles lo quiten).
create or replace function public.borrar_aviso(p_codigo text, p_id text, p_token text)
returns timestamptz
language plpgsql volatile security definer set search_path = public as $$
declare t timestamptz := clock_timestamp();
begin
  update avisos set borrado = true, texto = '', parada_nombre = null, actualizado = t
   where id = p_id and grupo_id = _grupo(p_codigo) and token_hash = _huella(p_token);
  if not found then raise exception 'Sólo quien creó el aviso puede borrarlo' using errcode = '42501'; end if;
  return t;
end $$;

-- Avisos del grupo cambiados después de p_desde (null = los de los últimos 180 días).
create or replace function public.leer_avisos(p_codigo text, p_desde timestamptz)
returns table (id text, linea text, parada text, parada_nombre text, tipo text, texto text,
               estado text, autor text, creado timestamptz, actualizado timestamptz, borrado boolean)
language sql stable security definer set search_path = public as $$
  select a.id, a.linea, a.parada, a.parada_nombre, a.tipo, a.texto, a.estado, a.autor,
         a.creado, a.actualizado, a.borrado
    from avisos a
   where a.grupo_id = _grupo(p_codigo)
     and a.actualizado > coalesce(p_desde, now() - interval '180 days')
   order by a.actualizado
   limit 1000
$$;

-- Sólo estas funciones son públicas.
revoke execute on all functions in schema public from public;
do $$
declare r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if exists (select 1 from pg_roles where rolname = r) then
      execute format('revoke execute on all functions in schema public from %I', r);
      execute format('grant usage on schema public to %I', r);
      execute format('grant execute on function public.crear_grupo(text), public.grupo_nombre(text), '
        'public.enviar_aviso(text,text,text,text,text,text,text,text,text,text,timestamptz), '
        'public.cambiar_estado(text,text,text), public.borrar_aviso(text,text,text), '
        'public.leer_avisos(text,timestamptz) to %I', r);
    end if;
  end loop;
end $$;

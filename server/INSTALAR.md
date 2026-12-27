# Servidor de avisos compartidos: cómo ponerlo en marcha

Los avisos de error se comparten con un proyecto gratuito de **Supabase** (base de datos
PostgreSQL en la nube). No hace falta montar ni mantener ningún ordenador.

Lo tiene que crear una persona (con su correo) y es quien queda como responsable.
Unos 10 minutos.

## 1. Crear el proyecto

1. Entra en https://supabase.com y crea una cuenta (botón *Start your project*).
2. *New project*:
   - **Name:** `mi-linea-avisos`
   - **Database password:** pulsa *Generate* y guárdala en un sitio seguro (no la necesita
     la app; sólo sirve para administrar la base).
   - **Region:** la más cercana (Europa, p. ej. *West EU (Paris)* o *Central EU (Frankfurt)*).
   - Plan **Free**.
3. Espera a que termine de crearse (1–2 minutos).

## 2. Instalar las tablas y funciones

1. En el menú de la izquierda: **SQL Editor** → **New query**.
2. Abre el fichero [`supabase.sql`](supabase.sql) de esta carpeta, copia **todo** y pégalo.
3. Pulsa **Run**. Debe decir *Success. No rows returned*.

## 3. Pasar los datos de conexión

En **Project Settings** (rueda dentada) → **API** (o **Data API** / **API Keys**):

- **Project URL**: algo como `https://abcdefghijkl.supabase.co`
- **Clave pública**: la que se llama `anon` / `public`, o la nueva *publishable*
  (`sb_publishable_...`).

Esas dos cosas son las que van dentro de la app (`assets/config/servidor.json`).
La clave pública está pensada para ir en la app: con ella sólo se pueden usar las
funciones de avisos, no leer las tablas.

**Nunca** pases la clave `service_role` / *secret* ni la contraseña de la base de datos:
esas dan acceso total.

## Qué hay que saber

- **Pausa por inactividad:** en el plan gratuito, si el proyecto pasa una semana sin uso,
  Supabase lo pausa y manda un correo antes. Se reactiva a mano desde el panel
  (*Restore project*). Con conductores usándolo a diario no debería pasar.
- **Límites gratuitos** (según Supabase, compruébalos en https://supabase.com/pricing):
  0,5 GB de base de datos; un aviso ocupa menos de 1 KB.
- **Borrar avisos o grupos a mano:** *Table Editor* → tablas `avisos` y `grupos`.
- **Grupos:** cada grupo tiene un código (`ML-XXXX-XXXX-XXXX`). Quien lo tenga puede leer
  y escribir avisos de ese grupo. Si un código se filtra, crea otro grupo y que los
  compañeros se cambien; el antiguo se puede borrar en la tabla `grupos`.
- **Datos:** sólo se guarda lo que escriben los conductores (tipo, texto, línea, parada,
  estado y el nombre que cada uno elija). No se guardan correos, teléfonos ni ubicaciones.

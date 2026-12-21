-- Controle de Alimentação Parex: banco online.
-- As tabelas ficam fechadas (RLS sem políticas); o site só acessa pelas funções alim_* abaixo.

create table public.alim_tickets (
  numero text primary key check (numero ~ '^\d{8}$'),
  nome text not null default '' check (length(nome) <= 80),
  tipo text not null check (length(tipo) <= 30),
  cafe int not null default 0 check (cafe between 0 and 30),
  almoco int not null default 0 check (almoco between 0 and 30),
  janta int not null default 0 check (janta between 0 and 30),
  ilimitado boolean not null default false,
  criado bigint not null,
  tipo_nome text, tipo_cor text, tipo_refs jsonb,
  apagado_em timestamptz,
  bloqueado_em timestamptz
);
create table public.alim_minutas (
  id text primary key check (id ~ '^m_[a-z0-9]{3,20}$'),
  dados jsonb not null,
  criado timestamptz not null default now(),
  apagado_em timestamptz
);
create table public.alim_registros (
  id text primary key check (length(id) between 1 and 60),
  numero text not null, nome text not null default '', tipo text not null default '',
  ref text not null check (ref in ('cafe','almoco','janta')),
  ts timestamptz not null,
  dia date not null,
  vigia text not null default '' check (length(vigia) <= 60),
  disp text not null default '' check (length(disp) <= 20),
  sem_internet boolean not null default false,
  recebido timestamptz not null default now(),
  desmarcado_em timestamptz
);
create index alim_registros_numero on public.alim_registros (numero, ref, dia);
create index alim_registros_dia on public.alim_registros (dia);
create table public.alim_config (
  id int primary key default 1 check (id = 1),
  senha_hash text not null,
  trocar boolean not null default true,
  falhas int not null default 0,
  bloqueado_ate timestamptz,
  versao bigint not null default 1
);
create table public.alim_sessoes (
  token_hash text primary key,
  expira timestamptz not null
);

alter table public.alim_tickets enable row level security;
alter table public.alim_minutas enable row level security;
alter table public.alim_registros enable row level security;
alter table public.alim_config enable row level security;
alter table public.alim_sessoes enable row level security;
revoke all on public.alim_tickets, public.alim_minutas, public.alim_registros, public.alim_config, public.alim_sessoes from public, anon, authenticated;

-- ---------- uso interno ----------
create function public.alim_i_hoje() returns date language sql stable set search_path = '' as
$$ select (now() at time zone 'America/Sao_Paulo')::date $$;

create function public.alim_i_mudou() returns trigger language plpgsql security definer set search_path = '' as $$
begin update public.alim_config set versao = versao + 1 where id = 1; return null; end $$;
create trigger alim_mudou after insert or update or delete on public.alim_tickets for each statement execute function public.alim_i_mudou();
create trigger alim_mudou after insert or update or delete on public.alim_minutas for each statement execute function public.alim_i_mudou();
create trigger alim_mudou after insert or update or delete on public.alim_registros for each statement execute function public.alim_i_mudou();

-- O uso é sempre contado pelos registros: por dia no ilimitado, no total nos demais.
create function public.alim_i_ticket(t public.alim_tickets) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'numero', t.numero, 'nome', t.nome, 'tipo', t.tipo, 'cafe', t.cafe, 'almoco', t.almoco, 'janta', t.janta,
    'ilimitado', t.ilimitado, 'bloqueado', t.bloqueado_em is not null, 'criado', t.criado, 'diaUso', case when t.ilimitado then public.alim_i_hoje()::text else '' end,
    'tipoNome', t.tipo_nome, 'tipoCor', t.tipo_cor, 'tipoRefs', t.tipo_refs,
    'apagadoEm', (extract(epoch from t.apagado_em) * 1000)::bigint,
    'usado', (select jsonb_build_object('cafe', count(*) filter (where r.ref = 'cafe'),
                'almoco', count(*) filter (where r.ref = 'almoco'), 'janta', count(*) filter (where r.ref = 'janta'))
              from public.alim_registros r
              where r.numero = t.numero and r.desmarcado_em is null and (not t.ilimitado or r.dia = public.alim_i_hoje()))))
$$;
create function public.alim_i_reg(r public.alim_registros) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', r.id, 'numero', r.numero, 'nome', r.nome, 'tipo', r.tipo, 'ref', r.ref,
    'ts', (extract(epoch from r.ts) * 1000)::bigint, 'dia', r.dia, 'vigia', r.vigia, 'semInternet', r.sem_internet,
    'desmarcadoEm', (extract(epoch from r.desmarcado_em) * 1000)::bigint)
$$;
create function public.alim_i_exigir(p_token text) returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.alim_sessoes s, public.alim_config c
                 where s.token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex')
                   and s.expira > now() and not c.trocar) then
    raise exception 'sessao' using errcode = 'P0001';
  end if;
end $$;

-- ---------- vigia ----------
create function public.alim_buscar(p_numero text) returns jsonb language sql stable security definer set search_path = '' as $$
  select public.alim_i_ticket(t) from public.alim_tickets t where t.numero = p_numero and t.apagado_em is null
$$;

create function public.alim_registrar(p_id text, p_numero text, p_ref text, p_vigia text, p_disp text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare t public.alim_tickets; r public.alim_registros; j jsonb;
begin
  if p_ref not in ('cafe','almoco','janta') or coalesce(p_id, '') !~ '^[\w.-]{1,60}$' then
    return jsonb_build_object('ok', false, 'motivo', 'invalido');
  end if;
  -- trava o ticket: dois celulares ao mesmo tempo não passam do limite
  select * into t from public.alim_tickets where numero = p_numero and apagado_em is null for update;
  if not found then return jsonb_build_object('ok', false, 'motivo', 'inexistente'); end if;
  select * into r from public.alim_registros where id = p_id;
  if not found then
    if t.bloqueado_em is not null then
      return jsonb_build_object('ok', false, 'motivo', 'bloqueado', 'ticket', public.alim_i_ticket(t));
    end if;
    -- Noturno não recebe aos domingos
    if t.tipo = 'noturno' and extract(dow from public.alim_i_hoje()) = 0 then
      return jsonb_build_object('ok', false, 'motivo', 'domingo');
    end if;
    j := public.alim_i_ticket(t);
    if (j->'usado'->>p_ref)::int >= (j->>p_ref)::int then
      return jsonb_build_object('ok', false, 'motivo', 'esgotado', 'ticket', j);
    end if;
    insert into public.alim_registros (id, numero, nome, tipo, ref, ts, dia, vigia, disp)
    values (p_id, t.numero, t.nome, t.tipo, p_ref, now(), public.alim_i_hoje(), left(coalesce(p_vigia, ''), 60), left(coalesce(p_disp, ''), 20))
    returning * into r;
  end if;
  return jsonb_build_object('ok', true, 'ticket', public.alim_i_ticket(t), 'registro', public.alim_i_reg(r));
end $$;

-- Refeições já entregues sem internet (ou antes desta versão): entram sempre, mesmo acima do limite; o ADM vê o alerta.
create function public.alim_sincronizar(p_regs jsonb, p_vigia text, p_disp text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare x jsonb; t public.alim_tickets; v_ts timestamptz; aceitos text[] := '{}'; desconhecidos text[] := '{}'; recusados text[] := '{}';
begin
  if jsonb_typeof(p_regs) <> 'array' or jsonb_array_length(p_regs) > 200 then raise exception 'lote'; end if;
  for x in select * from jsonb_array_elements(p_regs) loop
    if coalesce(x->>'id', '') !~ '^[\w.-]{1,60}$' or coalesce(x->>'ref', '') not in ('cafe','almoco','janta')
       or coalesce(x->>'ts', '') !~ '^\d{12,14}$' then
      recusados := recusados || coalesce(x->>'id', ''); continue;
    end if;
    v_ts := least(to_timestamp((x->>'ts')::bigint / 1000.0), now());
    if v_ts < now() - interval '180 days' then recusados := recusados || (x->>'id'); continue; end if;
    select * into t from public.alim_tickets where numero = x->>'numero';
    if not found then desconhecidos := desconhecidos || (x->>'id'); continue; end if;
    insert into public.alim_registros (id, numero, nome, tipo, ref, ts, dia, vigia, disp, sem_internet)
    values (x->>'id', t.numero, t.nome, t.tipo, x->>'ref', v_ts, (v_ts at time zone 'America/Sao_Paulo')::date,
            left(coalesce(nullif(x->>'vigia', ''), p_vigia, ''), 60), left(coalesce(p_disp, ''), 20), true)
    on conflict (id) do nothing;
    aceitos := aceitos || (x->>'id');
  end loop;
  return jsonb_build_object('aceitos', to_jsonb(aceitos), 'desconhecidos', to_jsonb(desconhecidos), 'recusados', to_jsonb(recusados));
end $$;

-- Registro feito por engano: só o aparelho que registrou desmarca, e só no mesmo dia. O registro fica guardado para o ADM.
create function public.alim_desmarcar(p_id text, p_disp text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.alim_registros; t public.alim_tickets;
begin
  select * into r from public.alim_registros where id = p_id and disp = p_disp and p_disp <> '' for update;
  if not found then return jsonb_build_object('ok', false, 'motivo', 'inexistente'); end if;
  if r.desmarcado_em is null then
    if r.dia <> public.alim_i_hoje() then return jsonb_build_object('ok', false, 'motivo', 'outro_dia'); end if;
    update public.alim_registros set desmarcado_em = now() where id = p_id;
  end if;
  select * into t from public.alim_tickets where numero = r.numero;
  return jsonb_build_object('ok', true, 'ticket', case when t.numero is not null then public.alim_i_ticket(t) end);
end $$;

-- ---------- ADM ----------
create function public.alim_adm_entrar(p_senha text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.alim_config; tk text;
begin
  select * into c from public.alim_config where id = 1 for update;
  if c.bloqueado_ate > now() then return jsonb_build_object('ok', false, 'motivo', 'bloqueado'); end if;
  if c.senha_hash <> extensions.crypt(coalesce(p_senha, ''), c.senha_hash) then
    update public.alim_config set falhas = case when falhas >= 9 then 0 else falhas + 1 end,
      bloqueado_ate = case when falhas >= 9 then now() + interval '10 minutes' end where id = 1;
    return jsonb_build_object('ok', false, 'motivo', 'senha');
  end if;
  update public.alim_config set falhas = 0, bloqueado_ate = null where id = 1;
  delete from public.alim_sessoes where expira < now();
  tk := encode(extensions.gen_random_bytes(24), 'hex');
  insert into public.alim_sessoes values (encode(extensions.digest(tk, 'sha256'), 'hex'), now() + interval '12 hours');
  return jsonb_build_object('ok', true, 'token', tk, 'trocar', c.trocar);
end $$;

create function public.alim_adm_trocar_senha(p_token text, p_atual text, p_nova text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.alim_config; h text := encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex');
begin
  if not exists (select 1 from public.alim_sessoes where token_hash = h and expira > now()) then raise exception 'sessao'; end if;
  select * into c from public.alim_config where id = 1 for update;
  if c.senha_hash <> extensions.crypt(coalesce(p_atual, ''), c.senha_hash) then return jsonb_build_object('ok', false, 'motivo', 'senha'); end if;
  if length(coalesce(p_nova, '')) < 6 or p_nova = p_atual then return jsonb_build_object('ok', false, 'motivo', 'fraca'); end if;
  update public.alim_config set senha_hash = extensions.crypt(p_nova, extensions.gen_salt('bf', 8)), trocar = false where id = 1;
  delete from public.alim_sessoes where token_hash <> h;
  return jsonb_build_object('ok', true);
end $$;

create function public.alim_adm_sair(p_token text) returns void language sql security definer set search_path = '' as
$$ delete from public.alim_sessoes where token_hash = encode(extensions.digest(coalesce(p_token, ''), 'sha256'), 'hex') $$;

create function public.alim_adm_dados(p_token text, p_dia date, p_versao bigint) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v text;
begin
  perform public.alim_i_exigir(p_token);
  select versao into v from public.alim_config where id = 1;
  if v::bigint = p_versao then return jsonb_build_object('igual', true); end if;
  return jsonb_build_object('versao', v::bigint,
    'tickets', coalesce((select jsonb_agg(public.alim_i_ticket(t)) from public.alim_tickets t where t.apagado_em is null), '[]'),
    'lixeira', coalesce((select jsonb_agg(public.alim_i_ticket(t) order by t.apagado_em desc) from
        (select * from public.alim_tickets where apagado_em is not null order by apagado_em desc limit 2000) t), '[]'),
    'minutas', coalesce((select jsonb_agg(m.dados order by m.criado, m.id) from public.alim_minutas m where m.apagado_em is null), '[]'),
    'registros', coalesce((select jsonb_agg(public.alim_i_reg(r) order by r.ts) from public.alim_registros r where r.dia = p_dia and r.desmarcado_em is null), '[]'),
    'desmarcados', coalesce((select jsonb_agg(public.alim_i_reg(r) order by r.ts) from public.alim_registros r where r.dia = p_dia and r.desmarcado_em is not null), '[]'));
end $$;

-- p_novos = true: só cria os que ainda não existem (nem mexe nos apagados). Devolve os números gravados.
create function public.alim_adm_salvar(p_token text, p_tickets jsonb, p_novos boolean) returns jsonb language plpgsql security definer set search_path = '' as $$
declare nums jsonb;
begin
  perform public.alim_i_exigir(p_token);
  with e as (
    select x->>'numero' numero, left(coalesce(x->>'nome', ''), 80) nome, x->>'tipo' tipo,
      coalesce((x->>'cafe')::int, 0) cafe, coalesce((x->>'almoco')::int, 0) almoco, coalesce((x->>'janta')::int, 0) janta,
      coalesce((x->>'ilimitado')::boolean, false) ilimitado, coalesce((x->>'criado')::bigint, 0) criado,
      left(x->>'tipoNome', 30) tn, left(x->>'tipoCor', 7) tc, x->'tipoRefs' tr
    from jsonb_array_elements(p_tickets) x
  ), g as (
    insert into public.alim_tickets as t (numero, nome, tipo, cafe, almoco, janta, ilimitado, criado, tipo_nome, tipo_cor, tipo_refs)
    select * from e
    on conflict (numero) do update set nome = excluded.nome, tipo = excluded.tipo, cafe = excluded.cafe, almoco = excluded.almoco,
      janta = excluded.janta, ilimitado = excluded.ilimitado, tipo_nome = excluded.tipo_nome, tipo_cor = excluded.tipo_cor,
      tipo_refs = excluded.tipo_refs, apagado_em = null
    where not p_novos
    returning t.numero
  ) select coalesce(jsonb_agg(numero), '[]') into nums from g;
  return nums;
end $$;

create function public.alim_adm_apagar(p_token text, p_numeros text[]) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  update public.alim_tickets set apagado_em = now() where numero = any(p_numeros) and apagado_em is null;
end $$;

-- Ticket bloqueado continua na lista, mas o vigia não consegue registrar.
create function public.alim_adm_bloquear(p_token text, p_numeros text[], p_bloquear boolean) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  update public.alim_tickets set bloqueado_em = case when p_bloquear then now() end
  where numero = any(p_numeros) and apagado_em is null and (bloqueado_em is not null) <> p_bloquear;
end $$;

create function public.alim_adm_minuta(p_token text, p_dados jsonb, p_apagar boolean, p_nova boolean) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  if length(p_dados::text) > 2000 then raise exception 'minuta'; end if;
  insert into public.alim_minutas as m (id, dados, apagado_em) values (p_dados->>'id', p_dados, case when p_apagar then now() end)
  on conflict (id) do update set dados = excluded.dados, apagado_em = excluded.apagado_em where not p_nova;
end $$;

-- ---------- permissões: só as funções do site ficam públicas ----------
do $$ declare f record; begin
  for f in select p.oid::regprocedure as s, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'alim\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.s);
    if f.proname not like 'alim\_i\_%' then execute format('grant execute on function %s to anon', f.s); end if;
  end loop;
end $$;
-- App offline: o celular do vigia baixa a lista de tickets com o código do posto.
alter table public.alim_config add column if not exists codigo_posto text;
update public.alim_config set codigo_posto = upper(substr(translate(encode(extensions.gen_random_bytes(12), 'base64'), '+/=01OIl', ''), 1, 8)) where codigo_posto is null;

-- Uso visto pelo vigia: sem os registros deste aparelho (ele soma os seus)
create or replace function public.alim_i_ticket_vigia(t public.alim_tickets, p_disp text) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
    'numero', t.numero, 'nome', t.nome, 'tipo', t.tipo, 'cafe', t.cafe, 'almoco', t.almoco, 'janta', t.janta,
    'ilimitado', t.ilimitado, 'bloqueado', t.bloqueado_em is not null, 'criado', t.criado,
    'diaUso', case when t.ilimitado then public.alim_i_hoje()::text else '' end,
    'tipoNome', t.tipo_nome, 'tipoCor', t.tipo_cor, 'tipoRefs', t.tipo_refs,
    'usado', (select jsonb_build_object('cafe', count(*) filter (where r.ref = 'cafe'),
                'almoco', count(*) filter (where r.ref = 'almoco'), 'janta', count(*) filter (where r.ref = 'janta'))
              from public.alim_registros r
              where r.numero = t.numero and r.desmarcado_em is null and r.disp <> coalesce(p_disp, '')
                and (not t.ilimitado or r.dia = public.alim_i_hoje()))))
$$;

create or replace function public.alim_vigia_lista(p_codigo text, p_disp text) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.alim_config where codigo_posto = upper(replace(coalesce(p_codigo, ''), ' ', ''))) then
    return jsonb_build_object('ok', false, 'motivo', 'codigo');
  end if;
  return jsonb_build_object('ok', true, 'agora', (extract(epoch from now()) * 1000)::bigint,
    'tickets', coalesce((select jsonb_agg(public.alim_i_ticket_vigia(t, p_disp)) from public.alim_tickets t where t.apagado_em is null), '[]'));
end $$;

create or replace function public.alim_adm_codigo(p_token text, p_novo boolean) returns text language plpgsql security definer set search_path = '' as $$
declare c text;
begin
  perform public.alim_i_exigir(p_token);
  if p_novo then
    update public.alim_config set codigo_posto = upper(substr(translate(encode(extensions.gen_random_bytes(12), 'base64'), '+/=01OIl', ''), 1, 8)) where id = 1;
  end if;
  select codigo_posto into c from public.alim_config where id = 1;
  return c;
end $$;

revoke all on function public.alim_i_ticket_vigia(public.alim_tickets, text) from public, anon, authenticated;
revoke all on function public.alim_vigia_lista(text, text), public.alim_adm_codigo(text, boolean) from public, anon, authenticated;
grant execute on function public.alim_vigia_lista(text, text), public.alim_adm_codigo(text, boolean) to anon;

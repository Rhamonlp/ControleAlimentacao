-- Rode UMA vez no Supabase (SQL Editor), depois do banco.sql.
create table public.alim_colaboradores (
  id bigint generated always as identity primary key,
  nome text not null check (length(nome) between 1 and 80),
  alojamento text not null check (length(alojamento) between 1 and 80),
  quarto text not null default '' check (length(quarto) <= 20),
  numero text,
  apagado_em timestamptz
);
create unique index alim_colab_unico on public.alim_colaboradores (lower(nome), lower(alojamento)) where apagado_em is null;
alter table public.alim_colaboradores enable row level security;
revoke all on public.alim_colaboradores from public, anon, authenticated;
create trigger alim_mudou after insert or update or delete on public.alim_colaboradores for each statement execute function public.alim_i_mudou();

create function public.alim_adm_colabs(p_token text) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  return jsonb_build_object(
    'colabs', coalesce((select jsonb_agg(to_jsonb(c) order by c.alojamento, c.quarto, c.nome) from public.alim_colaboradores c where c.apagado_em is null), '[]'),
    'hoje', coalesce((select jsonb_agg(public.alim_i_reg(r) order by r.ts) from public.alim_registros r where r.dia = public.alim_i_hoje() and r.desmarcado_em is null), '[]'));
end $$;

create function public.alim_adm_colab_salvar(p_token text, p_lista jsonb) returns void language plpgsql security definer set search_path = '' as $$
declare x jsonb;
begin
  perform public.alim_i_exigir(p_token);
  for x in select * from jsonb_array_elements(p_lista) loop
    insert into public.alim_colaboradores as c (nome, alojamento, quarto, numero)
    values (x->>'nome', x->>'alojamento', coalesce(x->>'quarto', ''), x->>'numero')
    on conflict (lower(nome), lower(alojamento)) where apagado_em is null
    do update set quarto = case when excluded.quarto = '' then c.quarto else excluded.quarto end,
                  numero = coalesce(excluded.numero, c.numero);
  end loop;
end $$;

create function public.alim_adm_colab_apagar(p_token text, p_id bigint) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  update public.alim_colaboradores set apagado_em = now() where id = p_id;
end $$;

-- O ADM pode tirar uma refeição de hoje, mesmo registrada pelo vigia (fica guardada como desmarcada).
create function public.alim_adm_desmarcar(p_token text, p_id text) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  update public.alim_registros set desmarcado_em = now() where id = p_id and desmarcado_em is null;
end $$;

revoke all on function public.alim_adm_colabs(text), public.alim_adm_colab_salvar(text, jsonb), public.alim_adm_colab_apagar(text, bigint), public.alim_adm_desmarcar(text, text) from public, anon, authenticated;
grant execute on function public.alim_adm_colabs(text), public.alim_adm_colab_salvar(text, jsonb), public.alim_adm_colab_apagar(text, bigint), public.alim_adm_desmarcar(text, text) to anon;

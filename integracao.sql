-- Rode UMA vez no Supabase, depois de alojamento.sql e fotos.sql.
alter table public.alim_colaboradores add column chapa text not null default '', add column funcao text not null default '', add column cartao boolean;

create function public.alim_adm_sincronizar(p_token text, p_lista jsonb) returns jsonb language plpgsql security definer set search_path = '' as $$
declare x jsonb; v_id bigint; fora text[] := '{}';
begin
  perform public.alim_i_exigir(p_token);
  for x in select * from jsonb_array_elements(p_lista) loop
    v_id := null;
    select id into v_id from public.alim_colaboradores where apagado_em is null and chapa = x->>'chapa' and chapa <> '' limit 1;
    if v_id is null then
      select id into v_id from public.alim_colaboradores where apagado_em is null and lower(nome) = lower(x->>'nome')
        and (chapa = '' or chapa like 'S/C%') limit 1;
    end if;
    begin
      if v_id is null then
        insert into public.alim_colaboradores (nome, alojamento, quarto, numero, chapa, funcao, cartao, foto)
        values (x->>'nome', x->>'alojamento', x->>'quarto', x->>'numero', x->>'chapa', x->>'funcao', (x->>'cartao')::boolean, x->>'foto');
      else
        update public.alim_colaboradores set nome = x->>'nome', alojamento = x->>'alojamento', quarto = x->>'quarto', chapa = x->>'chapa',
          funcao = x->>'funcao', cartao = (x->>'cartao')::boolean, numero = coalesce(x->>'numero', numero), foto = coalesce(x->>'foto', foto)
        where id = v_id;
      end if;
    exception when unique_violation then fora := fora || (x->>'nome');
    end;
  end loop;
  return to_jsonb(fora);
end $$;

-- Quem não está mais no arquivo fica marcado como SAIU (nada é apagado).
create function public.alim_adm_saidas(p_token text, p_alojamento text, p_chapas text[]) returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  perform public.alim_i_exigir(p_token);
  update public.alim_colaboradores set quarto = 'SAIU'
  where apagado_em is null and alojamento = p_alojamento and chapa <> '' and quarto <> 'SAIU' and chapa <> all(p_chapas);
  get diagnostics n = row_count; return n;
end $$;

-- A lista vai sem as fotos (leve); as fotos são pedidas só quando mudam.
create or replace function public.alim_adm_colabs(p_token text) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  return jsonb_build_object(
    'colabs', coalesce((select jsonb_agg((to_jsonb(c) - 'foto') || jsonb_build_object('fv', md5(c.foto)) order by c.alojamento, c.quarto, c.nome) from public.alim_colaboradores c where c.apagado_em is null), '[]'),
    'hoje', coalesce((select jsonb_agg(public.alim_i_reg(r) order by r.ts) from public.alim_registros r where r.dia = public.alim_i_hoje() and r.desmarcado_em is null), '[]'));
end $$;

create function public.alim_adm_fotos(p_token text, p_ids bigint[]) returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.alim_i_exigir(p_token);
  return coalesce((select jsonb_object_agg(id, foto) from public.alim_colaboradores where id = any(p_ids) and foto is not null), '{}');
end $$;

revoke all on function public.alim_adm_sincronizar(text, jsonb), public.alim_adm_saidas(text, text, text[]), public.alim_adm_fotos(text, bigint[]) from public, anon, authenticated;
grant execute on function public.alim_adm_sincronizar(text, jsonb), public.alim_adm_saidas(text, text, text[]), public.alim_adm_fotos(text, bigint[]) to anon;
